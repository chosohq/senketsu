include "subscriptions";
include "secret-scopes";
include "config-scopes";

def require(test; message):
  if test then . else error("senketsu policy: " + message) end;

def documents:
  [fromstream(foreach inputs as $event ({};
    ($event[0] | if ($event | length) == 1 then .[:-1] else . end | [input_filename, .] | @json) as $path
    | require(has($path) | not; "duplicate JSON key or multiple documents in one file")
    | .[$path] = true;
    $event))]
  | require(length == $count; "expected one JSON document per file");

def only($fields): type == "object" and (keys - $fields == []);
def distinct_by(key): length == (unique_by(key) | length);
def valid_label: type == "string" and test("\\A[a-z]([a-z0-9-]{0,61}[a-z0-9])?\\z");
def scoped: .kind == "secret" or .kind == "config";
def owner: if .kind == "config" then config_owner else secret_owner end;
def resource_id:
  if scoped then "\(.kind):\(owner):\(.name)" else "\(.kind):\(.name)" end;

def owner_id($owners):
  if scoped and $owners["\(.kind):shared:\(.name)"] then "\(.kind):shared:\(.name)"
  elif scoped and $owners["\(.kind):all:\(.name)"] then "\(.kind):all:\(.name)"
  else resource_id end;

def valid_name:
  (.name | type == "string") and
  (if scoped then (.name | test("\\A[A-Za-z_][A-Za-z0-9_]{0,62}\\z"))
   elif .kind == "database" then (.name | test("\\A(?!senketsu_)[a-z]([a-z0-9_]{0,61}[a-z0-9])?\\z"))
   elif .kind == "topic" then (.name | test("\\A[a-z]([a-z0-9.-]{0,61}[a-z0-9])?\\z"))
   else (.name | valid_label) end);

def actions: {
  database: ["read", "write"], cache: ["read", "write"],
  bucket: ["read", "write", "delete", "list"], topic: ["publish"],
  subscription: ["consume"], secret: ["read"], config: ["read"], cron: ["run"]
};
def valid_kind: .kind as $k | ($k | type == "string") and (actions | has($k));
def valid_action:
  valid_kind and (.action | type == "string")
    and (.action as $a | .kind as $k | (actions[$k] | index($a) != null));
def known($index): type == "string" and (. as $k | $index | has($k));

def groups($services):
  (if has("workloads") then .workloads
   else [$services[] | {name, services: [.name]}] end)
  | require(type == "array" and all(.[];
       only(["name","services"]) and (.name | valid_label) and (.services | type == "array" and length > 0))
       and distinct_by(.name) and ([.[].services[]] | sort) == [$services[].name];
       "workloads must have unique names and assign every service exactly once")
  | map({name, services: (.services | sort)}) | sort_by(.name);

def rules($services; $resources):
  ($resources | INDEX([.kind, .name] | @json)) as $targets
  | .rules
  | require(type == "array"; "expected a rules array")
  | to_entries
  | map(.key as $i | .value
      | require(only(["id","kind","name","action","allow","effect","scope"]) and (.id | valid_label) and valid_action
          and (has("scope") == false or .scope == "workload")
          and (has("effect") == false or .effect == "warn" or .effect == "deny")
          and (.allow | type == "array" and all(.[]; known($services)) and distinct_by(.));
          "rules[\($i)]: expected id, kind/action, unique allowed services, optional workload scope and deny/warn effect")
      | require(has("name") == false or ([.kind, .name] | @json | known($targets));
          "rules[\($i)]: unknown resource")
      | {id, kind, action, allow: (.allow | sort), effect: (.effect // "deny")}
        + (if has("scope") then {scope} else {} end)
        + (if has("name") then {name} else {} end))
  | require(distinct_by(.id); "duplicate rule id")
  | sort_by(.id);

def permissions($workloads; $owners):
  INDEX($workloads[] | .name as $w | .services[] | {service: ., workload: $w}; .service) as $placement
  | map({workload: $placement[.service].workload, owner: ($owners[owner_id($owners)] | owner), kind, name, action})
  | unique_by(.workload, .kind, .name, .owner, .action);

def selector: [.kind, .action, .name] | @json;
def findings($rules; $owners; $workloads; $grants):
  INDEX($rules | map(.members = (.allow | INDEX(.))) | group_by(selector)[]; .[0] | selector) as $by_target
  | ($workloads | INDEX(.name)) as $groups
  | def matching($use): $by_target[$use | selector][]?, $by_target[$use | del(.name) | selector][]?;
    [.[] as $use
      | matching($use)
      | select(.scope == null)
      | select(.members | has($use.service) | not)
      | $use + {rule: .id, effect, allow, owner: ($owners[$use | owner_id($owners)] | owner)}]
    + [$grants[] as $grant
      | matching($grant)
      | select(.scope == "workload")
      | $groups[$grant.workload].services[] as $member
      | select(.members | has($member) | not)
      | $grant + {rule: .id, effect, allow, service: $member}];

def model($catalog; $policy):
  $catalog
  | require(type == "object" and (.app | valid_label)
      and (.services | type == "array" and length > 0 and length <= 65535)
      and (.resources | type == "array") and (.uses | type == "array");
      "expected a catalog with app, services, resources and explicit uses")
  | require($policy | only(["app","rules","workloads"]) and .app == $catalog.app;
      "policy must match the catalog app and contain only app, rules and optional workloads")
  | (.services
      | require(all(.[]; type == "object" and (.name | valid_label and (contains("--") | not)
          and . != "all" and . != "shared")) and distinct_by(.name); "invalid or duplicate service")
      | map({name}) | sort_by(.name)) as $services
  | ($services | INDEX(.name)) as $names
  | (.resources
      | require(secret_scopes_valid; "invalid or conflicting app secret scope")
      | require(config_scopes_valid; "invalid or conflicting config declaration")
      | map(require(type == "object" and valid_kind and valid_name and (app_secret or app_config or (.service | known($names)));
            "invalid resource kind, name or owner")
          | if .kind == "subscription" then {kind, name, service, detail}
            elif app_secret then {kind, name, service, secret_scope}
            elif app_config then {kind, name, service, config_scope} else {kind, name, service} end)
      | sort_by(resource_id, .detail)) as $resources
  | ($resources | subscription_targets | require(distinct_by(resource_id); "duplicate resource")) as $targets
  | ($targets | INDEX(resource_id)) as $owners
  | require(all($resources[]; .kind != "subscription" or
      ((.detail | type == "string") and ("topic:" + .detail | known($owners)))); "unknown subscription topic")
  | (.uses | to_entries
      | map(.key as $i | .value
          | require(only(["service","kind","name","action"]) and valid_action
              and (if .kind == "subscription" then (.name | type == "string") else valid_name end)
              and (.service | known($names)) and (owner_id($owners) | known($owners))
              and (.kind != "config" or $owners[owner_id($owners)].config_scope != "global")
              and (.kind != "subscription" or $owners[resource_id].service == .service);
              "uses[\($i)]: invalid service, resource or action")
          | {service, kind, name, action})
      | require(distinct_by(.); "duplicate use")
      | (. + global_reads($resources; [$services[].name]) | unique)
      | sort_by(.service, .kind, .name, .action)) as $uses
  | ($policy | groups($services)) as $workloads
  | ($policy | rules($names; $targets)) as $rules
  | ($uses + global_config_reads($resources; [$services[].name])) as $effective
  | ($effective | permissions($workloads; $owners)) as $permissions
  | {app, services: $services, resources: $resources, uses: $uses, workloads: $workloads,
     rules: $rules, permissions: $permissions, findings: ($effective | findings($rules; $owners; $workloads; $permissions))};

def allowed: all(.findings[]; .effect == "warn");
def format_id: "senketsu.policy.v1";
def baseline($app):
  require(type == "object" and .format == format_id and .app == $app
      and .ok == true and .pending_removals == []; "expected a successful baseline report for the same app")
  | model(.; {app, rules, workloads}) as $prior
  | require(($prior | allowed) and $prior == {app, services, resources, uses, workloads, rules, permissions, findings};
      "inconsistent baseline report")
  | $prior;

def difference($other):
  ($other | INDEX(tojson)) as $index | map(select((tojson | known($index)) | not));
def changes($prior; $next):
  reduce ["services","resources","uses","rules","workloads","permissions"][] as $k
    ({}; .[$k] = {added: ($next[$k] | difference($prior[$k])), removed: ($prior[$k] | difference($next[$k]))});

def removal_key: [resource_id, .detail] | @json;

documents
| model(.[1]; .[0]) as $next
| (if $count == 3 then (.[2] | baseline($next.app)) else null end) as $prior
| (if $prior then changes($prior; $next) else null end) as $changes
| ($next.resources | INDEX(removal_key)) as $remaining
| [($prior.resources // [] | subscription_targets)[] | resource_id] as $ids
| [($prior.resources // [] | to_entries[]) | .key as $i | .value
    | select(.kind != "cron" and .kind != "config")
    | select($remaining[removal_key] == null)
    | $ids[$i]] as $removals
| ($ARGS.positional | sort) as $confirmed
| require(($confirmed | distinct_by(.)) and ($confirmed - $removals == []);
    "each --confirm-remove must name a distinct stateful removal from this baseline")
| ($removals - $confirmed) as $pending
| $next + {format: format_id, changes: $changes, pending_removals: $pending, confirmed_removals: $confirmed,
    ok: (($next | allowed) and $pending == [])}
| ., (if .ok then empty else "" | halt_error(1) end)
