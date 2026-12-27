#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
catalog=policy/fixtures/catalog.json
deny=policy/fixtures/deny.json
grouped=policy/fixtures/grouped.json
warn=$scratch/warn.json
baseline=$scratch/baseline.json
out=$scratch/report.json
bad=$scratch/invalid.json

check() {
    local status=0 expected=$1
    shift
    bash bin/policy check "$@" >"$out" 2>"$scratch/err" || status=$?
    if [[ $status != "$expected" ]]; then
        printf 'Expected exit %s, got %s for policy check %s\n' "$expected" "$status" "$*" >&2
        head "$scratch/err" >&2
        exit 1
    fi
    if [[ $expected == 2 ]]; then
        [[ ! -s $out && -s $scratch/err ]]
    else
        jq -es --argjson code "$expected" 'length == 1 and .[0].ok == ($code == 0)' "$out" >/dev/null
    fi
}

check 1 "$deny" --catalog "$catalog"
jq -e '.findings == [{rule:"orders-writers", effect:"deny", allow:["orders"],
    service:"reports", owner:"orders", kind:"database", name:"orders", action:"write"}]' "$out" >/dev/null
cp "$out" "$scratch/denied.json"
jq '.rules[0].effect = "warn"' "$deny" >"$warn"
check 0 "$warn" --catalog "$catalog"
jq -e --slurpfile denied "$scratch/denied.json" '
    .findings == ($denied[0].findings | map(.effect = "warn")) and
    .changes == null and (.uses | length == 6) and (.workloads | length == 3) and
    (.permissions | length == 6 and all(.[]; .workload != "web"))' "$out" >/dev/null
cp "$out" "$baseline"
jq '.rules += [{id:"audit",kind:"database",name:"orders",action:"write",allow:[],effect:"warn"}]' "$deny" >"$scratch/mixed"
check 1 "$scratch/mixed" --catalog "$catalog"
jq -e '([.findings[].effect] | sort) == ["deny","warn","warn"]' "$out" >/dev/null
check 1 "$deny" --catalog "$catalog" --baseline "$baseline"
jq -e '.changes.rules.added[0].effect == "deny" and .changes.rules.removed[0].effect == "warn"
    and .changes.permissions == {added:[],removed:[]}' "$out" >/dev/null
check 0 "$grouped" --catalog "$catalog" --baseline "$baseline"
jq -e --slurpfile prior "$baseline" '
    .uses == $prior[0].uses and .findings == $prior[0].findings and
    .workloads == [{name:"backend", services:["orders","reports","web"]}] and
    (.permissions | length == 5 and all(.[]; .workload == "backend")) and
    ([.permissions[] | select(.kind == "secret") | .owner] == ["orders","reports"]) and
    .changes.permissions == {added:.permissions,removed:$prior[0].permissions} and
    .changes.uses == {added:[],removed:[]}' "$out" >/dev/null

jq '.rules = [{id:"isolate-writer",scope:"workload",kind:"database",action:"write",allow:["orders","reports"]}]' "$grouped" >"$scratch/workload"
check 1 "$scratch/workload" --catalog "$catalog" --baseline "$baseline"
jq -e '.findings == [{rule:"isolate-writer",effect:"deny",workload:"backend",service:"web",
  kind:"database",name:"orders",action:"write",owner:"orders",allow:["orders","reports"]}]' "$out" >/dev/null
jq 'del(.workloads)' "$scratch/workload" >"$scratch/split"
check 0 "$scratch/split" --catalog "$catalog"
cp "$out" "$scratch/split-report"
jq '.rules[0].effect="warn" | .rules += [{id:"scope",scope:"workload",kind:"secret",name:"Key",
  action:"read",allow:["orders","reports"]}]' "$scratch/workload" >"$scratch/scoped"
check 1 "$scratch/scoped" --catalog "$catalog" --baseline "$scratch/split-report"
jq -e '(.findings | length) == 3 and ([.findings[] | select(.rule == "scope").owner] | sort) == ["orders","reports"]
    and all(.findings[]; .service == "web" and .workload == "backend")' "$out" >/dev/null
jq '.rules[0].scope="invalid"' "$scratch/workload" >"$bad"
check 2 "$bad" --catalog "$catalog"

jq '.services |= reverse | .resources |= reverse | .uses |= reverse |
    .resources[0].detail = "not-for-report" | .services[0].description = "not-for-report"' "$catalog" >"$scratch/sorted"
check 0 "$warn" --catalog "$scratch/sorted"
cmp "$baseline" "$out"
jq '.uses += [{service:"web",kind:"bucket",name:"bills",action:"list"}]' "$catalog" >"$scratch/more"
check 0 "$warn" --catalog "$scratch/more" --baseline "$baseline"
jq -e '.changes.uses.added == [{service:"web",kind:"bucket",name:"bills",action:"list"}] and
    .changes.permissions.added == [{workload:"web",owner:"reports",kind:"bucket",name:"bills",action:"list"}]
    and .changes.permissions.removed == []' "$out" >/dev/null
jq '(.resources[] | select(.kind=="database").service) = "web"
    | .resources |= map(select(.kind!="cron" and .kind!="config"))' "$catalog" >"$scratch/moved"
check 0 "$warn" --catalog "$scratch/moved" --baseline "$baseline"
jq -e '.pending_removals == [] and (.changes.resources.removed | length == 3)' "$out" >/dev/null
jq '.resources += [{service:"orders",kind:"topic",name:"replacement"}] |
    (.resources[] | select(.kind=="subscription").detail) = "replacement"' "$catalog" >"$scratch/retarget"
check 1 "$warn" --catalog "$scratch/retarget" --baseline "$baseline"
jq -e '.pending_removals == ["subscription:summary"]' "$out" >/dev/null

jq '.uses = [] | .resources = []' "$catalog" >"$scratch/removed"
removed=("$warn" --catalog "$scratch/removed" --baseline "$baseline")
check 1 "${removed[@]}"
jq -e '.pending_removals == ["bucket:bills","cache:sessions","database:orders","secret:orders:Key",
    "secret:reports:Key","subscription:summary","topic:orders.created"] and
    .findings == [] and .permissions == [] and (.changes.permissions.removed | length == 6)' "$out" >/dev/null
check 1 "${removed[@]}" --confirm-remove database:orders
jq -e '.confirmed_removals == ["database:orders"] and (.pending_removals | length == 6)' "$out" >/dev/null
check 2 "${removed[@]}" --confirm-remove database:orders --confirm-remove database:orders
check 2 "${removed[@]}" --confirm-remove secret:Key
check 2 "${removed[@]}" --confirm-remove cron:daily
check 0 "${removed[@]}" --confirm-remove database:orders --confirm-remove cache:sessions \
    --confirm-remove secret:orders:Key --confirm-remove secret:reports:Key --confirm-remove bucket:bills \
    --confirm-remove subscription:summary --confirm-remove topic:orders.created
jq -e '.pending_removals == [] and (.confirmed_removals | length == 7)' "$out" >/dev/null
jq '.resources |= map(select(.kind != "cache"))' "$catalog" >"$scratch/no-cache"
check 1 "$deny" --catalog "$scratch/no-cache" --baseline "$baseline" --confirm-remove cache:sessions
jq -e '.findings[0].effect == "deny" and .pending_removals == []' "$out" >/dev/null

for fault in '.app="other"' '.rules=null' '.unknown=[]' '.rules[0].effect="warning"' '.rules[0].effect=false' \
    '.rules[0].effect=null' '.rules[0].action="consume"' '.rules[0].action=["write"]' \
    '.rules[0].name="unknown"' '.rules[0].allow=["unknown"]' '.rules[0].allow=["orders","orders"]' \
    '.rules[0].except=[]' '.rules += .rules' '.workloads=[]' '.workloads[0].services=["web"]' \
    '.workloads[0].services += ["orders"]' '.workloads[0].services[1]="missing"' \
    '.workloads=[{name:"a",services:["orders"]},{name:"a",services:["web","reports"]}]'; do
    jq "$fault" "$grouped" >"$bad"
    check 2 "$bad" --catalog "$catalog"
done
for fault in 'del(.uses)' '.uses += [.uses[0]]' '.uses[0].name="missing"' '.uses[0].service="bad"' \
    '.uses[0].action="list"' '.uses[0].extra=true' '.uses[-1].service="web"' '.services += [.services[0]]' \
    '.services[2].name="all"' '.resources[0].service="missing"' '.resources[1].name="bad\n"' \
    '.resources[1].kind="other"' '.resources[4].detail="missing"' '.resources += [.resources[0]]'; do
    jq "$fault" "$catalog" >"$bad"
    check 2 "$warn" --catalog "$bad"
done
for fault in '.app="other"' '.permissions=[]' 'del(.resources)' '.ok=false' '.format="other"'; do
    jq "$fault" "$baseline" >"$bad"
    check 2 "$warn" --catalog "$catalog" --baseline "$bad"
done
for invalid in '' ' ' '{' 'null' '{} {}' '{"app":"shop","rules":[{}],"rules":[]}' \
    '{"app":"shop","rules":[{"id":"r","kind":"database","action":"write","effect":"deny","effect":"warn","allow":[]}]}'; do
    printf '%s' "$invalid" >"$bad"
    check 2 "$bad" --catalog "$catalog"
done
check 2 "$scratch/missing" --catalog "$catalog"
check 2 "$warn" --catalog "$catalog" --baseline "$scratch/denied.json"
check 2 "$warn" --catalog "$catalog" --confirm-remove database:orders
check 2 "$warn" --catalog "$catalog" --catalog "$catalog"
check 2 "$warn" --catalog "$catalog" --baseline
check 2 "$warn" --catalog "$catalog" --apply true

if [[ $# == 1 ]]; then
    check 0 policy/storefront.json --catalog "$1"
else
    bin/senketsu policy check policy/storefront.json >"$out"
fi
jq -e '.ok and .app == "storefront" and any(.findings[]; .effect == "warn" and .service == "reports"
    and .owner == "orders" and .kind == "database" and .name == "orders" and .action == "write") and
    any(.uses[]; .service == "orders" and .kind == "database" and .action == "write")' "$out" >/dev/null
echo 'Policy checks, workload previews and stateful removal gates passed'
