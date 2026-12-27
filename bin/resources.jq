def valid_name:
  type == "string" and test("\\A[a-z]([a-z0-9_-]{0,61}[a-z0-9])?\\z");

def managed:
  select(.kind == "database" or .kind == "cache")
  | if (.name | valid_name | not) or (.kind == "database" and (.name | contains("-")))
    then error("invalid \(.kind) resource name") else . end
  | (if .kind == "database" then "DB" else "CACHE" end) as $prefix
  | [.kind, .name, "SENKETSU_\($prefix)_\(.name | ascii_upcase | gsub("-"; "_"))"];

if length != 1 then error("expected one app plan") else .[0] end
| if (.app | valid_name | not) or (.resources | type != "array")
  then error("expected an app name and a resources array") else . end
| (.resources | map(managed) | sort) as $rows
| if ($rows | length) != ($rows | unique_by(.[2]) | length)
  then error("duplicate database or cache environment key") else . end
| .app, ($rows[] | @tsv)
