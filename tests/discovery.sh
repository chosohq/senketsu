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
cp -R codegen/discovery/workspace "$tmp/apps"
cd "$tmp"
workspace=$(<workspace.blood)
printf '%s\n' "${workspace/\"examples\/\*\"/\"examples\/*\", \"apps\/*\"}" >workspace.blood
export BLOOD_TOOLCHAIN=local
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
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
    jq -e '(.workloads.analytics.workload_grants | length == 2 and all(.action == "read"))
        and .workloads.analytics.runtime_env == ["SENKETSU_DB__READ_BOOKS","SENKETSU_STORAGE"]
        and .workloads.db.runtime_env == ["SENKETSU_DB_BOOKS","SENKETSU_STORAGE"]' >/dev/null
printf '%s\n' '{"groups":{"all":["catalog","reports"]}}' > grouped.json
bin/senketsu package plan catalog.json grouped.json development |
    jq -e '.workloads.all.runtime_env == ["SENKETSU_DB_BOOKS","SENKETSU_DB__READ_BOOKS","SENKETSU_STORAGE"]' >/dev/null
mv catalog.json original
jq '.uses[0].action="read"' original >catalog.json
if bin/senketsu plan >result 2>diag || [[ -s result ]]; then exit 1; fi
grep -Fq 'compiled catalog does not match' diag
grep -Fq 'examples/library/catalog/store.blood:16' diag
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
cat >"$extra" <<'BLOOD'
namespace library

fn sessions() -> senketsu.Cache { senketsu.Cache { name: "sessions" } }
fn first_session() -> Option<str>
    needs { std.sys.Env, std.sys.Net, std.sys.Dns, std.sys.Poll, std.sys.Clock, std.sys.Random, std.sys.TlsRoots }
    fails { senketsu.CacheError } {
    let reader = sessions().read()?
    defer reader.close()
    let group = reader.scans()
    let keys = group.scan<str>(senketsu.ScanOptions.default().pattern("user:*"))
    let .Some(key) = keys.next() else { return .None }
    .Some(key?)
}
fn primary() -> senketsu.CacheScanReader needs { std.sys.Env } fails { senketsu.CacheError } {
    sessions().read_primary()?
}
BLOOD
discover --locations | jq -e '
  [.uses[] | select(.kind == "cache")] == [{service:"catalog",kind:"cache",name:"sessions",action:"read"}]
  and ([.sites[] | select(.name == "sessions") | .operation] | sort) == ["read","read_primary"]
' >/dev/null
cat >"$extra" <<'BLOOD'
namespace library

fn changes() -> senketsu.Topic<str> { senketsu.Topic.utf8("updates").exactly_once() }
fn watch() -> senketsu.Subscription<str> { changes().subscription("audit") }
fn message(mut db: pg.Conn) needs { std.sys.Net, std.sys.Poll } fails { pg.Error } {
    let _ = changes().publish(mut db, "event")?
    let _ = watch().claim(mut db)?
}
BLOOD
discover | jq -e '
  any(.resources[]; .kind == "topic" and .name == "updates" and .detail == "raw:confirmed")
  and any(.resources[]; .kind == "subscription" and .name == "audit" and .detail == "updates")
  and any(.uses[]; .kind == "topic" and .action == "publish")
  and any(.uses[]; .kind == "subscription" and .action == "consume")
' >/dev/null
cat >>"$extra" <<'BLOOD'

fn traced(mut db: pg.Conn, mut ctx: senketsu.Context)
    needs { std.sys.Net, std.sys.Poll, std.sys.Clock, std.sys.Random, senketsu.Telemetry } fails { pg.Error } {
    let _ = changes().publish_traced(mut db, mut ctx, "event")?
    let _ = changes().publish_batch_traced(mut db, mut ctx, [senketsu.Publication { data: "event" }])?
    let _ = watch().claim_traced(mut db, "catalog")?
    let _ = watch().deliver_traced(mut db, "catalog", senketsu.TopicPolicy {}) { mut tx, msg, mut handler =>
        handler.log("catalog", msg.data)
        let _ = tx.simple_query("SELECT 1")?
    }?
}
BLOOD
discover --locations | jq -e '
  [.sites[] | select(.operation | endswith("_traced")) | [.operation,.name,.action]] | sort ==
    [["claim_traced","audit","consume"],["deliver_traced","audit","consume"],
     ["publish_batch_traced","updates","publish"],["publish_traced","updates","publish"]]
' >/dev/null
cat >"$extra" <<'BLOOD'
namespace library

struct Event { id: u64 = 0 }
impl senketsu.Protobuf for Event {
    fn write_proto(value: Event, mut writer: proto.Writer) { writer.uint64(1, value.id) }
    fn read_proto(mut reader: proto.Reader, data: [u8]) -> Event fails { proto.Error } {
        let value = Event {}
        while reader.next(data)? is .Some(field) { value.id = reader.uint64(data, field)? }
        value
    }
}
fn updates() -> senketsu.Topic<Event> { senketsu.Topic.protobuf<Event>("events").exactly_once() }
fn filtered() -> senketsu.Subscription<Event> { updates().subscription("local") }
fn register(mut db: pg.Conn) needs { std.sys.Net, std.sys.Poll } fails { pg.Error } {
    filtered().register_expression(mut db, "has(attrs.source)")?
    let _ = filtered().release(mut db, 1)?
}
BLOOD
discover --locations | jq -e '
  any(.resources[]; .kind == "topic" and .name == "events" and .detail == "protobuf:confirmed")
  and any(.sites[]; .operation == "register_expression" and .name == "local" and .action == "consume")
  and any(.sites[]; .operation == "release" and .name == "local" and .action == "consume")
' >/dev/null
printf 'Discovery: compiler bindings, reader grants, catalog agreement and rejected aliases passed\n'

root=apps
export SENKETSU_ENTRY=analytics.main SENKETSU_SOURCES=$root
"$blood" --frozen lint apps
BLOOD_NO_VERDICT_CACHE=1 "$blood" --frozen test apps
discover --locations > locations
jq -e '
  [.packages[].name] == ["analytics","inventory","support"]
  and [.components[].root] == ["apps/books","apps/views"]
  and [.services[].name] == ["catalog","reports"]
  and .services[1].calls == ["catalog"]
  and (.resources | length) == 3
  and ([.bindings[] | select(.resource.kind == "database")] | length == 2 and all(.resource.service == "catalog"))
  and any(.bindings[]; .symbol == "support.books" and .service == null and .named)
  and any(.sites[]; .binding == "support.books" and .at == "apps/views/reports.blood:6" and .operation == "read")
  and any(.sites[]; .binding == "inventory.covers" and .operation == "download")
  and any(.sites[]; .binding == "analytics.covers" and .operation == "upload")
  and .uses == [
    {service:"catalog",kind:"bucket",name:"book-covers",action:"write"},
    {service:"catalog",kind:"database",name:"books",action:"write"},
    {service:"reports",kind:"bucket",name:"book-covers",action:"read"},
    {service:"reports",kind:"bucket",name:"previews",action:"write"},
    {service:"reports",kind:"database",name:"books",action:"read"}
  ]' locations >/dev/null
discover > catalog.json
bin/senketsu plan >compiled
jq -e --slurpfile source catalog.json '.uses == $source[0].uses' compiled >/dev/null
bin/senketsu policy check policy.json --catalog catalog.json | jq -e '.ok' >/dev/null
bin/senketsu package plan catalog.json topology.json development |
    jq -e '.workloads.analytics.runtime_env == ["SENKETSU_DB__READ_BOOKS","SENKETSU_STORAGE"]
        and .workloads.analytics.service_discovery.catalog.env == "SENKETSU_SERVICE_CATALOG"' >/dev/null
bin/senketsu package plan catalog.json grouped.json development |
    jq -e '.workloads.all.colocated == ["catalog"] and (.workloads.all.workload_grants | length == 5)' >/dev/null
mv catalog.json original
jq '(.resources[] | select(.kind == "database")).service = "reports"' original >catalog.json
if bin/senketsu plan >result 2>diag || [[ -s result ]]; then exit 1; fi
grep -Fq 'compiled catalog does not match' diag
grep -Fq 'apps/books/resources.blood:3' diag

resources=apps/books/resources.blood
bindings=apps/support/bindings.blood
views=apps/views/reports.blood
component=apps/views/senketsu.service.json
mv apps/books/migrations apps/books/schema
mv "$resources" saved
source=$(<saved)
resources=apps/books/declarations.blood
printf '%s\n' "${source/\/migrations/\/schema}" >"$resources"
discover | cmp - original
cp "$resources" saved
cp "$bindings" shared
source=$(<saved)
alias=$(<shared)
printf '%s\n' "${source/\"books\"/\"novels\"}" >"$resources"
reject 'unresolved named resource'
grep -Fq 'apps/support/bindings.blood:3' diag
printf '%s\n' "${alias/\"books\"/\"novels\"}" >"$bindings"
discover | jq -e '([.resources[] | select(.kind == "database")] | length == 1 and .[0].name == "novels")
  and ([.uses[] | select(.kind == "database")] | length == 2 and all(.name == "novels"))' >/dev/null
cp saved "$resources"
cp shared "$bindings"
cp "$views" saved
source=$(<saved)
printf '%s\n' "${source/\"previews\"/\"book_covers\"}" >"$views"
reject 'duplicate resource'
grep -Fq 'apps/books/declarations.blood:7' diag
grep -Fq 'apps/views/reports.blood:3' diag
printf '%s\n' "${source/\"previews\"/\"previews\", name: \"duplicate\"}" >"$views"
reject 'duplicate resource option'
grep -Fq 'apps/views/reports.blood:3:' diag
printf '%s\n' "${source/support.reader_key(support.books().read())/let db = support.books()$'\n'    support.reader_key(db.read())}" >"$views"
reject 'direct tracked operation'
grep -Fq 'apps/views/reports.blood:6' diag
printf '%s\n' "${source/\"reports\", \"catalog\"/\"reports\", target()}" >"$views"
printf '\npriv fn target() -> str { "catalog" }\n' >>"$views"
reject 'indirect service lookup'
grep -Fq 'apps/views/reports.blood:15' diag
cp saved "$views"
printf '\npriv fn unowned() -> str fails { pg.Error } { reader_key(books().read())? }\n' >>"$bindings"
reject 'outside a service'
grep -Fq 'apps/support/bindings.blood:9' diag
cp shared "$bindings"
printf '\npub fn private_key() -> senketsu.Secret { senketsu.Secret { name: "Access", service: "catalog" } }\n' >>"$resources"
printf '\npriv fn cross_service() needs { std.sys.Env } { let _ = try inventory.private_key().optional() }\n' >>"$views"
reject 'wrong service for scoped operation'
grep -Fq 'apps/views/reports.blood:' diag
cp saved "$views"
cp "$component" saved
printf '%s\n' '{"name":"catalog"}' >"$component"
reject 'duplicate service'
grep -Fq 'apps/views/senketsu.service.json' diag
grep -Fq 'apps/senketsu.app.json:services[0]' diag
printf '%s\n' '{"name":"reports","calls":["unknown"]}' >"$component"
reject 'invalid service call'
cp saved "$component"
printf '%s\n' '{"app":"library","services":[{"name":"catalog","root":"books"},{"name":"web","root":"views"}]}' > apps/senketsu.app.json
reject 'overlapping service roots'
printf 'Discovery: local packages, shared readers, explicit owners, qualified operations and source diagnostics passed\n'
