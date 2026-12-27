#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
containers=()
cleanup() {
    if (( ${#containers[@]} )); then docker rm -fv "${containers[@]}" >/dev/null || true; fi
    if [[ -s $tmp/dist/images ]]; then xargs -r docker image rm <"$tmp/dist/images" >/dev/null || true; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cp -R bin sdk workspace.blood package.lock "$tmp/"
mkdir -p "$tmp/deploy/workloads"
cp -R deploy/workloads/{launcher,runtime.jq,Blood.Dockerfile} "$tmp/deploy/workloads/"
cp -R codegen/discovery/named "$tmp/examples"
cd "$tmp"
export BLOOD_TOOLCHAIN=local BLOOD_NO_VERDICT_CACHE=1 SENKETSU_ENTRY=analytics.main SENKETSU_STORAGE="$tmp/storage"
unset "${!SENKETSU_DB_@}" "${!SENKETSU_CACHE_@}" SENKETSU_SOURCES SENKETSU_RUNTIME SENKETSU_SECURITY_PROFILE SENKETSU_TARGET
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
start() {
    local port=$1
    shift
    container=$(docker run -d -p "127.0.0.1::$port" "$@")
    containers+=("$container")
    address=$(docker port "$container" "$port/tcp")
    [[ $address =~ ^127\.0\.0\.1:[0-9]+$ ]]
}
ready() {
    local deadline=$((SECONDS + 60))
    until docker exec "$@" >/dev/null 2>&1; do
        (( SECONDS < deadline )) || exit 1
        sleep .25
    done
}
reject() {
    if "$@" >out 2>diag || [[ -s out || ! -s diag ]]; then
        printf 'Expected refusal from %s\n' "$1" >&2
        exit 1
    fi
}
discover() { bin/senketsu discover examples "$@"; }
plan() { bin/senketsu package plan "$1" "$2" development "${@:3}"; }
policy() { bin/senketsu policy check policy.json --catalog "$1"; }
permissions() { bin/senketsu package permissions catalog.json split development aws providers "$1"; }
bad_binding() {
    local current reason=$3 file=examples/support/bindings.blood
    current=$(<"$file")
    printf '%s\n' "${current/"$1"/"$2"}" >"$file"
    reject discover
    grep -Fq "$reason" diag || { head -2 diag >&2; exit 1; }
    grep -Fq "$file:" diag
    printf '%s\n' "$current" >"$file"
}

start 8123 -e CLICKHOUSE_SKIP_USER_SETUP=1 \
    clickhouse/clickhouse-server:25.8-alpine@sha256:87e0a5b72f5465b18eacca7c76850e7ff551c9795c50e451f5646299e5e24146
ready "$container" clickhouse-client --query 'SELECT 1'
analytics=$container
docker exec "$container" clickhouse-client --query 'CREATE DATABASE books'
declarations=examples/books/declarations.blood
owner=$(<"$declarations")
printf '%s\n' "${owner/port: 8123/port: ${address##*:}}" >"$declarations"
if [[ -f sdk/clickhouse/prepare.blood ]]; then
    cat >examples/reports/prepared.blood <<'BLOOD'
namespace analytics

fn prepared_id() -> u64 needs { senketsu.ResourceBindings, std.sys.Net, std.sys.Poll, std.sys.Clock }
    fails { senketsu.InvalidPlan, senketsu.ClickHouseFetchError } {
    support.events()?.prepare("SELECT id FROM markers").fetch_one<u64>()?
}
BLOOD
    source=$(<examples/reports/reader.blood)
    check='if (prepared_id() ?? 0) != 29 { fail pg.Error.Config("wrong prepared result") }'
    printf '%s\n' "${source/let db = support.books/$check$'\n'    let db = support.books}" >examples/reports/reader.blood
fi
discover --locations >locations
if [[ -f sdk/clickhouse/prepare.blood ]]; then
    jq -e 'any(.sites[]; .at=="examples/reports/prepared.blood:5" and .operation=="prepare" and .action=="read" and .binding=="support.events")
        and ([.uses[]|select(.service=="reports" and .kind=="clickhouse")]|length==1 and .[0].action=="read")' locations >/dev/null
fi
jq -e '
    .source.version == 1 and .source.root == "examples" and (.resources|length) == 8
    and ([.bindings[]|select(.named)]|length == 6 and all(.service == null))
    and ([.resources[]|select(.name=="books")|.kind]|sort == ["clickhouse","database"])
    and any(.sites[]; .service=="reports" and .binding=="support.events" and .operation=="query" and .action=="read")
    and any(.sites[]; .service=="reports" and .binding=="inventory.covers" and .operation=="attrs")
    and any(.sites[]; .binding=="support.covers" and .operation=="download_version")
    and ([.sites[]|select(.operation=="upload_if_absent")]|length==2)
    and ([.uses[]|select(.service=="reports" and .kind=="bucket" and .action=="write")]|length==1)
    and ([.uses[]|select(.kind=="subscription")|[.service,.name]]|sort==
        [["catalog","books.updated.notify"],["reports","books.changed.notify"]])
    and all(.uses[]|select(.service=="reports" and (.kind|IN("cache","database","clickhouse"))); .action=="read")
' locations >/dev/null
discover >catalog.json
store=examples/books/store.blood
cp "$declarations" original
cp "$store" writer
printf '%s\n' 'namespace analytics' >examples/reports/relocated.blood
grep '^pub fn books()' original >>examples/reports/relocated.blood
grep -v '^pub fn books()' original >"$declarations"
source=$(<writer)
printf '%s\n' "${source/books().open()/support.books().open()}" >"$store"
discover --locations >relocated
jq -e --slurpfile previous catalog.json '
    .uses==$previous[0].uses and ([.resources[]|select(.kind=="database")]|length==1 and .[0].service=="reports")
    and any(.bindings[]; .symbol=="analytics.books" and .at=="examples/reports/relocated.blood:2")
    and any(.sites[]; .binding=="support.books" and .service=="catalog" and .action=="write")
' relocated >/dev/null
reject discover --check catalog.json
grep -Fq 'examples/reports/relocated.blood:2' diag
mv original "$declarations"
mv writer "$store"
rm examples/reports/relocated.blood
reject discover --check relocated
discover | cmp - catalog.json
"$blood" --frozen lint examples
bin/senketsu build -o ./library
bin/senketsu plan >compiled
jq -e --slurpfile source catalog.json '.uses==$source[0].uses and .source.version==1' compiled >/dev/null
printf '%s\n' '{"groups":{"api":["catalog"],"worker":["reports"]}}' >"split"
printf '%s\n' '{"groups":{"all":["catalog","reports"]}}' >grouped
printf '%s\n' '{"app":"library","rules":[]}' >policy.json
policy compiled | jq -e 'any(.permissions[]; .workload=="reports" and .kind=="clickhouse" and .owner=="catalog" and .action=="read")' >/dev/null
plan compiled split >plan.json
jq -e '
    .workloads.worker.runtime_env == ["SENKETSU_CACHE__READ_SESSIONS","SENKETSU_DB__READ_BOOKS","SENKETSU_STORAGE"]
    and .workloads.api.runtime_env == ["SENKETSU_CACHE_SESSIONS","SENKETSU_DB_BOOKS","SENKETSU_STORAGE"]
    and any(.workloads.worker.resource_bindings.reports[]; .kind=="topic" and .detail=="raw:confirmed" and .name=="books.changed")
    and all(.workloads.worker.service_grants.reports[]; .kind!="topic")
' plan.json >/dev/null
plan catalog.json grouped | jq -e '
    .workloads.all.runtime_env|length==5' >/dev/null
printf '%s\n' '{"api":"analytics.main","worker":"analytics.main"}' >entries
SENKETSU_SOURCES=examples bin/senketsu package build compiled split development dist --entries entries --mount-runtime
image=$(jq -er '.worker.image' dist/images.json)
mounted() {
    local pin
    pin=$(sha256sum <"$1")
    docker run --rm --network none --read-only -e "SENKETSU_RUNTIME_SHA256=${pin%% *}" \
        -v "$tmp/catalog.json:/app/catalog.json:ro" -v "$tmp/$1:/app/runtime.json:ro" "$image" check
}
jq '(.resource_bindings.reports[]|select(.kind=="bucket")).service="reports"' dist/worker.runtime.json >stale
chmod 0444 catalog.json stale
reject mounted stale
grep -Fq 'Workload placement does not match this image' diag
mounted dist/worker.runtime.json
password=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
reader=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
start 5432 -e POSTGRES_PASSWORD="$password" -e POSTGRES_DB=books postgres:17-alpine
ready "$container" pg_isready -q -h 127.0.0.1 -U postgres
docker exec -i "$container" psql -v ON_ERROR_STOP=1 -U postgres -d books >/dev/null <<SQL
CREATE TABLE markers (id integer PRIMARY KEY);
CREATE ROLE library_reader LOGIN PASSWORD '$reader';
ALTER ROLE library_reader IN DATABASE books SET default_transaction_read_only = on;
GRANT SELECT ON markers TO library_reader;
SQL
export SENKETSU_TEST_DATABASE_URL="postgres://postgres:$password@$address/postgres?sslmode=disable"
export SENKETSU_DB_BOOKS="postgres://postgres:$password@$address/books?sslmode=disable"
export SENKETSU_DB__READ_BOOKS="postgres://library_reader:$reader@$address/books?sslmode=disable"
start 6379 redis:7-alpine
ready "$container" redis-cli -e ping
docker exec "$container" redis-cli -e ACL SETUSER reader on ">$reader" +get +select '~senketsu:sessions:marker' >/dev/null
export SENKETSU_CACHE_SESSIONS="redis://$address/0"
export SENKETSU_CACHE__READ_SESSIONS="redis://reader:$reader@$address/0"
api() { jq '.workloads.api' plan.json >runtime.json; ./library "$@"; }
worker() {
    jq '.workloads.worker' plan.json >runtime.json
    env -u SENKETSU_CACHE_SESSIONS -u SENKETSU_DB_BOOKS ./library "$@"
}
reject worker report
docker exec "$analytics" clickhouse-client --query 'CREATE TABLE books.markers (id UInt64) ENGINE = Memory'
api start
worker register
api publish
SENKETSU_DB__READ_BOOKS=$SENKETSU_DB_BOOKS reject worker report
SENKETSU_CACHE__READ_SESSIONS="redis://reader:wrong@$address/0" reject worker report
worker report
for edit in '.service_grants.reports += [{kind:"cache",name:"sessions",action:"write"}]' \
    '(.resource_bindings.reports[]|select(.kind=="bucket")).service="reports"' \
    '(.resource_bindings.reports[]|select(.kind=="clickhouse")).port=0' \
    '.resource_bindings.reports=[]' 'del(.resource_bindings)'; do
    jq ".workloads.worker | $edit" plan.json >runtime.json
    reject ./library report
done
worker receive
api confirm
worker report

cat >providers <<'JSON'
{
    "topic":{"books.changed":"arn:aws:sns:us-east-1:111122223333:changed","books.updated":"arn:aws:sns:us-east-1:111122223333:updated"},
    "subscription":{"books.changed.notify":"https://sqs.us-east-1.amazonaws.com/111122223333/changed","books.updated.notify":"https://sqs.us-east-1.amazonaws.com/111122223333/updated"},
    "bucket":{"book-covers":"library-covers"},
    "get-version":{"book-covers":"library-covers"},
    "get-range":{"book-covers":"library-covers"}
}
JSON
cat >grants <<'JSON'
{
    "api":{"topic":{"books.changed":["publish"],"books.updated":["publish"]},"subscription":{"books.updated.notify":["pull","ack"]}},
    "worker":{"bucket":{"book-covers":["get-version","create"]},"subscription":{"books.changed.notify":["pull","ack"]}}
}
JSON
permissions grants | jq -e 'any(.roles.worker.operations[]; .action=="get-version")' >/dev/null
for edit in '.worker.bucket["book-covers"]=["get-range"]' '.worker.bucket["book-covers"]=["delete"]' \
    '.worker.topic={"books.changed":["publish"]}' '.worker.subscription={"books.updated.notify":["pull"]}'; do
    jq "$edit" grants >bad
    reject permissions bad
done
for edit in '(.resources[]|select(.kind=="bucket")).bucket.versioned=false' \
    '(.resources[]|select(.kind=="clickhouse")).service="reports"' \
    '.uses += [{service:"reports",kind:"database",name:"books",action:"write"}]' \
    '.uses |= map(select(.kind!="cache"))' '.source.operations=[]' '.source.version=2'; do
    jq "$edit" catalog.json >bad
    reject plan bad split
    reject policy bad
done
mv "$declarations" examples/books/moved.blood
discover | cmp - catalog.json
discover --locations | jq -e 'any(.bindings[]; .symbol=="inventory.covers" and (.at|startswith("examples/books/moved.blood:")))' >/dev/null
mv examples/books/moved.blood "$declarations"
bad_binding 'Bucket.named("book-covers")' 'Bucket.named("books")' 'unresolved named resource'
bad_binding 'ClickHouse.named("books")' 'ClickHouse.named("missing")' 'unresolved named resource'
bad_binding 'Cache.named("sessions")' 'Cache.named("missing")' 'unresolved named resource'
bad_binding 'Bucket.named("book-covers")' 'Bucket.named("book-covers".clone())' 'literal named reference'
bad_binding 'Topic.named_utf8("books.changed")?' 'Topic.named_utf8("books.changed")?.exactly_once()' 'literal named reference'
bad_binding 'Topic.named_utf8("books.changed")' 'Topic.named_utf8("books.updated")' 'incompatible named topic'
bad_binding 'Topic.named_utf8("books.changed")' 'Topic.named<str>("books.changed")' 'incompatible named topic'
extra=examples/reports/conflict.blood
printf '%s\n' 'namespace analytics' 'fn duplicate() -> senketsu.Bucket { senketsu.Bucket { name: "book_covers" } }' >"$extra"
reject discover
grep -Fq 'duplicate resource' diag
grep -Fq "$declarations:" diag
grep -Fq "$extra:" diag
printf '%s\n' 'namespace analytics' 'fn duplicate() -> senketsu.Subscription<str> { updates().subscription("notify") }' >"$extra"
reject discover
grep -Fq 'duplicate resource subscription books.updated.notify' diag
rm "$extra"
mv examples/reports/reader.blood reader
source=$(<reader)
printf '%s\n' "${source/let changed = support.covers()?.upload(/let b = support.covers()?; let changed = b.upload(}" >examples/reports/reader.blood
reject discover
grep -Fq 'direct tracked operation' diag
mv reader examples/reports/reader.blood
printf '\nfn no_owner() needs { senketsu.ResourceBindings, std.sys.Fs, std.sys.Env } fails { senketsu.InvalidPlan } { let _ = try covers()?.exists("key") }\n' >>examples/support/bindings.blood
reject discover
grep -Fq 'outside a service' diag
head -n -2 examples/support/bindings.blood >clean
mv clean examples/support/bindings.blood
discover | cmp - catalog.json

printf 'Named resources: source agreement, scoped operations, split SDK calls and recovery passed\n'
