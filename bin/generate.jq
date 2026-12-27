def check(condition; message):
  if condition then . else error(message) end;

def optional($key; $default):
  if has($key) then .[$key] else $default end;

def object_with($allowed; $what):
  check(type == "object" and (keys - $allowed | length == 0) and
        (optional("description"; "") | type == "string") and (optional("summary"; "") | type == "string");
        "invalid or unsupported \($what)");

def identifier:
  type == "string" and test("\\A[A-Za-z][A-Za-z0-9_]{0,62}\\z")
  and (IN("namespace","priv","pub","fn","struct","enum","const","test","requires","ensures","view",
          "mut","move","let","if","else","match","loop","for","recur","continue","while","return",
          "break","region","self","Self","true","false") | not);

def routes:
  check($service | test("\\A[a-z][a-z0-9-]{0,62}\\z") and
        (endswith("-") or contains("--") or IN("all","shared") | not); "invalid service name")
  | check(.services | type == "array"; "expected a catalog plan")
  | [.services[] | select(.name == $service)]
  | check(length == 1; "unknown or duplicate service: \($service)")
  | .[0].routes | check(type == "array"; "expected catalog routes")
  | reduce .[] as $r ({};
      ($r | check((.method | type == "string") and (.path | type == "string") and
                  (optional("public"; false) | type == "boolean"); "invalid catalog route")) as $route
      | "\($route.method) \($route.path)" as $key
      | check(has($key) | not; "duplicate catalog route: \($key)")
      | .[$key] = ($route.public == true));

def scalar:
  object_with(["type","format","description"]; "scalar schema")
  | if .type == "string" and (has("format") | not) then "str"
    elif .type == "boolean" and (has("format") | not) then "bool"
    elif .type == "integer" and optional("format"; "int64") == "int64" then "i64"
    elif .type == "integer" and .format == "int32" then "i32"
    elif .type == "number" and optional("format"; "double") == "double" then "f64"
    elif .type == "number" and .format == "float" then "f32"
    else error("unsupported scalar type or format") end;

def schema($models):
  if has("$ref") then
    check(keys == ["$ref"] and (.["$ref"] | type == "string" and startswith("#/components/schemas/"));
          "expected a literal local schema reference")
    | .["$ref"] | ltrimstr("#/components/schemas/") as $name
    | check($models | has($name); "unknown local schema reference")
    | $name
  elif .type == "array" then
    object_with(["type","items","description"]; "array schema")
    | "Vec<\(.items | schema($models))>"
  else scalar end;

def references:
  [.. | objects | select(has("$ref")) | .["$ref"] | ltrimstr("#/components/schemas/")] | unique;

def model($models):
  object_with(["type","required","properties","description"]; "object schema")
  | check(.type == "object" and (.properties | type == "object" and length > 0 and length <= 128);
          "expected an object schema with 1..128 properties")
  | (.properties | keys) as $names
  | (optional("required"; []) | check(type == "array" and length == (unique | length)
                                     and (. - $names | length == 0); "invalid required properties")) as $required
  | {refs: references, fields: [
      $names[] as $name
      | check($name | identifier; "invalid property name")
      | {name: $name, type: (.properties[$name] | schema($models)), required: ($required | index($name) != null)}
    ]};

def model_order($models):
  {remaining: ($models | keys), done: []}
  | until(.remaining == [];
      .done as $done
      | [.remaining[] | select(($models[.].refs - $done) == [])] as $ready
      | check($ready != []; "recursive schema references are unsupported")
      | .done += $ready | .remaining -= $ready)
  | .done;

def parameters:
  optional("parameters"; [])
  | check(type == "array" and length <= 32; "expected at most 32 parameters")
  | map(object_with(["name","in","schema","required","description"]; "parameter")
        | check((.name | identifier) and (.in | IN("path","query"))
                and (optional("required"; false) | type == "boolean")
                and (.in != "path" or .required == true); "invalid path or query parameter")
        | .type = (.schema | scalar | check(IN("str","bool","i32","i64"); "unsupported parameter type")));

def json_body($models):
  .content | check(type == "object" and keys == ["application/json"]; "expected application/json content")
  | .["application/json"] | object_with(["schema"]; "JSON media type") | .schema | schema($models);

def response($models):
  check(type == "object"; "expected responses")
  | to_entries
  | map(check(.key | test("\\A([1-5][0-9]{2}|default)\\z"); "invalid response status")
        | .value |= (object_with(["description","content"]; "response")
                     | check(.description | type == "string"; "missing response description")
                     | if has("content") then json_body($models) else null end))
  | map(select(.key | startswith("2")))
  | check(length == 1 and (.[0].key | IN("200","201","202","203")) and .[0].value != null;
          "expected one JSON success response (200..203)")
  | .[0].value;

def operation($models; $path; $method; $inherited):
  object_with(["operationId","parameters","requestBody","responses","description","summary"]; "operation")
  | check(.operationId | identifier and (IN("resolve","clone","copy") | not); "missing or invalid operationId")
  | ($inherited + parameters
     | check(length == (unique_by(.in, .name) | length); "duplicate parameter")) as $params
  | ($path | split("/") | map(select(startswith("{")) | .[1:-1])) as $names
  | check(($names | length) <= 16 and ($names | sort) == ([$params[] | select(.in == "path") | .name] | sort);
          "path parameters must match template segments exactly")
  | (if $method == "GET" then
       check(has("requestBody") | not; "GET cannot take a body") | null
     else
       .requestBody | object_with(["required","content","description"]; "requestBody")
       | check(.required == true; "expected a required JSON request body") | json_body($models)
     end) as $body
  | {name: .operationId, path: $path, method: $method, body: $body, result: (.responses | response($models)),
     params: [$names[] as $name | $params[] | select(.in == "path" and .name == $name)],
     query: ([$params[] | select(.in == "query")] | sort_by(.name)),
     refs: ([.requestBody, (.responses | to_entries[] | select(.key | startswith("2")) | .value)] | references)};

def operations($models; $routes):
  check(type == "object"; "expected OpenAPI paths")
  | [to_entries[]
     | .key as $path
     | check($path | length <= 2048 and startswith("/") and
             (. == "/" or (split("/")[1:] | all(test("\\A([A-Za-z0-9._~-]+|\\{[A-Za-z][A-Za-z0-9_]*\\})\\z")
                                               and (IN(".","..") | not))));
             "invalid path; parameters must be whole segments")
     | .value | object_with(["get","post","put","patch","delete","parameters","summary","description"]; "path item or HTTP method")
     | parameters as $inherited
     | del(.parameters,.summary,.description) | to_entries[]
     | (.key | ascii_upcase) as $method
     | "\($method) \($path)" as $key
     | check($routes | has($key); "undeclared catalog route: \($key)")
     | try (.value | operation($models; $path; $method; $inherited) | .public = $routes[$key])
       catch error("\($key): \(.)")]
  | check(length == (unique_by(.name) | length); "duplicate operationId")
  | map(select($mode == "internal" or .public)) | sort_by(.name);

def fields($derive; $name):
  (if all(.[]; .type | IN("bool","i32","i64","f32","f64")) then "Copy, " else "" end) as $copy
  | ["@derive(\($copy)\($derive))", "pub struct \($name) {",
   (.[] | if .required then "    pub \(.name): \(.type),"
          else (if $derive == "std.Json" then "    @std.Json(omit_empty)" else empty end),
               "    pub \(.name): Option<\(.type)> = .None," end),
   "}"] | join("\n");

def client:
  ["pub struct Client {", "    priv peer: senketsu.Client,", "}", "",
   "pub fn Client.resolve(plan: senketsu.Catalog, caller: str) -> Client",
   "    needs { std.sys.Env } fails { senketsu.CallError } {",
   (if $mode == "internal" then
      "    Client { peer: plan.resolve(caller, \"\($service)\")? }"
    else
      "    senketsu.validate_security() ?? fail .Configuration",
      "    if senketsu.external_security() { fail .Configuration }",
      "    let origin = std.sys.Env.var(\"SENKETSU_GATEWAY\") ?? fail .Configuration",
      "    Client { peer: plan.client(caller, \"\($service)\", origin)? }"
    end), "}"] | join("\n");

def segment:
  ["priv fn segment(mut path: str, value: str) fails { senketsu.CallError } {",
   "    if value.is_empty() || value == \".\" || value == \"..\" || value.len() > 2048 { fail .Configuration }",
   "    for i in 0..value.len() {",
   "        let ch = value.byte(i)",
   "        if ch < 32 || ch == 127 || ch == '/' || ch == '\\\\' { fail .Configuration }",
   "    }",
   "    std.url.encode_component(mut path, value)",
   "}"] | join("\n");

def path_lines:
  .params as $params
  | (.path | split("\\{[A-Za-z][A-Za-z0-9_]*\\}"; "")) as $parts
  | "    let path = \"\($parts[0])\"",
    (range(0; $params | length) as $i
     | $params[$i] as $param | "path_\($param.name)" as $arg
     | (if $param.type == "str" then "    segment(mut path, \($arg))?"
        else "    path.push(http.format_param(\($arg)))" end),
       (if $parts[$i+1] != "" then "    path.push(\"\($parts[$i+1])\")" else empty end)),
    (if .query != [] then
       (.query[] | select(.type == "str") |
         if .required then "    if query.\(.name).len() > 8192 { fail .Configuration }"
         else "    if query.\(.name) is .Some(value) && value.len() > 8192 { fail .Configuration }" end),
       "    let suffix = http.format_query(query)",
       "    if !suffix.is_empty() {", "        path.push(\"?\")", "        path.push(suffix)", "    }"
     else empty end),
    (if .params != [] or .query != [] then "    if path.len() > 8192 { fail .Configuration }" else empty end);

def method:
  "Query_\(.name)" as $query
  | (["client: Client", "mut ctx: senketsu.Context", (.params[] | "path_\(.name): \(.type)"),
      (if .query != [] then "query: \($query)" else empty end),
      (if .body then "body: \(.body)" else empty end)] | join(", ")) as $args
  | (if .query != [] then .query | fields("http.Query"; $query) else empty end),
    (["pub fn Client.\(.name)(\($args)) -> \(.result)",
      "    needs { http.Client, std.sys.Clock } fails { senketsu.CallError } {",
      path_lines,
      "    client.peer.call<\(.body // "str"), \(.result)>(mut ctx, \"\(.method)\", path, \(if .body then "body" else "\"\"" end))?",
      "}"] | join("\n"));

check(length == 2; "expected a plan and an OpenAPI document")
| check($namespace | split(".") | length > 0 and length <= 8 and all(identifier and test("\\A[a-z]")); "invalid Blood namespace")
| (.[0] | routes) as $routes
| .[1] | object_with(["openapi","info","paths","components"]; "OpenAPI document")
| check((.openapi | type == "string" and test("\\A3\\.[01]\\.[0-9]+\\z")) and
        (.info.title | type == "string" and length > 0) and (.info.version | type == "string" and length > 0);
        "expected OpenAPI 3.0 or 3.1 and info.title/version")
| (optional("components"; {}) | object_with(["schemas"]; "components") | optional("schemas"; {})
   | check(type == "object" and length <= 128; "expected at most 128 component schemas")) as $schemas
| check(all($schemas | keys[]; identifier and test("\\A[A-Z]") and
            (IN("Client","Vec","Option","String","Substring") or startswith("Query_") | not)); "invalid schema name")
| check(all(.. | objects | select(has("$ref")); keys == ["$ref"] and
            (.["$ref"] | type == "string" and startswith("#/components/schemas/") and
             (ltrimstr("#/components/schemas/") as $name | $schemas | has($name)))); "invalid local reference")
| ($schemas | map_values(model($schemas))) as $models
| model_order($models) as $order
| (.paths | operations($models; $routes)) as $ops
| (reduce ($order | reverse[]) as $name ([$ops[].refs[]] | unique;
     if index($name) != null then . + $models[$name].refs | unique else . end)) as $used
| ["namespace \($namespace)",
   ($used[] as $name | $models[$name].fields | fields("std.Json"; $name)),
   (if $ops != [] then client else empty end),
   (if any($ops[].params[]; .type == "str") then segment else empty end),
   ($ops[] | method)] | join("\n\n")
