def app_config:
  .kind == "config" and .service == "" and (.config_scope == "shared" or .config_scope == "global");

def config_scopes_valid:
  all(.[];
    if .kind == "config" then
      ((has("config_scope") | not) or .config_scope == "" or app_config) and
      ((has("config_schema") | not) or (.config_schema | type == "string")) and
      ((has("config_tags") | not) or (.config_tags | type == "array" and length <= 32 and
        all(.[]; type == "string" and test("\\A(?!encore)[a-z][a-z0-9_-]{0,62}:[a-z0-9_-]{0,63}\\z")) and
        length == (unique_by(split(":")[0]) | length)))
    else (has("config_scope") or has("config_schema") or has("config_tags")) | not end)
  and ([.[] | select(.kind == "config")] | group_by(.name) |
    all(.[]; length == 1 or all(.[]; app_config | not)));

def config_owner:
  if app_config then (if .config_scope == "global" then "all" else "shared" end) else .service end;

def global_config_reads($resources; $services):
  [$resources[] | select(app_config and .config_scope == "global") | .name as $name |
    $services[] | {service:., kind:"config", name:$name, action:"read"}];
