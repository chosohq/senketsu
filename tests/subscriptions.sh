#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
pg='' pid='' first='' second=''
stop() {
    if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; pid=''; fi
}
cleanup() {
    stop
    for child in "$first" "$second"; do
        if [[ -n $child ]]; then kill "$child" 2>/dev/null || true; wait "$child" || true; fi
    done
    if [[ -n $pg ]]; then docker rm -f "$pg" >/dev/null; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
mkdir "$tmp/examples" "$tmp/assets"
touch "$tmp/assets/index.html"
cp -R bin sdk workspace.blood package.lock "$tmp/"
cp -R codegen/discovery/subscriptions "$tmp/examples/alerts"
cd "$tmp"
export BLOOD_TOOLCHAIN=local BLOOD_NO_VERDICT_CACHE=1 SENKETSU_ENTRY=alerts.main
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
reject() {
    if "$@" >output 2>diag; then printf 'expected rejection: %s\n' "$*" >&2; exit 1; fi
}
root=examples/alerts
discover() { bin/senketsu discover "$root" "$@"; }
plan() { bin/senketsu package plan "$1" "$2" development "${@:3}"; }
policy() { bin/senketsu policy check policy.json --catalog "$@"; }

discover --locations >locations
jq -e '
  any(.resources[]; .detail=="orders.created" and .max_concurrency==2)
  and any(.resources[]; .detail=="orders.paid" and (has("max_concurrency")|not))
' locations >/dev/null
jq -e '
  [.resources[] | select(.kind == "subscription") | [.name, .detail]] | sort ==
    [["notify","orders.created"],["notify","orders.paid"]]' locations >/dev/null
jq -e '
  any(.sites[]; .operation=="register" and .topic=="orders.created" and .service=="reports" and .name=="orders.created.notify")
  and any(.sites[]; .operation=="inspect" and .topic=="orders.paid" and .service=="orders" and .name=="orders.paid.notify")
  and ([.uses[] | select(.action=="consume") | .name] | sort == ["orders.created.notify","orders.paid.notify"])
  and ([.uses[] | select(.action=="publish") | .name] | sort == ["orders.created","orders.paid"])' locations >/dev/null
jq '{app,services,resources,uses}' locations >catalog.json
"$blood" --frozen lint "$root"
bin/senketsu build -o ./alerts
./alerts plan >compiled
bun --no-env-file --no-install bin/discover.mjs "$blood" "$root" --check compiled
printf '%s\n' '{"groups":{"api":["orders"],"worker":["reports"]}}' >"split"
printf '%s\n' '{"groups":{"all":["reports","orders"]}}' >grouped
printf '%s\n' '{"app":"alerts","rules":[]}' >policy.json
policy compiled >baseline
jq -e '[.permissions[] | select(.kind=="subscription") | [.owner,.name]] ==
  [["orders","orders.paid.notify"],["reports","orders.created.notify"]]' baseline >/dev/null
plan compiled grouped | jq -e '[.workloads.all.workload_grants[] | select(.kind=="subscription") | .name] |
  sort == ["orders.created.notify","orders.paid.notify"]' >/dev/null
plan compiled split >plan.json
jq '.workloads.worker' plan.json >worker.json
jq -e '.service_grants.reports == [{kind:"subscription",name:"orders.created.notify",action:"consume"}]' worker.json >/dev/null
jq '.service_grants.reports[0].name="orders.paid.notify"' worker.json >foreign.json
printf '%s\n' '{"api":{"subscription":{"orders.paid.notify":["pull"]}},"worker":{"subscription":{"orders.created.notify":["pull","ack","retry"]}}}' >grants
for target in aws gcp; do
    if [[ $target == aws ]]; then
        prefix=arn:aws:sns:us-east-1:123456789012: queue=https://sqs.us-east-1.amazonaws.com/123456789012/
    else
        prefix=projects/alerts/topics/ queue=projects/alerts/subscriptions/
    fi
    jq -n --arg p "$prefix" --arg q "$queue" '{topic:{"orders.created":($p+"created"),"orders.paid":($p+"paid")},
      subscription:{"orders.created.notify":($q+"created-alert"),"orders.paid.notify":($q+"paid-alert")}}' >bindings
    plan compiled split "$target" bindings | jq -e '
      (.workloads.api.provider_bindings.subscription | keys)==["orders.paid.notify"] and
      (.workloads.worker.provider_bindings.subscription | keys)==["orders.created.notify"]' >/dev/null
    bin/senketsu package permissions compiled split development "$target" bindings grants | jq -e '
      (.roles.api.operations|length==1 and all(.id|endswith("paid-alert"))) and
      (.roles.worker.operations|length==3 and all(.id|endswith("created-alert")))' >/dev/null
    jq '.subscription["orders.paid.notify"]=.subscription["orders.created.notify"]' bindings >"alias"
    reject plan compiled split "$target" alias
    jq '.worker.subscription={"notify":["pull"]}' grants >ambiguous
    reject bin/senketsu package permissions compiled split development "$target" bindings ambiguous
done
cp catalog.json original
for edit in '(.resources[]|select(.detail=="orders.created")).max_concurrency=0' \
    '(.resources[]|select(.detail=="orders.created")).max_concurrency=2147483648' \
    '(.resources[]|select(.kind=="topic")).max_concurrency=1'; do
    jq "$edit" original >catalog.json
    reject ./alerts plan
    reject plan catalog.json split
    reject policy catalog.json
done
jq '(.resources[]|select(.detail=="orders.created")).max_concurrency=1' original >catalog.json
./alerts plan >drift
reject bun --no-env-file --no-install bin/discover.mjs "$blood" "$root" --check drift
grep -Fq 'reports/events.blood:3' diag
for edit in '(.resources[]|select(.detail=="orders.created")).detail="orders.paid"' \
    '(.resources[]|select(.detail=="orders.created")).detail="missing"' \
    '(.uses[]|select(.name=="orders.created.notify")).name="notify"' \
    '(.uses[]|select(.name=="orders.created.notify")).name="orders.paid.notify"'; do
    jq "$edit" original >catalog.json
    reject ./alerts plan
    reject plan catalog.json split
    reject policy catalog.json
done
jq '(.resources[]|select(.detail=="orders.created")).service="orders" |
    (.uses[]|select(.name=="orders.created.notify")).service="orders"' original >catalog.json
./alerts plan >moved
reject bun --no-env-file --no-install bin/discover.mjs "$blood" "$root" --check moved
grep -Fq 'examples/alerts/reports/events.blood:3' diag
plan moved grouped | jq -e '[.workloads.all.service_grants.orders[]|select(.kind=="subscription")] | length==2' >/dev/null
jq '.resources |= map(select(.detail!="orders.paid")) | .uses |= map(select(.name!="orders.paid.notify")) |
    (.uses[]|select(.name=="orders.created.notify")).name="notify"' original >single
reject policy single --baseline baseline
jq -e '.pending_removals==["subscription:orders.paid.notify"]' output >/dev/null
policy single --baseline baseline --confirm-remove subscription:orders.paid.notify | jq -e .ok >/dev/null
printf '%s\n' '{"app":"alerts","rules":[{"id":"only-reports","kind":"subscription","name":"notify","action":"consume","allow":["reports"]}]}' >policy.json
reject policy original
jq '.rules[0].name="orders.created.notify"' policy.json >rule
bin/senketsu policy check rule --catalog original | jq -e .ok >/dev/null
mv original catalog.json
file=$root/reports/events.blood
cp "$file" saved
source=$(<saved)
for number in 1 2_147_483_647; do
    printf '%s\n' "${source/max_concurrency(2)/max_concurrency($number)}" >"$file"
    discover | jq -e --argjson limit "${number//_/}" 'any(.resources[]; .detail=="orders.created" and .max_concurrency==$limit)' >/dev/null
done
for invalid in 'max_concurrency(0)' 'max_concurrency(-1)' 'max_concurrency(2147483648)' \
    'max_concurrency(1 + 1)' 'max_concurrency(1).max_concurrency(2)'; do
    printf '%s\n' "${source/max_concurrency(2)/$invalid}" >"$file"
    reject discover
    grep -Fq 'ENC0008' diag
    grep -Fq 'reports/events.blood:3' diag
done
printf '%s\n' "${source/created().subscription/paid().subscription}" >"$file"
reject discover
grep -Fq 'orders.paid.notify' diag
grep -Fq 'orders/events.blood:5' diag
grep -Fq 'reports/events.blood:3' diag
mv saved "$file"

POSTGRES_PASSWORD=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
export POSTGRES_PASSWORD
pg=$(docker run -d -p 127.0.0.1::5432 -e POSTGRES_PASSWORD postgres:17-alpine)
for _ in {1..80}; do docker exec "$pg" pg_isready -h 127.0.0.1 -U postgres >/dev/null && break; sleep .25; done
docker exec "$pg" pg_isready -h 127.0.0.1 -U postgres >/dev/null
SENKETSU_TEST_DATABASE_URL="postgres://postgres:$POSTGRES_PASSWORD@$(docker port "$pg" 5432/tcp)/postgres?sslmode=disable"
unset POSTGRES_PASSWORD
export SENKETSU_TEST_DATABASE_URL SENKETSU_DEV=1 SENKETSU_DASHBOARD=assets PORT=$((20000 + RANDOM))
start() {
    ./alerts >app.log 2>&1 &
    pid=$!
    for _ in {1..100}; do
        kill -0 "$pid" || exit 1
        if curl -fsS --noproxy '*' "http://127.0.0.1:$PORT/readyz" >/dev/null 2>&1; then return; fi
        sleep .1
    done
    exit 1
}
queue() { bin/senketsu pubsub "$@"; }
run_case() { "$blood" --frozen test "$root" -k "$1"; }
PUBLISH=1 start
reject queue pause notify
grep -Fq 'TOPIC.SUBSCRIPTION' diag
reject queue pause missing.notify
queue pause orders.created notify | jq -e '.paused and .topic=="orders.created" and .waiting==1' >/dev/null
queue queue orders.paid.notify | jq -e '(.paused|not) and .topic=="orders.paid" and .waiting==1' >/dev/null
run_case 'exhaust the last attempt'
id=$(queue failed orders.paid.notify | jq -er '.entries[0].id')
reject queue release orders.created.notify "$id"
reject queue show orders.created.notify "$id"
stop
SENKETSU_RUNTIME=foreign.json reject ./alerts
SENKETSU_RUNTIME=worker.json start
reject queue queue orders.paid.notify
reject queue resume notify
queue history orders.created.notify | jq -e '.paused and .waiting==1' >/dev/null
queue resume orders.created.notify | jq -e '.paused|not' >/dev/null
run_case 'resume the other topic'
stop
start
queue release orders.paid notify "$id" | jq -e '.release=="requeued" and .waiting==1' >/dev/null
reject queue release orders.paid.notify "$id"
run_case 'acknowledge only the released topic'
for key in orders.created orders.paid; do
    queue history "$key.notify" | jq -e --arg key "$key" '
      .topic==$key and .subscription=="notify" and .waiting==0 and .failed==0 and .active==0
      and [.entries[:6][].state]==["acknowledged","claimed","released","failed","claimed","retried"]
      and ([.entries[].id]|unique|length)==1' >/dev/null
done
stop
sql() { docker exec "$pg" psql -v ON_ERROR_STOP=1 -U postgres -Atqc "$1"; }
sql 'CREATE TABLE alerts(instance text NOT NULL, message_id bigint UNIQUE);
     CREATE TABLE paused_alerts (paused boolean); INSERT INTO paused_alerts VALUES (true)'
run_case 'queue independent orders'
CONSUME_ALERTS=first ./alerts &
first=$!
CONSUME_ALERTS=second ./alerts &
second=$!
for _ in {1..100}; do
    [[ $(sql 'SELECT count(*) FROM alerts') == 6 ]] && break
    sleep .05
done
[[ $(sql 'SELECT instance, count(message_id), count(*) FROM alerts GROUP BY instance ORDER BY instance') == $'first|2|3\nsecond|2|3' ]]
[[ $(sql 'SELECT count(*), count(DISTINCT lease_slot), sum(attempt) FROM senketsu_deliveries') == '6|4|4' ]]
sql 'DELETE FROM paused_alerts'
wait "$first"
first=''
wait "$second"
second=''
[[ $(sql 'SELECT count(*), sum(attempt) FROM senketsu_deliveries') == '2|0' ]]
CONSUME_ALERTS=recovery ./alerts
[[ $(sql 'SELECT count(*) FROM senketsu_deliveries') == 0 ]]
printf 'Per-instance cap: two processes each handled two orders and deferred a third without claiming it\n'
printf 'Topic-scoped subscriptions: discovery, plans, permissions, control, delivery and replay passed\n'
