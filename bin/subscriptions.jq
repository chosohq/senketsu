def valid_concurrency:
  (has("max_concurrency") | not) or
  (.kind == "subscription" and (.max_concurrency | type == "number" and . == floor and . >= 1 and . <= 2147483647));

def subscription_targets:
  (map(select(.kind == "subscription")) | group_by(.name)
    | INDEX(.[] | select(length > 1); .[0].name)) as $repeated
  | map(if .kind == "subscription" and $repeated[.name] != null
        then .name = "\(.detail).\(.name)" else . end);
