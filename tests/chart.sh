#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
edge="sk-chart-$$-$RANDOM"
cleanup() {
    docker rm -f "$edge" >/dev/null 2>&1 || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT

fetch() {
    curl --proto '=https' -fsSL --retry 3 --max-time 90 "$1" -o "$tmp/$2"
    printf '%s  %s\n' "$3" "$tmp/$2" | sha256sum -c -
}
fetch https://get.helm.sh/helm-v4.3.0-linux-amd64.tar.gz helm.tar.gz \
    86584a54def73570558f66f5111cc53dfed56689637ae32c1201205d494f54fb
fetch https://github.com/yannh/kubeconform/releases/download/v0.8.0/kubeconform-linux-amd64.tar.gz kubeconform.tar.gz \
    9bc2bffbf71f261128533edaf912153948b7ff238f9a531ae6d34466ec287883
fetch https://github.com/mikefarah/yq/releases/download/v4.55.1/yq_linux_amd64 yq \
    6e92be74575f4a03255b0aff9f7fcba37071a26c955387d4f62ca21ed4e190e9
tar -xzf "$tmp/helm.tar.gz" -C "$tmp" --strip-components=1 linux-amd64/helm
tar -xzf "$tmp/kubeconform.tar.gz" -C "$tmp" kubeconform
chmod +x "$tmp/yq"
export PATH="$tmp:$PATH"
chart=deploy/chart
version=1.33.0

without_schema_downloads() {
    HTTPS_PROXY=http://127.0.0.1:1 NO_PROXY='' no_proxy='' LC_ALL=C bash "$@"
}
without_schema_downloads tests/autoscale.sh
without_schema_downloads tests/split-chart.sh

for target in aws gcp self-hosted; do
    values=(-f "$chart/values-$target.yaml" --kube-version "$version")
    for mode in offline public migration; do
        args=("${values[@]}")
        case "$mode" in
            public) args+=(--set tls.clusterIssuer=letsencrypt-staging) ;;
            migration) args+=(--set migration.enabled=true) ;;
        esac
        echo "Testing $target $mode"
        helm lint --strict "$chart" "${args[@]}"
        file="$tmp/$target-$mode"
        helm template shop "$chart" "${args[@]}" > "$file.yaml"
        yq -o=json -I=0 "$file.yaml" | jq -s 'map({key:.kind,value:.}) | from_entries' > "$file.json"
        jq -e --arg target "$target" --arg mode "$mode" '
            def env: .env | map({key:.name,value:.value}) | from_entries;
            (.Job // .Deployment).spec.template as $pod |
            $pod.spec as $s |
            $s.volumes | map({key:.name,value:.}) | from_entries as $v |
            $s.initContainers as $providers |
            ($mode == "migration") as $migration |
            (if $migration then "senketsu_owner" else "senketsu_app" end) as $role |
            $s.automountServiceAccountToken == false and
            $s.securityContext.runAsNonRoot and $s.securityContext.seccompProfile.type == "RuntimeDefault" and
            all(($s.containers + $providers)[]; .securityContext |
                .allowPrivilegeEscalation == false and .readOnlyRootFilesystem and .capabilities.drop == ["ALL"]) and
            all($providers[]; .restartPolicy == "Always") and
            all($s.containers[]; env |
                .SENKETSU_TARGET == $target and .SENKETSU_SECURITY_PROFILE == "external" and
                .SENKETSU_BIND_ALL == "0" and .SENKETSU_DB_ORDERS == "postgres://\($role)@127.0.0.1:6432/orders?sslmode=disable") and
            (if $migration then
                $s.restartPolicy == "Never" and $s.containers[0].args == ["migrate"] and
                ($providers | map(.name)) == ["pgbouncer"] and $v.postgres.secret.secretName == "senketsu-owner" and
                ($v | keys) == ["postgres","providers"]
            else
                $v.postgres.secret.secretName == "senketsu-runtime" and
                (if $target == "self-hosted" then
                    $v.receipts.persistentVolumeClaim != null and
                    all($s.containers[]; .volumeMounts == [{"name":"receipts","mountPath":"/data"}]) and
                    ($providers | map(.name)) == ["pgbouncer","edge"] and ($s.containers | length) == 1 and $v.bindings == null
                else
                    $v.receipts == null and all($s.containers[]; .volumeMounts == null) and
                    ($providers | map(.name)) == ["pgbouncer","bridge","edge"] and
                    $providers[1].startupProbe.exec.command == ["/provider","health"] and
                    ($providers[1] | env.SENKETSU_BINDINGS) == "/config/bindings.json" and
                    $providers[1].volumeMounts[0].readOnly and $s.containers[1].args == ["worker"] and
                    (if $target == "aws" then
                        $v.bindings.configMap.name == "senketsu-bindings" and
                        $pod.metadata.annotations["eks.amazonaws.com/skip-containers"] == "pgbouncer,edge,storefront,worker"
                    else $v.bindings.secret.secretName == "senketsu-bindings" end)
                end) and
                ($v.edge.projected.sources | map(.secret.items[].key) | sort) ==
                    (if $mode == "public" then ["cache.pem","callers.crt","redis-ca.crt","tls.crt","tls.key"]
                     else ["cache.pem","callers.crt","ingress.pem","redis-ca.crt"] end)
            end)
        ' "$file.json" >/dev/null
        jq -e --arg target "$target" --arg mode "$mode" '
            .ServiceAccount.metadata.annotations as $identity |
            .ServiceAccount.automountServiceAccountToken == false and .Secret == null and
            (.ConfigMap.data["pgbouncer.ini"] | contains("server_tls_sslmode = verify-full")) and
            (if $mode == "migration" then
                $identity == null and .Deployment == null and .Service == null and .Certificate == null
            else
                .Service.spec.type == "LoadBalancer" and
                (.Service.spec.ports | map([.protocol,.port,.targetPort])) == [["TCP",80,8080],["TCP",443,8443]] and
                (.ConfigMap.data["haproxy.cfg"] | contains("verify required alpn") and contains("verifyhost redis.internal")) and
                (if $target == "aws" then $identity["eks.amazonaws.com/role-arn"] != null
                 elif $target == "gcp" then $identity["iam.gke.io/gcp-service-account"] != null
                 else $identity == null end) and
                (if $mode == "public" then .Certificate.spec.issuerRef.name == "letsencrypt-staging" and
                    .Certificate.spec.privateKey.rotationPolicy == "Always" else .Certificate == null end)
            end)
        ' "$file.json" >/dev/null
    done
done
for target in aws gcp; do
    file="$tmp/$target-replicated.yaml"
    helm template shop "$chart" -f "$chart/values-$target.yaml" --kube-version "$version" --set replicas=3 >"$file"
    yq -o=json -I=0 "$file" | jq -se '
        map({key:.kind,value:.}) | from_entries |
        .Deployment.spec as $app | .PodDisruptionBudget.spec as $budget |
        $app.replicas == 3 and $app.strategy.rollingUpdate == {maxUnavailable:0,maxSurge:1} and
        $app.template.spec.terminationGracePeriodSeconds >= 45 and
        $app.template.spec.topologySpreadConstraints[0].labelSelector == $app.selector and
        $budget.maxUnavailable == 1 and $budget.selector == $app.selector' >/dev/null
done
without_schema_downloads tests/validate-chart.sh "$version" "$tmp"/*.yaml "$chart"/examples/*.yaml

yq 'select(.kind == "Certificate") | .apiVersion = "cert-manager.io/v2"' "$tmp/self-hosted-public.yaml" >"$tmp/unsupported.yaml"
if without_schema_downloads tests/validate-chart.sh "$version" "$tmp/unsupported.yaml" >"$tmp/error" ||
    ! grep -q 'could not find schema for Certificate' "$tmp/error" ||
    ! grep -q 'Invalid: 0, Errors: 1, Skipped: 0' "$tmp/error"; then
    echo "Expected an unknown Certificate version to fail without falling back to v1" >&2
    exit 1
fi

cp -r tests/validate-chart.sh tests/chart-schemas "$tmp/"
fixture="$tmp/chart-schemas/cert-manager.io/certificate_v1.json.gz"
check=(without_schema_downloads "$tmp/validate-chart.sh" "$version" "$tmp/self-hosted-public.yaml")
mv "$fixture" "$fixture.original"
if "${check[@]}" >"$tmp/error" 2>&1 || ! grep -Fq "$fixture" "$tmp/error"; then
    echo "Expected a missing Certificate schema to stop validation" >&2
    exit 1
fi
printf '{}\n' | gzip -n >"$fixture"
if "${check[@]}" >"$tmp/error" 2>&1 || ! grep -Fq 'certificate_v1.json: FAILED' "$tmp/error"; then
    echo "Expected a changed Certificate schema to fail its checksum" >&2
    exit 1
fi
mv "$fixture.original" "$fixture"
"${check[@]}"

reject() {
    if helm template shop "$chart" "$@" >/dev/null 2>&1; then
        echo "Unexpectedly accepted: $*" >&2
        exit 1
    fi
}
reject --kube-version 1.32.0
reject --set target=aws
reject --set replicas=2
reject -f "$chart/values-aws.yaml" --set replicas=0
reject -f "$chart/values-gcp.yaml" --set replicas=17
reject --set postgres.ownerSecret=senketsu-runtime
reject --set 'redis.host=redis.internal verify none'
reject --set tls.secretName=senketsu-edge
reject -f "$chart/values-aws.yaml" --set identity.roleArn='*'
reject -f "$chart/values-aws.yaml" --set bindings.name=shop
reject -f "$chart/values-gcp.yaml" --set bindings.kind=Unknown
reject --set tls.verify=false

render="$tmp/self-hosted-public.json"
jq -r '.ConfigMap.data["haproxy.cfg"]' "$render" > "$tmp/haproxy.cfg"
chmod 444 "$tmp/haproxy.cfg"
mkdir -m 755 "$tmp/pki"
cert() {
    openssl req -new -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:P-256 -days 1 \
        -subj "/CN=$1" -addext "subjectAltName=DNS:$1" -out "$tmp/$1.crt" -keyout "$tmp/$1.key"
}
server_cert() {
    cert api.example.com
    install -m 444 "$tmp/api.example.com.crt" "$tmp/pki/ingress.pem"
    install -m 444 "$tmp/api.example.com.key" "$tmp/pki/ingress.pem.key"
}
cert caller
cert cache
server_cert
install -m 444 "$tmp/caller.crt" "$tmp/pki/callers.crt"
install -m 444 "$tmp/cache.crt" "$tmp/pki/redis-ca.crt"
cp "$tmp/cache.crt" "$tmp/pki/cache.pem"
openssl pkey -in "$tmp/cache.key" >> "$tmp/pki/cache.pem"
chmod 444 "$tmp/pki/cache.pem"
provider() { jq -r ".Deployment.spec.template.spec.initContainers[-1].$1" "$render"; }
docker run -d --name "$edge" --user 65531:65531 --read-only --cap-drop ALL --security-opt no-new-privileges \
    --dns 127.0.0.1 --add-host redis.internal:127.0.0.1 --tmpfs /state:uid=65531,gid=65531 \
    -p 127.0.0.1::8080 -p 127.0.0.1::8443 -v "$tmp/haproxy.cfg:/config/haproxy.cfg:ro" \
    -v "$tmp/pki:/run/pki:ro" --entrypoint sh "$(provider image)" -ec "$(provider 'command[2]')" >/dev/null
probe=$(provider 'livenessProbe.exec.command[2]')
check_edge() {
    local http https deadline=$((SECONDS+15))
    until docker exec "$edge" sh -ec "$probe" >/dev/null 2>&1; do
        (( SECONDS < deadline )) || { docker logs "$edge"; exit 1; }
        sleep .2
    done
    http=$(docker port "$edge" 8080)
    https=$(docker port "$edge" 8443)
    local client=(curl -q -s --noproxy '*' --max-time 5 -o /dev/null)
    [[ $("${client[@]}" -H 'Host: untrusted.invalid' -w '%{redirect_url}' "http://$http/orders") == https://api.example.com/orders ]]
    [[ $("${client[@]}" -X POST -w '%{http_code}' "http://$http/orders") == 403 ]]
    client+=(--resolve "api.example.com:${https##*:}:127.0.0.1" --cacert "$tmp/api.example.com.crt" "https://api.example.com:${https##*:}/dev")
    if "${client[@]}" || "${client[@]}" --cert "$tmp/cache.crt" --key "$tmp/cache.key"; then
        echo "Edge accepted missing or untrusted caller identity" >&2
        exit 1
    fi
    [[ $("${client[@]}" --cert "$tmp/caller.crt" --key "$tmp/caller.key" -w '%{http_code}') == 404 ]]
}
check_edge
server_cert
if docker exec "$edge" sh -ec "$probe"; then
    echo "Renewal did not trigger an edge restart" >&2
    exit 1
fi
docker restart "$edge" >/dev/null
check_edge
docker stop "$edge" >/dev/null
rm "$tmp/pki/ingress.pem" "$tmp/pki/ingress.pem.key"
cp "$tmp/api.example.com.crt" "$tmp/pki/ingress.pem"
openssl pkey -in "$tmp/api.example.com.key" >> "$tmp/pki/ingress.pem"
chmod 444 "$tmp/pki/ingress.pem"
docker start "$edge" >/dev/null
check_edge
echo "Chart: three targets, migration isolation, TLS authentication and renewal passed"
