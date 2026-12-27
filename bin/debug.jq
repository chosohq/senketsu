def fail($message): "senketsu: \($message)\n" | halt_error(1);
def invalid: fail("unexpected local dashboard response");
def number: type == "number" and . >= 0 and floor == .;
def text: type == "string";

def response:
  if utf8bytelength > $max_bytes + 3 then fail("dashboard response exceeds 4 MiB")
  elif endswith("000") then fail("cannot read the local dashboard; check bin/senketsu run and PORT")
  elif $command == "pubsub" and endswith("409") then fail("only dead letters or retries still in backoff can be released")
  elif $command == "pubsub" and endswith("403") then fail("queue control requires an unproxied local development app")
  elif $command == "pubsub" and endswith("404") then fail("unknown queue or message; use TOPIC.SUBSCRIPTION for shared names")
  elif endswith("200") | not then fail("local dashboard request failed; check PORT and the resource name")
  elif test("\\x00") then invalid
  else .[:-3] end;

def span:
  if all(.id, .parent, .name, .service, .kind, .resource; text)
     and all(.start_us, .duration_us; number) and (.ok | type == "boolean")
  then {id, parent, name, service, kind, resource, start_us, duration_us, ok}
  else invalid end;

def segment:
  {service, method, path, started_ms, duration_us, status, sampled}
  + (if $action == "get" then {spans: (.spans | map(span))} else {} end);

def bundle:
  {id: .[0].id, segment_count: length, segments: (reverse | sort_by(.started_ms) | map(segment))};

def traces:
  if type != "array" or length > 200 or any(.[];
      (all(.service, .method, .path; text) and (.id | test("\\A[0-9a-f]{32}\\z"))
       and all(.started_ms, .duration_us, .status; number) and (.sampled | type == "boolean")
       and (.spans | type == "array" and length <= 128)) | not)
  then invalid
  elif $action == "get" then
    map(select(.id == $name))
    | if length == 0 then fail("trace not in local history") else bundle end
  else
    to_entries | group_by(.value.id) | sort_by(.[0].key)
    | map(map(.value) | select(any(.[]; ($service == "" or .service == $service)
                                      and ($status == null or .status == $status))))
    | .[:$limit] | map(bundle)
  end;

def metric_labels:
  "(?<key>[A-Za-z_][A-Za-z0-9_]{0,31})=(?<val>\"(?:[^\"\\\\]|\\\\[\"\\\\n])*\")" as $field
  | if test("\\A\($field)(?:,\($field))*\\z") then
      reduce capture($field; "g") as $label ({};
        if has($label.key) then invalid else .[$label.key] = ($label.val | fromjson) end)
    else invalid end;

def metrics:
  split("\n")
  | map(select(. != "" and (startswith("#") | not))
        | (capture("\\A(?<name>[A-Za-z_:][A-Za-z0-9_:]{0,254})(?:\\{(?<labels>.+)\\})?[ \\t]+(?<value>-?[0-9]+(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)\\z") // invalid)
        | if .labels == null then del(.labels) else .labels |= metric_labels end
        | .value |= tonumber
        | if .value | isfinite then . else invalid end)
  | if length == 0 or (unique_by(.name, .labels) | length) != length then invalid
    elif $action == "get" then map(select(.name == $name))
        | if length == 0 then fail("metric not found")
          elif length == 1 and .[0].labels == null then .[0] else . end
    else . end;

def postgres:
  (.columns | length) as $width
  | if .error == "SQL queries and inserts are disabled for this dashboard" then
    fail("queries disabled; start the disposable app with SENKETSU_SQL=1")
  elif .error != "" then fail("PostgreSQL inspection failed; check the table or read-only query")
  elif (.columns | type == "array" and all(.[]; text)) and (.total | number) and (.total >= (.rows | length))
       and (.rows | type == "array" and all(.[]; type == "array" and length == $width
                                                and all(.[]; text or . == null)))
  then {columns, rows, total}
  else invalid end;

def bucket:
  if type != "array" or any(.[]; (all(.key, .revision, .etag, .content_type; text) and (.size | number)) | not)
  then invalid
  else map(select(.key | startswith($prefix))) | .[$offset:$offset+$limit]
       | map({key, size, content_type, etag, revision})
  end;

def pubsub:
  if (.subscription | test("\\A[a-z]([a-z0-9-]{0,61}[a-z0-9])?\\z"))
    and (.topic | test("\\A[a-z]([a-z0-9.-]{0,61}[a-z0-9])?\\z"))
    and (.subscription == $name or "\(.topic).\(.subscription)" == $name)
    and all(.paused,.can_control; type=="boolean") and all(.waiting,.active,.failed; number)
    and (if $action == "release" then (.release | IN("woken","requeued","discarded")) else has("release") | not end)
    and (.entries | type=="array" and length <= $limit and all(.[];
      (.id | test("\\A[1-9][0-9]{0,18}\\z")) and (.trace_id | test("\\A([0-9a-f]{32})?\\z"))
      and (.state | IN("waiting","active","delayed","expired","failed","published","claimed","acknowledged","released","retried","discarded"))
      and all(.attempt,.at_ms,.bytes; number)))
  then {topic, subscription, paused, can_control, waiting, active, failed,
        entries:[.entries[] | {id,state,attempt,at_ms,bytes,trace_id}]}
       + (if $action == "release" then {release} else {} end)
  else invalid end;

try (
  response
  | if $command == "metrics" then metrics
  else fromjson | if $command == "trace" then traces
                  elif $command == "postgres" then postgres
                  elif $command == "bucket" then bucket
                  elif $command == "pubsub" then pubsub
                  else invalid end
  end
) catch invalid
