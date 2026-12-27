#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset SENKETSU_BINDINGS AWS_REGION SENKETSU_ACME_MODE SENKETSU_DOMAIN SENKETSU_ACME_EMAIL
export SENKETSU_PROJECT="sk-plan-$$-$RANDOM"
for target in self-hosted aws gcp; do
    for mode in off staging production; do
        SENKETSU_ACME_MODE=$mode SENKETSU_DOMAIN=shop.example.test SENKETSU_ACME_EMAIL=ops@example.org \
            bin/senketsu deploy "$target" plan |
            jq -e --arg target "$target" --arg mode "$mode" '
                .services |
                .storefront.network_mode == "service:edge" and
                .migrate.network_mode == "service:migration-provider" and
                .edge.ports[0].host_ip == "127.0.0.1" and
                (if $target == "self-hosted" then .worker == null and .provider == null
                 else .worker.command == ["worker"] and .provider.network_mode == "service:edge"
                    and .provider.ports == null end) and
                (if $mode == "off" then .acme == null
                 else (.acme.ports | map(.target) | sort) == [80,443] end)' >/dev/null
    done
done
reject() {
    if "$@" >/dev/null 2>&1; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
}
reject bin/senketsu deploy unknown plan
reject bin/senketsu deploy gcp unknown
reject bin/senketsu deploy aws up
reject env SENKETSU_ACME_MODE=unknown bin/senketsu deploy gcp plan
reject env SENKETSU_ACME_MODE=staging bin/senketsu deploy self-hosted plan
for target in aws gcp unknown; do
    reject env SENKETSU_TARGET="$target" bin/senketsu inspect
    reject env SENKETSU_TARGET="$target" SENKETSU_SECURITY_PROFILE=local .senketsu/app plan
done
reject env SENKETSU_TARGET=unknown SENKETSU_SECURITY_PROFILE=external .senketsu/app plan
reject env SENKETSU_TARGET=aws SENKETSU_SECURITY_PROFILE=external SENKETSU_DEV=1 .senketsu/app plan
reject env SENKETSU_TARGET=self-hosted .senketsu/app worker
for target in aws gcp; do
    if output=$(docker run --rm --network none --read-only -e SENKETSU_TARGET="$target" \
        -e SENKETSU_SECURITY_PROFILE=external -e SENKETSU_BIND_ALL=0 \
        -e SENKETSU_SECRET_SERVICE_REPORTS__ReportsKey=unused senketsu-storefront 2>&1); then
        echo 'Cloud runtime started without a provider' >&2
        exit 1
    fi
    [[ $output == *"Cannot load the cloud reports secret"* ]]
done
echo 'Deployment plans and target isolation passed'
bash tests/approval.sh
