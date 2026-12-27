#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
root=examples/library
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/examples"
cp -R bin sdk workspace.blood package.lock "$tmp/"
cp -R codegen/discovery/fixture "$tmp/$root"
cd "$tmp"
export SENKETSU_ENTRY=library.main SENKETSU_SOURCES=$root
discover() { bin/senketsu discover "$root" "$@"; }
reject() {
    local reason=$1
    if discover >result 2>diag || [[ -s result ]] || ! grep -Fq "$reason" diag; then
        printf 'expected discovery rejection: %s\n' "$reason" >&2
        head -3 diag >&2
        exit 1
    fi
}
discover --locations > locations
jq -e '
  (.resources|length) == 2 and (.bindings|length) == 3
  and any(.bindings[]; .symbol == "library.ledger" and .named)
  and any(.sites[]; .operation == "read" and .at == "examples/library/reports/reader.blood:6")
  and .uses == [
    {service:"catalog",kind:"bucket",name:"covers",action:"write"},
    {service:"catalog",kind:"database",name:"books",action:"write"},
    {service:"reports",kind:"bucket",name:"covers",action:"read"},
    {service:"reports",kind:"database",name:"books",action:"read"}
  ]' locations >/dev/null
discover >catalog.json
bin/senketsu plan >compiled
jq -e --slurpfile source catalog.json '.uses == $source[0].uses' compiled >/dev/null
printf '%s\n' '{"app":"library","rules":[]}' > policy.json
bin/senketsu policy check policy.json --catalog catalog.json | jq -e '.ok and .findings == []' >/dev/null
printf '%s\n' '{"groups":{"db":["catalog"],"analytics":["reports"]}}' > topology.json
bin/senketsu package plan catalog.json topology.json development |
    jq -e '.workloads.analytics.workload_grants | length == 2 and all(.action == "read")' >/dev/null
mv catalog.json original
jq '.uses[0].action="read"' original >catalog.json
if bin/senketsu plan >result 2>diag || [[ -s result ]]; then exit 1; fi
grep -Fq 'compiled catalog does not match' diag
store=$root/catalog/store.blood
reader=$root/reports/reader.blood
mv "$store" "$root/catalog/resources.blood"
discover | cmp - original
mv "$root/catalog/resources.blood" "$store"
cp "$reader" saved
source=$(<saved)
printf '%s\n' "${source/\"books\"/\"missing\"}" >"$reader"
reject 'unresolved named resource'
printf '%s\n' "${source/ledger().read()/ledger().read_primary()}" >"$reader"
discover | cmp - original
printf '%s\n' "${source/reader_key(ledger().read())/let db = ledger()$'\n'    reader_key(db.read())}" >"$reader"
reject 'direct tracked operation'
cp saved "$reader"
mv "$reader" "$root/unowned.blood"
reject 'outside a service'
mv "$root/unowned.blood" "$reader"
extra=$root/catalog/other.blood
printf '%s\n' 'namespace library' 'fn duplicate() -> senketsu.Bucket { senketsu.Bucket { name: "covers" } }' >"$extra"
reject 'first declared at'
grep -q 'other.blood:2' diag
grep -q 'store.blood:7' diag
printf '%s\n' 'namespace library' 'fn computed() -> senketsu.Database { let n = "books"; senketsu.Database { name: n } }' >"$extra"
reject 'direct literal constructor'
printf '%s\n' 'namespace library' 'fn local() -> str { let db = senketsu.Database { name: "books" }; db.name.clone() }' >"$extra"
reject 'zero-argument resource binding'
printf '%s\n' 'namespace library' 'fn indirect(c: senketsu.Catalog, s: str) needs { std.sys.Env } { let _ = try c.resolve("catalog", s) }' >"$extra"
reject 'indirect service lookup'
rm "$extra"
printf '%s\n' 'namespace library' 'fn fact() -> str { "covers().delete(\"no\")" }' >"$extra"
discover | cmp - original
printf 'Discovery: compiler bindings, reader grants, catalog agreement and rejected aliases passed\n'
