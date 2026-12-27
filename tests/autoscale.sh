#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

chart=deploy/chart
version=1.33.0
render() {
    local file="$tmp/$target-$1"
    shift
    helm template "$release" "$chart" "${values[@]}" "$@" > "$file.yaml"
    yq -o=json -I=0 "$file.yaml" | jq -se '
        if length != (map(.kind) | unique | length) then error("duplicate resource kind")
        else map({key:.kind,value:.}) | from_entries end' > "$file.json"
}

for target in self-hosted aws gcp; do
    echo "Checking $target scaling and isolation"
    release="shop-$target"
    values=(-f "$chart/values-$target.yaml" --kube-version "$version")
    render default
    jq -e --arg target "$target" '
        .Deployment.spec as $app |
        .HorizontalPodAutoscaler == null and .PodDisruptionBudget == null and $app.replicas == 1 and
        ($app.template.spec | all((.containers + .initContainers)[]; .resources == null)) and
        ($target != "self-hosted" or ($app.strategy.type == "Recreate" and
            ($app.template.spec.containers | map(.name)) == ["storefront"]))
    ' "$tmp/$target-default.json" >/dev/null
    render migration --set migration.enabled=true
    jq -e '
        .HorizontalPodAutoscaler == null and .PodDisruptionBudget == null and .Deployment == null and
        (.Job.spec.template.spec | .containers[0].args == ["migrate"] and
            all((.containers + .initContainers)[]; .resources == null))
    ' "$tmp/$target-migration.json" >/dev/null
    [[ $target != self-hosted ]] || continue

    render fixed --set replicas=3
    helm lint --strict "$chart" "${values[@]}" --set autoscaling.enabled=true
    render scaled --set autoscaling.enabled=true
    jq -e --arg release "$release" --slurpfile fixed "$tmp/$target-fixed.json" '
        .Deployment.spec as $app | $app.template.spec as $pod |
        .HorizontalPodAutoscaler as $hpa | .PodDisruptionBudget as $pdb |
        ($app | has("replicas") | not) and .Deployment.metadata.name == $release and
        $hpa.apiVersion == "autoscaling/v2" and $hpa.metadata.name == $release and
        $hpa.spec.scaleTargetRef == {apiVersion:"apps/v1",kind:"Deployment",name:$release} and
        $hpa.spec.minReplicas == 2 and $hpa.spec.maxReplicas == 8 and
        $hpa.spec.metrics == [{type:"Resource",resource:{name:"cpu",target:{type:"Utilization",averageUtilization:70}}}] and
        $hpa.spec.behavior.scaleDown == {stabilizationWindowSeconds:300,policies:[{type:"Pods",value:1,periodSeconds:60}]} and
        (($pod.containers + $pod.initContainers) | map({key:.name,value:.resources.requests.cpu}) | from_entries) ==
            {storefront:"250m",worker:"100m",pgbouncer:"50m",bridge:"100m",edge:"100m"} and
        $app.minReadySeconds == 5 and $app.strategy.rollingUpdate == {maxUnavailable:0,maxSurge:1} and
        $pod.terminationGracePeriodSeconds == 60 and $app.selector.matchLabels == $app.template.metadata.labels and
        $pod.topologySpreadConstraints[0].labelSelector == $app.selector and
        $pdb.apiVersion == "policy/v1" and $pdb.spec == {maxUnavailable:1,selector:$app.selector} and
        $fixed[0].Deployment.spec.replicas == 3 and
        ($fixed[0] | del(.Deployment.spec.replicas)) ==
            del(.HorizontalPodAutoscaler, .Deployment.spec.template.spec.containers[].resources,
                .Deployment.spec.template.spec.initContainers[].resources)
    ' "$tmp/$target-scaled.json" >/dev/null
    render upgrade --is-upgrade --set autoscaling.enabled=true,autoscaling.minReplicas=3,autoscaling.maxReplicas=16 \
        --set autoscaling.targetCPUUtilizationPercentage=55 \
        --set-json 'autoscaling.cpuRequestMillicores={"storefront":300,"worker":325,"pgbouncer":75,"bridge":175,"edge":125}'
    jq -e '
        (.Deployment.spec | has("replicas") | not) and
        (.HorizontalPodAutoscaler.spec | .minReplicas == 3 and .maxReplicas == 16 and
            .metrics[0].resource.target.averageUtilization == 55) and
        (.Deployment.spec.template.spec | .containers + .initContainers |
            map({key:.name,value:.resources.requests.cpu}) | from_entries) ==
            {storefront:"300m",worker:"325m",pgbouncer:"75m",bridge:"175m",edge:"125m"}
    ' "$tmp/$target-upgrade.json" >/dev/null
done

reject() {
    if helm template shop "$chart" --kube-version "$version" --set autoscaling.enabled=true "$@" >/dev/null 2>&1; then
        echo "Unexpectedly accepted autoscaling: $*" >&2
        exit 1
    fi
}
reject -f "$chart/values-self-hosted.yaml"
reject -f "$chart/values-self-hosted.yaml" --skip-schema-validation
reject -f "$chart/values-aws.yaml" --set target=unknown --skip-schema-validation
for target in aws gcp; do
    for option in migration.enabled=true replicas=2 autoscaling.minReplicas=1 autoscaling.maxReplicas=17 \
        autoscaling.minReplicas=5,autoscaling.maxReplicas=4 autoscaling.targetCPUUtilizationPercentage=0 \
        autoscaling.targetCPUUtilizationPercentage=101 autoscaling.cpuRequestMillicores.worker=0 \
        autoscaling.cpuRequestMillicores.storefront=8001 autoscaling.cpuRequestMillicores.edge=null \
        autoscaling.cpuRequestMillicores.bridge=100m autoscaling.cpuRequestMillicores.unknown=10; do
        reject -f "$chart/values-$target.yaml" --set "$option"
    done
    reject -f "$chart/values-$target.yaml" --set-string autoscaling.enabled=true
    reject -f "$chart/values-$target.yaml" --set migration.enabled=true --skip-schema-validation
done

mkdir "$tmp/cache"
kubeconform -strict -summary -cache "$tmp/cache" -kubernetes-version "$version" \
    -schema-location 'https://raw.githubusercontent.com/yannh/kubernetes-json-schema/d1c4696e4196b30341bd6831f1eaead0585ce936/{{.NormalizedKubernetesVersion}}-standalone{{.StrictSuffix}}/{{.ResourceKind}}{{.KindSuffix}}.json' \
    "$tmp"/*.yaml
echo "Autoscaling: cloud HPA, rollout and disruption limits, fixed replicas and invalid values passed"
