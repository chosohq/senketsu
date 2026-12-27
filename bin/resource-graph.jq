include "subscriptions";

def actions: {
  database: ["read", "write"], cache: ["read", "write"], clickhouse: ["read", "write"],
  bucket: ["read", "write", "list", "delete"], topic: ["publish"],
  subscription: ["consume"], secret: ["read"], config: ["read"], cron: ["run"]
};

def clickhouse_name: test("\\A(?!(?:encore|senketsu)[_-])[a-z]([a-z0-9_-]{0,61}[a-z0-9])?\\z");
def normalized_id:
  if .kind == "clickhouse" then .name |= gsub("-"; "_") else . end;

def valid_resource_options:
  ((has("port") | not) or (.kind == "clickhouse" and (.port | type == "number" and floor == . and . >= 1 and . <= 65535)))
  and ((has("bucket") | not) or (.kind == "bucket" and (.bucket | type == "object"
      and keys - ["versioned","object_retention","storage_class","public_base_url"] == []
      and (.versioned | type == "boolean") and (.object_retention | type == "boolean")
      and (.storage_class | IN("Standard","Infrequent","Cold","Auto"))
      and ((has("public_base_url") | not) or (.public_base_url | type == "string" and test("\\Ahttps://[a-zA-Z0-9_./:-]+\\z"))))));

def resource_bindings($c; $services):
  ($c.resources | subscription_targets | INDEX(.[]; [.kind,.name] | @json)) as $targets
  | reduce $services[] as $service ({};
      .[$service] = ([$c.uses[] | select(.service == $service and (.kind | IN("database","clickhouse","cache","bucket","topic","subscription")))
        | $targets[[.kind,.name] | @json]
        | if .kind == "subscription" then $targets[["topic",.detail] | @json] else . end
        | {kind,name,service} + (if .kind == "topic" then {detail} else {port,bucket} | with_entries(select(.value != null)) end)]
        | unique_by(.kind,.name)));

def bucket_operations($c; $services):
  if $c.source == null then null else
    [$c.source.operations[] | select(.kind == "bucket" and (.service as $s | $services | index($s) != null))
      | {name, action:({
          attrs:"attrs",exists:"attrs",attrs_version:"attrs-version",download:"get",download_if_etag:"get",
          download_range:"get-range",download_range_if_match:"get-range",download_range_if_etag:"get-range",
          download_version:"get-version",download_version_range:"get-version",list:"list",list_page:"list",
          upload:"put",upload_if_absent:"create",upload_if_match:"put-if-match",upload_if_etag:"put-if-match",
          replace_metadata_if_match:"replace-metadata-if-match",replace_metadata_if_etag:"replace-metadata-if-match",
          delete:"delete",delete_if_match:"delete-if-match",delete_if_etag:"delete-if-match"
        }[.action])} | select(.action != null)] | unique
  end;

def permits_bucket($ops; $name; $action):
  $ops == null or any($ops[]; .name == $name and .action == $action);
