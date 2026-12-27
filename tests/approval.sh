#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export work XDG_STATE_HOME=$work/state SENKETSU_PROJECT=demo SENKETSU_NETWORK=review
export SENKETSU_PKI=$work/pki SENKETSU_IMAGE=storefront:first
export DOCKER_HOST="unix://$work/no-daemon.sock"
unset DOCKER_CONTEXT SENKETSU_LAYOUT SENKETSU_DATA_MODE SENKETSU_ACME_MODE
if (( $# == 2 )); then
    cp "$1" "$work/shared"
    cp "$2" "$work/split"
else
    bin/senketsu plan >"$work/shared"
    SENKETSU_ENTRY=storefront.api.main bin/senketsu plan >"$work/split"
fi
real_docker=$(command -v docker)
export real_docker
cat >"$work/docker" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [[ $1 == --host ]]; then
    [[ $2 == "unix://$work/no-daemon.sock" ]]
    shift 2
fi
case $1 in
    ps) if [[ -e $work/public || -e $work/protected ]]; then echo existing; fi ;;
    info) echo "${FIXTURE_DAEMON:-disposable}" ;;
    image) printf 'sha256:%s\n' "$(printf '%s' "${*: -1}" | sha256sum | cut -d' ' -f1)" ;;
    compose)
        if [[ ${*: -3} == 'config --format json' ]]; then
            exec "$real_docker" --host "unix://$work/no-daemon.sock" "$@"
        fi
        [[ $2 == --project-name && $4 == -f && $5 == "$XDG_STATE_HOME/senketsu/deploy/$3/compose.json" ]]
        if [[ -e $work/replace ]]; then
            printf 'tampered\n' >"$work/worker"
        fi
        cp "$5" "$work/executed"
        printf '%s\n' "$*" >>"$work/effects"
        if [[ -e $work/fail ]]; then exit 21; fi ;;
    *) exit 2 ;;
esac
SH
chmod +x "$work/docker"
export PATH=$work:$PATH
target=self-hosted
release=$work/release
deploy() { bin/senketsu deploy "$target" "$@"; }
reject() {
    local before
    before=$(wc -l <"$work/effects")
    if "$@" >"$work/out" 2>"$work/err"; then
        echo "unexpected success: $*" >&2
        exit 1
    fi
    [[ -s $work/err && $(wc -l <"$work/effects") == "$before" ]]
}
preview() {
    deploy preview "${1:-up}" >"$work/preview"
    id=$(jq -er '.id | select(test("^[0-9a-f]{64}$"))' "$work/preview")
    [[ $(jq -cSj 'del(.id,.status,.requires_approval)' "$work/preview" | sha256sum | cut -d' ' -f1) == "$id" ]]
}
edit() {
    jq "$1" "$release" >"$work/change"
    mv "$work/change" "$release"
}
queue_review() {
    local role=$1 consumer=$2 bindings=$3
    cp "$release" "$work/one"
    cp "$bindings" "$work/single-bindings"
    jq --arg role "$role" --arg consumer "$consumer" '
      .catalog.resources += [{kind:"topic",name:"orders.paid",service:"orders"},
        {kind:"subscription",name:"issue-receipt",detail:"orders.paid",service:$consumer}]
      | (.catalog.uses[]|select(.kind=="subscription")).name="order-placed.issue-receipt"
      | .catalog.uses += [{service:$consumer,kind:"subscription",name:"orders.paid.issue-receipt",action:"consume"}]
      | .grants[$role].subscription={"order-placed.issue-receipt":["pull","ack","retry"],"orders.paid.issue-receipt":["pull"]}' \
        "$work/one" >"$release"
    reject deploy preview up
    jq '.subscription["issue-receipt"] as $id |
        .subscription={"order-placed.issue-receipt":$id,"orders.paid.issue-receipt":($id+"-paid")}' \
        "$work/single-bindings" >"$bindings"
    preview
    jq -e --arg role "$role" '
      .requires_approval and .removals==[] and .replacements==[] and
      ([.policy.permissions[]|select(.kind=="subscription" and .workload==$role)|.name]|sort)==
         ["order-placed.issue-receipt","orders.paid.issue-receipt"] and
      (.access.physical["subscription:orders.paid.issue-receipt"]|endswith("-paid")) and
      any(.grants.added[]; .kind=="bridge" and .workload==$role and .grant.name=="orders.paid.issue-receipt")' \
        "$work/preview" >/dev/null
    deploy approve up "$id"
    deploy up --plan "$id"
    edit '.catalog.resources += [{kind:"topic",name:"orders.refunded",service:"orders"}]
      | (.catalog.resources[] | select(.detail=="orders.paid")).detail="orders.refunded"
      | (.catalog.uses[] | select(.name=="orders.paid.issue-receipt")).name="orders.refunded.issue-receipt"
      | .grants[].subscription? |= (if . then del(.["orders.paid.issue-receipt"]) + {"orders.refunded.issue-receipt":["pull"]} else . end)
      | .grants |= map_values(with_entries(select(.value!=null)))'
    jq '.subscription |= (del(.["orders.paid.issue-receipt"]) +
      {"orders.refunded.issue-receipt":(.["order-placed.issue-receipt"]+"-refund")})' "$bindings" >"$work/rebound-queue"
    mv "$work/rebound-queue" "$bindings"
    preview
    jq -e '.removals==["subscription:orders.paid.issue-receipt"] and
      any(.grants.removed[]; .kind=="bridge" and .grant.name=="orders.paid.issue-receipt") and
      any(.grants.added[]; .kind=="bridge" and .grant.name=="orders.refunded.issue-receipt")' "$work/preview" >/dev/null
    reject deploy approve up "$id" --confirm-remove subscription:issue-receipt
    reject deploy approve up "$id" --confirm-remove subscription:order-placed.issue-receipt
    deploy approve up "$id" --confirm-remove subscription:orders.paid.issue-receipt
    jq '.subscription["orders.refunded.issue-receipt"]+="-other"' "$bindings" >"$work/rebound-queue"
    mv "$work/rebound-queue" "$bindings"
    reject deploy up --plan "$id"
    mv "$work/one" "$release"
    mv "$work/single-bindings" "$bindings"
    preview
    jq -e '.removals==["subscription:orders.paid.issue-receipt","topic:orders.paid"]' "$work/preview" >/dev/null
    deploy approve up "$id" --confirm-remove subscription:orders.paid.issue-receipt --confirm-remove topic:orders.paid
    deploy up --plan "$id"
}
: >"$work/effects"
jq -n --slurpfile catalog "$work/shared" --slurpfile policy policy/storefront.json \
    '{catalog:$catalog[0],policy:$policy[0]}' >"$release"
jq '.resources += [{kind:"bucket",service:"orders",name:"unused"},{kind:"cache",service:"orders",name:"old"}]' "$work/shared" >"$work/prior"
bin/senketsu policy check policy/storefront.json --catalog "$work/prior" >"$work/baseline"
deploy protect "$release" --baseline "$work/baseline"
reject deploy protect "$release"
reject deploy up
control=$XDG_STATE_HOME/senketsu/deploy/$SENKETSU_PROJECT
exec 7<"$control"
flock -n 7
reject deploy preview up
exec 7<&-
cp "$control/state.json" "$work/saved"
printf 'null\n' >"$control/state.json"
reject deploy preview up
mv "$work/saved" "$control/state.json"
cp "$release" "$work/valid"
printf '{"policy":{},"policy":{}}\n' >"$release"
reject deploy preview up
mv "$work/valid" "$release"
touch "$work/protected"
XDG_STATE_HOME=$work/other reject deploy up
rm "$work/protected"
preview
jq -e '.requires_approval and .removals==["bucket:unused","cache:old"] and
    .access.identities.storefront.database=="senketsu_app" and (.policy.findings[0].effect=="warn")' "$work/preview" >/dev/null
reject deploy up --plan "$id"
reject deploy approve up "$id" --confirm-remove bucket:unused
reject deploy approve up "$id" --confirm-remove bucket:unused --confirm-remove bucket:unused
reject deploy approve up "$id" --confirm-remove bucket:unused --confirm-remove cache:old --confirm-remove database:orders
approve=(approve up "$id" --confirm-remove cache:old --confirm-remove bucket:unused)
deploy "${approve[@]}"
[[ ! -s $work/effects ]]
FIXTURE_DAEMON=other reject deploy up --plan "$id"
reject deploy migrate --plan "$id"
reject bin/senketsu deploy gcp up --plan "$id"
SENKETSU_NETWORK=different reject deploy up --plan "$id"
SENKETSU_PROJECT=different reject deploy up --plan "$id"
SENKETSU_IMAGE=storefront:changed reject deploy up --plan "$id"
cp "$work/baseline" "$work/original"
bin/senketsu policy check policy/storefront.json --catalog "$work/shared" >"$work/baseline"
reject deploy up --plan "$id"
mv "$work/original" "$work/baseline"
edit '.policy.rules[0].effect="deny"'
reject deploy up --plan "$id"
preview
jq -e '.policy_allowed==false' "$work/preview" >/dev/null
reject deploy approve up "$id" --confirm-remove cache:old --confirm-remove bucket:unused
edit '.policy.rules[0].effect="warn"'
preview
deploy reject up "$id"
reject deploy up --plan "$id"
preview
deploy approve up "$id" --confirm-remove cache:old --confirm-remove bucket:unused
touch "$work/fail"
if deploy up --plan "$id"; then exit 1; else [[ $? == 21 ]]; fi
rm "$work/fail"
reject deploy up --plan "$id"
preview
jq -e '.removals|length==2' "$work/preview" >/dev/null
deploy approve up "$id" --confirm-remove cache:old --confirm-remove bucket:unused
deploy up --plan "$id"
jq -e '.services.storefront.image|startswith("sha256:")' "$work/executed" >/dev/null
reject deploy up --plan "$id"
export SENKETSU_IMAGE=storefront:next
preview
jq -e '(.requires_approval|not) and .removals==[] and .grants=={added:[],removed:[]}' "$work/preview" >/dev/null
deploy up --plan "$id"
cp "$release" "$work/valid"
edit '.policy.rules=[{id:"no-shared-write",scope:"workload",kind:"database",action:"write",allow:["reports","orders"]}]'
preview
jq -e '.status=="denied" and any(.policy.findings[]; .service=="pricing" and .workload=="storefront")' "$work/preview" >/dev/null
reject deploy approve up "$id"
mv "$work/valid" "$release"
export SENKETSU_DATA_MODE=managed SENKETSU_PG_HOST=db.internal SENKETSU_REDIS_HOST=redis.internal
export SENKETSU_ACME_MODE=staging SENKETSU_DOMAIN=shop.example.test SENKETSU_ACME_EMAIL=ops@example.org
preview
jq -e '.requires_approval and .issuer=="staging"' "$work/preview" >/dev/null
deploy approve up "$id"
SENKETSU_PG_HOST=other.internal reject deploy up --plan "$id"
SENKETSU_DOMAIN=changed.example.test reject deploy up --plan "$id"
deploy up --plan "$id"
unset SENKETSU_DATA_MODE SENKETSU_PG_HOST SENKETSU_REDIS_HOST SENKETSU_ACME_MODE SENKETSU_DOMAIN SENKETSU_ACME_EMAIL
edit '.catalog.resources += [{kind:"topic",name:"next",service:"orders"}]
    | (.catalog.resources[] | select(.kind=="subscription").detail)="next"'
preview
jq -e '.removals==["subscription:issue-receipt"]' "$work/preview" >/dev/null
reject deploy approve up "$id"
edit '.catalog.resources |= map(select(.kind!="database"))'
reject deploy preview up
edit '.catalog.resources += [{kind:"database",name:"orders",service:"orders"}]'
for action in migrate stop; do
    preview "$action"
    confirmations=()
    if [[ $action == migrate ]]; then confirmations=(--confirm-remove subscription:issue-receipt); fi
    deploy approve "$action" "$id" "${confirmations[@]}"
    deploy "$action" --plan "$id"
done
grep -q 'run --no-deps --rm migrate' "$work/effects"
grep -q 'rm -sf migration-provider' "$work/effects"
grep -q 'down --remove-orphans' "$work/effects"

export SENKETSU_PROJECT=aws-split SENKETSU_LAYOUT=split AWS_REGION=us-east-1
export SENKETSU_API_IMAGE=api:first SENKETSU_WORKER_IMAGE=worker:first
export SENKETSU_API_BINDINGS=$work/api SENKETSU_WORKER_BINDINGS=$work/worker
target=aws
printf '%s\n' '{"bucket":{"invoices":"demo-bucket"},"secret":{"ReportsKey":"arn:aws:secretsmanager:us-east-1:111122223333:secret:reports-abcdef"}}' >"$work/api"
printf '%s\n' '{"bucket":{"invoices":"demo-bucket"},"topic":{"order-placed":"arn:aws:sns:us-east-1:111122223333:placed"},"subscription":{"issue-receipt":"https://sqs.us-east-1.amazonaws.com/111122223333/receipts"}}' >"$work/worker"
jq -n --slurpfile catalog "$work/split" --slurpfile grants deploy/roles/grants.json \
    '{catalog:$catalog[0],policy:{app:"storefront",rules:[]},grants:$grants[0],
    identities:{api:"arn:aws:iam::111122223333:role/api",worker:"arn:aws:iam::111122223333:role/worker"}}' >"$release"
deploy protect "$release"
preview
jq -e 'any(.grants.added[]; .workload=="api" and .grant.Action=="s3:ListBucket") and
    all(.grants.added[]; .workload!="worker" or .grant.Action!="s3:ListBucket")' "$work/preview" >/dev/null
deploy approve up "$id"
edit '.identities.worker += "-2"'
reject deploy up --plan "$id"
edit '.identities.worker=.identities.api'
reject deploy preview up
edit '.identities.worker="arn:aws:iam::111122223333:role/worker"'
SENKETSU_WORKERS=2 reject deploy up --plan "$id"
deploy up --plan "$id"
queue_review worker fulfillment "$work/worker"
edit '.grants.worker.bucket.invoices=["put-if-match"]
    | .scopes.worker["put-if-match"].invoices="demo-bucket"'
reject deploy preview up
edit '.grants.worker.bucket.invoices+=["get"]'
preview
jq -e '.requires_approval and .policy.changes.permissions=={added:[],removed:[]} and
    any(.grants.removed[]; .grant.Condition.Null["s3:if-none-match"]=="false") and
    any(.grants.added[]; .grant.Condition.Null["s3:if-match"]=="false")' "$work/preview" >/dev/null
reject deploy up --plan "$id"
deploy approve up "$id"
touch "$work/replace"
deploy up --plan "$id"
rm "$work/replace"
mount() { jq -er --arg target "/config/$1.json" '.services["worker-provider"].volumes[]|select(.target==$target).source' "$work/executed"; }
jq -e '.worker.bucket.invoices==["put-if-match","get"]' "$(mount grants)" >/dev/null
jq -e '.["put-if-match"].invoices=="demo-bucket"' "$(mount bindings)" >/dev/null
reject deploy preview up
jq 'del(.["put-if-match"]) | .topic["order-placed"] += "-different"' "$(mount bindings)" >"$work/rebound"
mv "$work/rebound" "$work/worker"
preview
jq -e '.removals==["topic:order-placed"]' "$work/preview" >/dev/null
reject deploy approve up "$id"
deploy approve up "$id" --confirm-remove topic:order-placed
touch "$work/public"
reject deploy up --plan "$id"
rm "$work/public"

target=gcp
unset SENKETSU_LAYOUT AWS_REGION
export SENKETSU_PROJECT=gcp-shared SENKETSU_BINDINGS=$work/all
printf '%s\n' '{"bucket":{"invoices":"demo-bucket"},"secret":{"ReportsKey":"projects/team/secrets/reports"},"topic":{"order-placed":"projects/team/topics/placed"},"subscription":{"issue-receipt":"projects/team/subscriptions/receipts"}}' >"$work/all"
jq -n --slurpfile catalog "$work/shared" --slurpfile grants deploy/roles/grants.json \
    '{catalog:$catalog[0],policy:{app:"storefront",rules:[]},grants:{storefront:($grants[0].api * $grants[0].worker)},
    identities:{storefront:"shop@team.iam.gserviceaccount.com"}}' >"$release"
deploy protect "$release"
preview
jq -e '([.grants.added[]|select(.kind=="gcp")|.grant.permission]|sort)==
    ["pubsub.subscriptions.consume","pubsub.topics.publish","secretmanager.versions.access","storage.objects.create","storage.objects.get"]' "$work/preview" >/dev/null
deploy approve up "$id"
deploy up --plan "$id"
jq -e '.services.provider.environment.SENKETSU_PROVIDER_ROLE=="api" and
    .services.provider.environment.SENKETSU_GRANTS=="/config/grants.json"' "$work/executed" >/dev/null
queue_review storefront receipts "$work/all"
printf 'Protected Compose changes, exact removal approvals, effective grants, stale plans and recovery passed\n'
