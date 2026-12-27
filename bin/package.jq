include "object-scopes";
include "subscriptions";
include "secret-scopes";
include "resource-graph";

def require(ok; message): if ok then . else error("package: " + message) end;
def only($fields): type == "object" and (keys - $fields == []);
def distinct: length == (unique | length);
def slug: type == "string" and length <= 63 and test("\\A[a-z][a-z0-9]*(-[a-z0-9]+)*\\z");
def component: slug and . != "all" and . != "shared";
def env_key: ascii_upcase | gsub("-"; "_");
def scoped: .kind == "secret" or .kind == "config";
def resource_key: [.kind, .name, (if scoped then .service else "" end)] | join(":");
def resource_name:
  .kind as $k | .name | type == "string" and length <= 63 and
  (if $k == "secret" or $k == "config" then test("\\A[A-Za-z_][A-Za-z0-9_]*\\z")
   elif $k == "database" then test("\\A[a-z]([a-z0-9_]*[a-z0-9])?\\z") and (startswith("senketsu_") | not)
     and . != "template0" and . != "template1"
   elif $k == "topic" then test("\\A[a-z]([a-z0-9.-]*[a-z0-9])?\\z")
   elif $k == "clickhouse" then clickhouse_name
   else slug end);

def validate_catalog:
  {uses: [], resources: []} + .
  | require((.app | slug) and (.services | type == "array" and length > 0)
      and (.resources | type == "array") and (.uses | type == "array"); "invalid catalog")
  | [.services[].name] as $names
  | require($names | all(component) and distinct; "invalid or duplicate service")
  | require(all(.services[]; .name as $caller | ({calls: []} + .).calls |
      type == "array" and distinct and index($caller) == null and (. - $names == [])); "invalid service call")
  | require((.resources | secret_scopes_valid) and all(.resources[]; . as $r | resource_name and valid_resource_options and (actions | has($r.kind))
      and (app_secret or ((.service | component) and ($names | index($r.service) != null)))); "invalid resource")
  | (.resources | subscription_targets) as $targets
  | require([$targets[] | normalized_id | resource_key] | distinct; "duplicate resource")
  | INDEX($targets[]; resource_key) as $resources
  | require(all($targets[] | select(.kind == "subscription");
      .detail as $topic | ($topic | type == "string") and ($resources["topic:\($topic):"] != null)); "subscription without a topic")
  | require(all(.uses[]; . as $u | only(["service", "kind", "name", "action"])
      and (if .kind == "subscription" then (.name | type == "string") else resource_name end)
      and (.service | component) and (.action | type == "string")
      and ($names | index($u.service) != null) and (actions[.kind] | index($u.action) != null)
      and ($resources[resource_key] != null or (.kind == "secret" and $resources["secret:\(.name):"] != null))
      and ((.kind != "cron" and .kind != "subscription") or $resources[resource_key].service == .service));
      "invalid use, action, owner or resource reference")
  | require(.uses | distinct; "duplicate resource use")
  | .uses |= sort_by(.service, .kind, .name, .action);

def origin:
  type == "string" and length <= 267 and
  test("\\Ahttps?://[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*(:[1-9][0-9]{0,4})?\\z")
  and (split(":") | length == 2 or (.[2] | tonumber) <= 65535);

def validate_origins:
  require(all(.[]; type == "array" and length > 0 and (.[0] | origin)
      and all(.[]; . == "*" or origin))
    and ([.[][] | if startswith("https://") then rtrimstr(":443") else rtrimstr(":80") end] | distinct);
    "invalid, ambiguous or missing gateway origin");

def validate_config($uses):
  require(type == "object" and all(to_entries[];
    .key as $service | .value | type == "object" and length > 0 and all(to_entries[];
      .key as $name | (.value | type == "number" and floor == . and . >= 0 and . <= 2147483647)
      and any($uses[]; .kind == "config" and .service == $service and .name == $name)));
    "expected unsigned integer settings with explicit config access");

def validate_topology($c):
  [.groups | to_entries[] | .value[]] as $assigned
  | [$c.services[].name] as $names
  | require(only(["groups","workers","gateways","config","preview"])
      and (.groups | type == "object" and all(to_entries[];
        (.key | slug) and (.value | type == "array" and length > 0)))
      and ($assigned | sort) == ($names | sort); "assign each service exactly once to a nonempty workload")
  | {workers: {}, gateways: {}, config: {}} + .
  | require(.workers | type == "object" and (keys - $names == []) and
      all(.[]; type == "array" and all(component) and distinct); "invalid worker placement")
  | require(.gateways | type == "object" and all(to_entries[];
      .key as $gateway | .value.service as $service |
      ($gateway | component) and ($service | component) and (.value | only(["service","origins"]))
      and ($names | index($service) != null and (index($gateway) == null or $gateway == $service)));
      "invalid gateway name or host service")
  | (.gateways | map_values(.origins) | validate_origins) as $base
  | (.config | validate_config($c.uses)) as $config
  | if has("preview") then
      .preview |= ({config: {}, origins: {}} + .)
      | require(.preview | only(["name","config","origins"]) and (.name | slug and . != "development")
          and (.origins | type == "object" and (keys - ($base | keys) == [])); "invalid preview overlay")
      | (.preview.config | validate_config($c.uses)) as $overrides
      | ($base + .preview.origins | validate_origins) as $origins
      | if $environment == "preview" then .config = ($config * $overrides)
          | .gateways |= with_entries(.value.origins = $origins[.key])
        else . end
    else require($environment != "preview"; "preview requires an explicit overlay") end
  | .config |= map_values(map_values(floor))
  | .gateways |= map_values(.canonical = .origins[0]);

def bridge_kind: . == "bucket" or . == "topic" or . == "subscription" or . == "secret";
def provider_id($kind):
  type == "string" and
  (if $kind == "bucket" then test("\\A[a-z0-9][a-z0-9-]{1,61}[a-z0-9]\\z")
   elif $target == "gcp" then test("\\Aprojects/[a-z0-9-]{1,30}/\($kind)s/[A-Za-z0-9_-]{1,255}\\z")
   elif $kind == "topic" then test("\\Aarn:aws:sns:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]{1,256}\\z")
   elif $kind == "subscription" then test("\\Ahttps://sqs\\.[a-z0-9-]+\\.amazonaws\\.com/[0-9]{12}/[A-Za-z0-9_-]{1,80}\\z")
   else test("\\Aarn:aws:secretsmanager:[a-z0-9-]+:[0-9]{12}:secret:[A-Za-z0-9/_+=.@-]{1,512}\\z") end);

def provider_map($grants; $operations):
  if $target == "self-hosted" then {}
  else reduce ($grants[] | select(.kind | bridge_kind)) as $grant ({};
    $providers[0][$grant.kind][$grant.name] as $id
    | require($id | provider_id($grant.kind); "missing or invalid provider identifier")
    | .[$grant.kind][$grant.name] = $id
    | if $grant.kind == "bucket" then
        reduce (object_scopes | to_entries[] | select(.value == $grant.action) | .key) as $op (.;
          if $providers[0][$op][$grant.name] == $id and permits_bucket($operations; $grant.name; $op)
          then .[$op][$grant.name] = $id else . end)
      else . end)
  end;

def workload($c; $t; $meta; $placement; $workers; $group):
  ($t.groups[$group] | sort) as $hosted
  | ([$c.services[] | select($placement[.name] == $group) | .calls[]?] | unique) as $calls
  | [$c.uses[] | select($placement[.service] == $group)] as $uses
  | INDEX($uses[] | select(.kind == "database" and .action == "write"); [.service, .name] | @json) as $writers
  | INDEX($c.resources[] | select(app_secret); .name) as $app_keys
  | ($uses + global_reads($c.resources; [$hosted[0]])) as $effective
  | ($effective | map(if .kind == "secret" and $app_keys[.name] then .scope = ($app_keys[.name] | secret_owner)
      elif scoped then .scope = .service else . end | del(.service)) | unique) as $grants
  | bucket_operations($c; $hosted) as $ops
  | {
      metadata: ($meta + {workload: $group}),
      hosted_services: $hosted,
      hosted_workers: [$workers | to_entries[] | select(.value == $group) | .key] | sort,
      hosted_gateways: [$t.gateways | to_entries[] | select($placement[.value.service] == $group) | .key] | sort,
      gateways: $t.gateways,
      colocated: [$calls[] | select($placement[.] == $group)],
      service_discovery: (reduce ($calls - $hosted)[] as $s ({};
        .[$s] = {base_url: "http://\($placement[$s]):9400", env: "SENKETSU_SERVICE_\($s | env_key)"})),
      service_grants: (reduce $hosted[] as $s ({}; .[$s] = [$uses[] | select(.service == $s) | del(.service)])),
      workload_grants: $grants,
      provider_bindings: provider_map($grants; $ops),
      app_configs: ($t.config | with_entries(select($placement[.key] == $group))),
      runtime_env: ([$effective[] |
        if .kind == "secret" and $target == "self-hosted" then
          if $app_keys[.name] then "SENKETSU_SECRET_\($app_keys[.name].secret_scope | ascii_upcase)__\(.name)"
          else "SENKETSU_SECRET_SERVICE_\(.service | env_key)__\(.name)" end
        elif .kind == "database" and .action == "read" and $c.source != null then
          . as $use | $c.source.readers[] | select(.service==$use.service and .name==$use.name)
          | if .action == "read_primary" then "SENKETSU_DB__PRIMARY_\(.name | env_key)" else "SENKETSU_DB__READ_\(.name | env_key)" end
        elif .kind == "database" then
          if $writers[[.service, .name] | @json] then "SENKETSU_DB_\(.name | env_key)"
          else "SENKETSU_DB__READ_\(.name | env_key)" end
        elif .kind == "cache" and $c.source != null then
          . as $use | $c.source.operations[] | select(.kind=="cache" and .service==$use.service and .name==$use.name)
          | if .action == "read" then "SENKETSU_CACHE__READ_\(.name | env_key)" else "SENKETSU_CACHE_\(.name | env_key)" end
        elif .kind == "cache" then "SENKETSU_CACHE_\(.name | env_key)"
        elif .kind == "bucket" and $target == "self-hosted" then "SENKETSU_STORAGE"
        else empty end] | unique)
    } | if $c.source != null then .resource_bindings = resource_bindings($c; .service_grants) | .bucket_operations = $ops else . end;

def plan:
  require(($catalog | length) == 1 and ($topology | length) == 1; "expected one catalog and one topology")
  | ($catalog[0] | validate_catalog) as $c
  | ($topology[0] | validate_topology($c)) as $t
  | if $target != "self-hosted" then
      require(($providers | length) == 1 and
        ($providers[0] | only(["bucket","topic","subscription","secret","cache","database","dead_letter"] + (object_scopes|keys)));
        "expected one provider bindings map")
      | require(all($providers[0] | to_entries[] | select(.key as $k | object_scopes | has($k));
          .value | type=="object" and all(to_entries[];
            (.value | provider_id("bucket")) and .value == $providers[0].bucket[.key]));
          "object operations require matching bucket identifiers")
      | require([$c.resources[] | select(.kind == "secret") | .name] | distinct;
          "the cloud bridge cannot disambiguate service-scoped secrets")
      | require([$c.uses[] | select(.kind == "subscription") | $providers[0].subscription[.name]] | distinct;
          "ambiguous physical subscription binding")
      | require($c.source == null or all("bucket","topic"; . as $kind |
          ([$c.uses[] | select(.kind == $kind) | .name] | unique | map($providers[0][$kind][.]) | distinct));
          "ambiguous physical resource binding")
    else . end
  | {app: $c.app, target: $target, environment:
      (if $environment == "preview" then {name: $t.preview.name, type: "ephemeral"}
       else {name: "development", type: "development"} end)} as $meta
  | (reduce ($t.groups | to_entries[]) as $g ({}; reduce $g.value[] as $s (.; .[$s] = $g.key))) as $placement
  | (reduce ($t.workers | to_entries[]) as $w ({}; reduce $w.value[] as $name (.;
      .["\($w.key).\($name)"] = $placement[$w.key]))) as $workers
  | {metadata: $meta, placement: $placement, workers: $workers, gateways: $t.gateways,
     workloads: (reduce ($t.groups | keys[]) as $g ({}; .[$g] = workload($c; $t; $meta; $placement; $workers; $g)))};

try plan catch error(if startswith("package: ") then . else "invalid package manifest" end)
