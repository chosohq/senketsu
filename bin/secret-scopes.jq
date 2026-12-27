def app_secret:
  .kind == "secret" and .service == "" and (.secret_scope == "shared" or .secret_scope == "global");

def secret_scopes_valid:
  all(.[]; (has("secret_scope") | not) or app_secret) and
  ([.[] | select(.kind == "secret")] | group_by(.name) |
    all(.[]; length == 1 or all(.[]; app_secret | not)));

def secret_owner:
  if app_secret then (if .secret_scope == "global" then "all" else "shared" end) else .service end;

def global_reads($resources; $services):
  [$resources[] | select(app_secret and .secret_scope == "global") | .name as $name |
    $services[] | {service:., kind:"secret", name:$name, action:"read"}];
