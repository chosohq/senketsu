#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
catalog=$tmp/catalog.json
topology=$tmp/topology.json
plan() { bin/senketsu package plan "$@"; }
reject() {
    if "$@" >"$tmp/out" 2>"$tmp/err"; then
        printf 'unexpectedly accepted config input\n' >&2
        exit 1
    fi
    [[ ! -s $tmp/out && -s $tmp/err ]]
    if grep -q never-output "$tmp/err"; then exit 1; fi
}

jq -n '
  def resource($s; $n; $scope; $shape):
    {kind:"config",name:$n,service:$s,config_scope:$scope,config_schema:($shape|tojson)};
  def grant($s; $kind; $n): {service:$s,kind:$kind,name:$n,action:"read"};
  {type:"object",additionalProperties:false,required:["limit"],properties:{
    limit:{type:"integer",minimum:1,maximum:10},
    areas:{type:"array",items:{type:"string"}},
    nested:{type:"object",properties:{flag:{type:"boolean"},note:{type:"string"}},additionalProperties:false}
  }} as $limits |
  {app:"shop",services:[{name:"orders"},{name:"billing"},{name:"web"}],
    resources:[
      resource("orders";"Limits";"";$limits),
      resource("billing";"Limits";"";$limits),
      resource("";"Flags";"shared";($limits | .properties.token={"x-encore-secret":"ApiKey"})),
      resource("";"Notice";"global";{type:"object",additionalProperties:false,properties:{
        wide:{type:"integer"},signed:{type:"integer"}}}),
      {kind:"config",service:"orders",name:"PageSize"},
      {kind:"secret",service:"",name:"ApiKey",secret_scope:"shared",detail:"never-output"}
    ],
    uses:[grant("orders";"config";"Limits"),grant("billing";"config";"Limits"),
      grant("orders";"config";"PageSize"),
      (("orders","billing") as $s | grant($s;"config";"Flags"),grant($s;"secret";"ApiKey"))]}
' >"$catalog"
cat >"$topology" <<'JSON'
{
  "groups":{"api":["orders","web"],"worker":["billing"]},
  "config":{
    "orders":{"Limits":{"limit":2,"areas":["north","south"],"nested":{"flag":true,"note":"delete"}},"PageSize":17},
    "billing":{"Limits":{"limit":6}},
    "shared":{"Flags":{"limit":1}},
    "all":{"Notice":{"wide":18446744073709551615,"signed":-9223372036854775808}}
  },
  "preview":{"name":"pr-17","config":{
    "orders":{"Limits":{"areas":["west"],"nested":{"note":null}},"PageSize":5},
    "shared":{"Flags":{"limit":9}}
  }}
}
JSON
export SENKETSU_SECRET_SHARED__ApiKey=never-output
plan "$catalog" "$topology" development >"$tmp/dev"
plan "$catalog" "$topology" preview >"$tmp/preview"
jq -e '
  .workloads.api as $a | .workloads.worker as $w |
  ($a.app_configs | keys) == ["orders","web"] and ($w.app_configs | keys) == ["billing"] and
  $a.app_configs.orders.Limits.limit == 2 and $w.app_configs.billing.Limits.limit == 6 and
  $a.app_configs.orders.PageSize == 17 and $a.app_configs.orders.Flags == {"limit":1} and
  $a.app_configs.orders.Flags == $w.app_configs.billing.Flags and
  ($a.app_configs.web | keys) == ["Notice"] and $a.app_configs.web.Notice == $w.app_configs.billing.Notice and
  $a.service_grants.web == [] and all(.workloads[].service_grants[][]; .name!="Notice") and
  all(.workloads[]; any(.workload_grants[]; .kind=="config" and .name=="Notice" and .scope=="all")
    and any(.workload_grants[]; .kind=="config" and .name=="Flags" and .scope=="shared")
    and .runtime_env == ["SENKETSU_SECRET_SHARED__ApiKey"])
' "$tmp/dev" >/dev/null
jq -e '
  .workloads.api.app_configs.orders as $o | $o.Limits == {limit:2,areas:["west"],nested:{flag:true}} and
  $o.PageSize==5 and $o.Flags=={limit:9} and .workloads.worker.app_configs.billing.Flags==$o.Flags
' "$tmp/preview" >/dev/null
for file in "$tmp/dev" "$tmp/preview"; do
    [[ $(grep -o '18446744073709551615' "$file" | wc -l) == 3 ]]
    [[ $(grep -o -- '-9223372036854775808' "$file" | wc -l) == 3 ]]
done
jq '.resources |= reverse | .uses |= reverse | .services |= reverse' "$catalog" >"$tmp/reordered"
plan "$tmp/reordered" "$topology" preview | cmp "$tmp/preview" -
jq -ersf bin/resources.jq "$catalog" >"$tmp/local"
[[ $(<"$tmp/local") == shop ]]
printf '%s\n' '{"secret":{"ApiKey":"arn:aws:secretsmanager:us-east-1:111122223333:secret:shop-abcdef"}}' >"$tmp/bindings"
printf '%s\n' '{"api":{"secret":{"ApiKey":["get"]}},"worker":{"secret":{"ApiKey":["get"]}}}' >"$tmp/grants"
bin/senketsu package permissions "$catalog" "$topology" development aws "$tmp/bindings" "$tmp/grants" >"$tmp/iam"
jq -e 'all(.roles[]; (.operations|length)==1 and .operations[0].kind=="secret" and
    .policy.Statement[0].Action=="secretsmanager:GetSecretValue")' "$tmp/iam" >/dev/null
if grep -Eq 'never-output|18446744073709551615|app_configs' "$tmp/iam"; then exit 1; fi

printf '%s\n' '{"app":"shop","rules":[]}' >"$tmp/policy"
policy() { bin/senketsu policy check "$tmp/policy" --catalog "$@"; }
policy "$catalog" >"$tmp/base"
policy "$catalog" --baseline "$tmp/base" >"$tmp/same"
jq -e 'all(.uses[]; .name!="Notice") and
  ([.permissions[] | select(.name=="Notice" and .owner=="all")] | length)==3 and
  ([.permissions[] | select(.name=="Flags" and .owner=="shared")] | length)==2 and
  .changes.permissions=={added:[],removed:[]}' "$tmp/same" >/dev/null
printf '%s\n' '{"app":"shop","rules":[{"id":"notice","kind":"config","name":"Notice","action":"read","allow":["orders","billing"]}]}' >"$tmp/policy"
status=0
policy "$catalog" >"$tmp/denied" || status=$?
[[ $status == 1 ]]
jq -e '(.findings|length)==1 and .findings[0].service=="web" and .findings[0].owner=="all"' "$tmp/denied" >/dev/null
printf '%s\n' '{"app":"shop","workloads":[{"name":"app","services":["web","billing","orders"]}],
  "rules":[{"id":"flags","kind":"config","name":"Flags","action":"read","allow":["orders","billing"],"scope":"workload","effect":"warn"}]}' >"$tmp/policy"
policy "$catalog" --baseline "$tmp/base" >"$tmp/grouped"
jq -e '(.findings|length)==1 and .findings[0].service=="web" and .findings[0].owner=="shared" and
    .findings[0].workload=="app" and .changes.uses=={added:[],removed:[]}' "$tmp/grouped" >/dev/null
if grep -Eq 'never-output|config_schema|x-encore-secret' "$tmp/dev" "$tmp/preview" "$tmp/same" "$tmp/denied"; then exit 1; fi

for edit in '.resources[0].config_scope="global"' '.resources[2].name="Limits"' \
    '.resources[2].config_tags=["a:ok","a:dup"]' '.resources[3].config_scope="invalid"' \
    '.resources[5].config_schema="{}"' '.uses+=[{service:"web",kind:"config",name:"Notice",action:"read"}]'; do
    jq "$edit" "$catalog" >"$tmp/bad"
    reject plan "$tmp/bad" "$topology" development
    reject policy "$tmp/bad"
done
for edit in '.resources[5].secret_scope="global"' '.uses |= map(select(.kind!="secret" or .service!="billing"))' \
    '.resources[5].required_in="none"' '.resources[2].config_schema="never-output"'; do
    jq "$edit" "$catalog" >"$tmp/bad"
    reject plan "$tmp/bad" "$topology" development
done
for edit in '.config.orders.Limits.limit=0' 'del(.config.billing.Limits)' '.config.orders.PageSize=1.5' \
    '.preview.config.orders.PageSize=-1' '.config.orders.PageSize=2147483648' '.config.web={}' \
    '.config.web.Flags={"limit":4}' '.config.orders.Notice={}' '.config.shared.Notice={}' \
    '.config.all.Unknown={}' '.preview.config.shared.Flags.limit=11' '.preview.config.orders.Limits.limit=null' \
    '.config.orders.Limits.unknown="never-output"' '.config.shared.Flags.token="never-output"'; do
    jq "$edit" "$topology" >"$tmp/bad"
    reject plan "$catalog" "$tmp/bad" development
done
reject bin/senketsu package build "$catalog" "$tmp/bad" development "$tmp/artifacts"
[[ ! -e $tmp/artifacts ]]
plan "$catalog" "$topology" development | cmp "$tmp/dev" -
printf 'Scoped config package, policy, precision and recovery passed\n'
