#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

chart=deploy/chart
cmp "$chart/files/checkout.json" examples/storefront/checkout.json
cmp "$chart/files/grants.json" deploy/roles/grants.json
version=1.33.0
helm package "$chart" -d "$tmp" >/dev/null
package=("$tmp"/senketsu-*.tgz)
render() {
    local file="$tmp/$target-$1"
    shift
    helm template shop "${package[0]}" "${values[@]}" "$@" > "$file.yaml"
    yq -o=json -I=0 "$file.yaml" | jq -se '
        if length != (unique_by(.kind, .metadata.name) | length) then error("duplicate resource") end |
        reduce .[] as $r ({}; .[$r.kind][$r.metadata.name] = $r)
    ' > "$file.json"
}

reject() {
    local expected=$1
    shift
    if helm template shop "$chart" "${values[@]}" "$@" >"$tmp/error" 2>&1 || ! grep -Fq "$expected" "$tmp/error"; then
        printf 'Expected %s rejection: %s\n' "$expected" "$*" >&2
        exit 1
    fi
}

for target in aws gcp; do
    echo "Checking split $target deployments"
    values=(-f "$chart/values-$target.yaml" --kube-version "$version")
    render shared
    jq -e '
        .Deployment.shop.spec.template.spec |
        (.containers | map(.name)) == ["storefront","worker"] and .containers[1].args == ["worker"] and
        .containers[1].readinessProbe == null and (tostring | test("SENKETSU_WORKER_CHECK|/run/senketsu|SENKETSU_GRANTS") | not)
    ' "$tmp/$target-shared.json" >/dev/null
    values=(-f "$chart/values-$target-split.yaml" --kube-version "$version")
    helm lint --strict "$chart" "${values[@]}"
    render default
    file="$tmp/$target-default.json"
    jq -e '
        keys == ["ConfigMap","Deployment","NetworkPolicy","Service","ServiceAccount"] and
        ([.ConfigMap,.Deployment,.NetworkPolicy,.ServiceAccount] | all(keys == ["shop-api","shop-worker"])) and
        (.Service | keys) == ["shop"] and .Service.shop.spec.selector == .Deployment["shop-api"].spec.selector.matchLabels and
        .Service.shop.spec.selector != .Deployment["shop-worker"].spec.selector.matchLabels and
        (.Service.shop.spec.ports | map(.targetPort)) == [8080,8443]
    ' "$file" >/dev/null
    for role in api worker; do
        jq -e --arg role "$role" --arg target "$target" --rawfile identity "deploy/isolated/$role.identity" \
            --slurpfile grants deploy/roles/grants.json --slurpfile checkout examples/storefront/checkout.json '
            def env: .env | map({key:.name,value:.value}) | from_entries;
            "shop-\($role)" as $name |
            .Deployment[$name].spec as $deployment | $deployment.template as $template | $template.spec as $pod |
            .ServiceAccount[$name] as $account | .NetworkPolicy[$name].spec as $network | .ConfigMap[$name].data as $config |
            ($pod.volumes | map({key:.name,value:.}) | from_entries) as $volumes |
            $pod.initContainers[0] as $pg | $pod.initContainers[1] as $bridge | $pod.containers[0] as $app |
            (if $target == "aws" then "configMap" else "secret" end) as $kind |
            $deployment.replicas == 1 and $deployment.selector.matchLabels == $template.metadata.labels and
            $template.metadata.labels["app.kubernetes.io/component"] == $role and
            $deployment.selector == $network.podSelector and $network.policyTypes == ["Ingress","Egress"] and
            any($network.egress[]; .ports[0].port == 5432) and any($network.egress[]; .ports[0].port == 443) and
            $pod.serviceAccountName == $name and $account.automountServiceAccountToken == false and
            $pod.automountServiceAccountToken == false and $pod.enableServiceLinks == false and
            $pod.securityContext.fsGroup == 65532 and $pod.securityContext.runAsNonRoot and
            $pod.securityContext.seccompProfile.type == "RuntimeDefault" and
            all(($pod.containers + $pod.initContainers)[]; .securityContext |
                .allowPrivilegeEscalation == false and .readOnlyRootFilesystem and .capabilities.drop == ["ALL"]) and
            all($pod.initContainers[]; .restartPolicy == "Always") and
            ($pod.containers | map(.name)) == [$role] and $app.image == "senketsu-storefront-\($role):local" and
            $app.command == null and $app.args == null and $app.envFrom == null and $app.securityContext.runAsUser == 65532 and
            ($app | env | .SENKETSU_TARGET == $target and .SENKETSU_SECURITY_PROFILE == "external" and
                .SENKETSU_BIND_ALL == "0" and .SENKETSU_RUNTIME == null and
                .SENKETSU_DB_ORDERS == "postgres://senketsu_\($role)@127.0.0.1:6432/orders?sslmode=disable") and
            $config.identity == $identity and $volumes.providers.configMap.name == $name and
            ($config["pgbouncer.ini"] | contains("listen_addr = 127.0.0.1") and contains("server_tls_sslmode = verify-full")) and
            $volumes.postgres.secret.secretName == "senketsu-\($role)" and
            ($pg.startupProbe.exec.command | index("senketsu_\($role)") != null) and
            $pg.volumeMounts[1] == {name:"postgres",mountPath:"/run/pki",readOnly:true} and
            ($config["grants.json"] | fromjson) == {($role):$grants[0][$role]} and
            $bridge.startupProbe.exec.command == ["/provider","health"] and
            ($bridge | env | .SENKETSU_TARGET == $target and .SENKETSU_PROVIDER_ROLE == $role and
                .SENKETSU_BINDINGS == "/config/bindings.json" and .SENKETSU_GRANTS == "/config/grants.json" and
                .SENKETSU_GCS_SIGNER == null) and
            $bridge.volumeMounts == [{name:"bindings",mountPath:"/config",readOnly:true}] and
            $volumes.bindings.projected.sources == [
                {configMap:{name:$name,items:[{key:"grants.json",path:"grants.json"}]}},
                {($kind):{name:"senketsu-\($role)-bindings",items:[{key:"bindings.json",path:"bindings.json"}]}}
            ] and
            (if $target == "aws" then
                $account.metadata.annotations["eks.amazonaws.com/role-arn"] == "arn:aws:iam::123456789012:role/senketsu-\($role)" and
                $template.metadata.annotations["eks.amazonaws.com/skip-containers"] ==
                    ([$pod.initContainers[], $app] | map(select(.name != "bridge").name) | join(",")) and
                ($bridge | env.AWS_EC2_METADATA_DISABLED == "true" and env.AWS_REGION == "us-east-1")
            else
                $account.metadata.annotations == {"iam.gke.io/gcp-service-account":"senketsu-\($role)@example-project.iam.gserviceaccount.com"} and
                $pod.nodeSelector["iam.gke.io/gke-metadata-server-enabled"] == "true"
            end) and
            (if $role == "api" then
                ($pod.initContainers | map(.name)) == ["pgbouncer","bridge","edge"] and
                ($network.ingress[0].ports | map(.port)) == [8080,8443] and any($network.egress[]; .ports[0].port == 6379) and
                ($config["haproxy.cfg"] | contains("verify required alpn") and contains("verifyhost redis.internal")) and
                $volumes.edge.projected.sources[0].secret.name == "senketsu-edge" and
                ($app | env.SENKETSU_CACHE_SESSIONS == "redis://127.0.0.1:6380/0" and env.SENKETSU_WORKER_CHECK == null) and
                ($config["checkout.json"] | fromjson) == $checkout[0] and
                $volumes.checkout.configMap == {name:$name,items:[{key:"checkout.json",path:"checkout.json"}]} and
                $app.volumeMounts == [{name:"checkout",mountPath:"/app/examples/storefront",readOnly:true}]
            else
                ($pod.initContainers | map(.name)) == ["pgbouncer","bridge"] and
                $network.ingress == null and all($network.egress[].ports[]; .port != 6379) and
                ([$pod,$config,$network] | tostring | test("redis|ReportsKey|senketsu-api|checkout|haproxy|SENKETSU_(CACHE|SECRET)_") | not) and
                ($volumes | keys) == ["bindings","postgres","progress","providers"] and
                $volumes.progress.emptyDir.medium == "Memory" and ($app | env.SENKETSU_WORKER_CHECK == "1") and
                $app.volumeMounts == [{name:"progress",mountPath:"/run/senketsu"}] and
                $app.readinessProbe.exec.command == ["/app/app","health"]
            end)
        ' "$file" >/dev/null
    done

    render worker --is-upgrade --set split.worker.replicas=3,split.worker.image=registry.example/worker:next
    render api --is-upgrade --set split.api.replicas=2,tls.clusterIssuer=fixture,redis.host=cache.internal
    jq -e --slurpfile worker "$tmp/$target-worker.json" --slurpfile api "$tmp/$target-api.json" '
        def scaled($role; $count):
            .Deployment[$role].spec as $app | $app.replicas == $count and
            $app.template.spec.topologySpreadConstraints[0].labelSelector == $app.selector and
            (.PodDisruptionBudget | keys) == [$role] and
            .PodDisruptionBudget[$role].spec == {maxUnavailable:1,selector:$app.selector};
        $worker[0].Deployment["shop-api"] == .Deployment["shop-api"] and
        $api[0].Deployment["shop-worker"] == .Deployment["shop-worker"] and
        $worker[0].Deployment["shop-worker"].spec.template.spec.containers[0].image == "registry.example/worker:next" and
        ($worker[0] | scaled("shop-worker";3)) and ($api[0] | scaled("shop-api";2)) and
        $api[0].Certificate.shop.spec.issuerRef.name == "fixture" and
        ($api[0].Deployment["shop-api"].spec.template.spec.volumes[] | select(.name == "edge") |
            .projected.sources[1].secret.name == "senketsu-server-tls")
    ' "$file" >/dev/null

    for option in target=self-hosted migration.enabled=true autoscaling.enabled=true replicas=2 split.enabled=false; do
        reject schema --set "$option"
        reject 'execution error' --skip-schema-validation --set "$option"
    done
    for option in split.api.image=null split.worker.bindings.kind=Other split.worker.postgresSecret=invalid/secret \
        split.worker.replicas=0 split.api.replicas=17 split.worker.role=api split.api.identity.signer=signer@example-project.iam.gserviceaccount.com; do
        reject schema --set "$option"
    done
    reject schema -f "$chart/values-$target.yaml"
    reject schema --set-string split.enabled=true
    digest=$(printf '%064d' 1)
    reject 'dedicated entry images' --set "split.api.image=api@sha256:$digest,split.worker.image=worker@sha256:$digest"
    for option in split.worker.image=senketsu-storefront-api:local split.api.image=senketsu-storefront:local \
        split.worker.postgresSecret=senketsu-api split.api.postgresSecret=senketsu-owner \
        split.worker.postgresSecret=senketsu-edge split.worker.bindings.name=senketsu-api-bindings \
        split.worker.bindings.kind=Secret,split.worker.bindings.name=senketsu-api \
        split.api.bindings.kind=ConfigMap,split.api.bindings.name=shop-worker; do
        reject 'execution error' --set "$option"
    done
    if [[ $target == aws ]]; then
        reject schema --set 'split.api.identity.roleArn=*'
        reject 'distinct provider identities' --set split.worker.identity.roleArn=arn:aws:iam::123456789012:role/team/SENKETSU-API
    else
        reject schema --set split.worker.identity.serviceAccount=invalid
        reject 'distinct provider identities' --set split.worker.identity.serviceAccount=senketsu-api@example-project.iam.gserviceaccount.com
    fi
done

mkdir "$tmp/cache"
validate=(kubeconform -strict -summary -cache "$tmp/cache" -kubernetes-version "$version"
    -schema-location 'https://raw.githubusercontent.com/yannh/kubernetes-json-schema/d1c4696e4196b30341bd6831f1eaead0585ce936/{{.NormalizedKubernetesVersion}}-standalone{{.StrictSuffix}}/{{.ResourceKind}}{{.KindSuffix}}.json'
    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/949aa8790a8382b195262b7b0655f7c91989fb62/cert-manager.io/{{.ResourceKind}}_v1.json')
"${validate[@]}" "$tmp"/*.yaml
yq 'select(.kind == "Deployment" and .metadata.name == "shop-worker") | del(.spec.selector)' "$tmp/aws-default.yaml" >"$tmp/broken.yaml"
if "${validate[@]}" "$tmp/broken.yaml" >"$tmp/error" || ! grep -q 'Invalid: 1, Errors: 0' "$tmp/error"; then
    echo "Expected kubeconform to reject a worker Deployment without a selector" >&2
    exit 1
fi
echo "Split chart: AWS and GCP role isolation, native entry points, rollout and invalid values passed"
