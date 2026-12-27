# Workload packaging

`bin/senketsu package plan` turns an explicit, validated Senketsu catalog and
placement file into one JSON document. It doesn't run the app, contact a cloud,
or read credentials. Use `build` with `--entries` for a Blood workspace or
without that flag for a standalone library demonstration.

## Build any workspace member

```sh
bin/senketsu setup
mkdir -p .senketsu
SENKETSU_ENTRY=hello.main bin/senketsu plan > .senketsu/hello.json
printf '%s\n' '{"groups":{"web":["greeter"]},"gateways":{"edge":{"service":"greeter","origins":["http://hello.localhost"]}}}' > .senketsu/placement.json
printf '%s\n' '{"web":"hello.main"}' > .senketsu/entries.json
bin/senketsu package build .senketsu/hello.json .senketsu/placement.json development .senketsu/hello --entries .senketsu/entries.json
docker compose -f .senketsu/hello/compose.json up -d
docker compose -f .senketsu/hello/compose.json port web 9400
docker compose -f .senketsu/hello/compose.json down
```

`--entries` maps each workload name to exactly one qualified entry from the locked workspace. Use a dedicated `namespace` and `pub fn main()` when an entry provides `std.sys.Host`. A group can host multiple services; multiple groups can share a program if it respects its bindings. The packager compiles each distinct entry once per build with `BLOOD_CPU=generic`. It does not automatically rewrite a monolith into independent programs. See the [split storefront](../isolated/README.md) for a working API and separate consumer.

Outputs: `images.json` maps groups to entries and unique local tags. By default each distroless nonroot image contains the program, `runtime.json` and an initially empty data directory with the declared bucket lock files. Keep secrets out of source code and manifests. Bind public assets, secrets, migrations and persistent storage separately at launch. The output directory must be new. A failed build removes the staged images.

`SENKETSU_RUNTIME=/app/runtime.json` selects the baked deployment file. The SDK's `Runtime` checks it against the compiled catalog and suppresses HTTP routes of unhosted services before listening. Workers can use `senketsu.Workload.load(plan, "/app/runtime.json")` to check their job names and grants before opening resources. This checks consistency, not authorization. Enforce privileges at the resource and network boundary; arbitrary application code can ignore the runtime.

The generated `compose.json` is a **local HTTP wiring example**, not a production deployment. It exposes only declared gateway workloads, on random loopback ports. Direct service pairs share internal networks. Supply your own infrastructure and security overlays. Passing `aws BINDINGS` or `gcp BINDINGS` after `--entries FILE` filters provider identifiers and pins the target. Use the matching external profile, not the local HTTP example, for those images.

## Promote one image

Use `--entries FILE --mount-runtime [aws|gcp BINDINGS]` to export bindings **outside** the image. The selected environment and optional provider affect the output files, not the Docker context. The image contains the same generic-CPU host-built program and data layout, plus a Blood launcher and a placement descriptor: app, workload, hosted service names, calls, declared uses, worker and gateway names. It has no fallback `runtime.json`. The local Compose example mounts each exported file read-only and passes the corresponding `runtime_sha256` from `images.json`.

Starting with the `hello` inputs above, in Bash:

```sh
set -euo pipefail
out=.senketsu/release
jq '.preview={name:"pr-42",origins:{edge:["http://preview.localhost"]}}' \
    .senketsu/placement.json >.senketsu/topology.json
package=(.senketsu/hello.json .senketsu/topology.json)
bin/senketsu package build "${package[@]}" development "$out" --entries .senketsu/entries.json --mount-runtime
image=$(docker image inspect -f '{{.Id}}' "$(jq -er .web.image "$out/images.json")")
docker compose -f "$out/compose.json" up -d --no-build
docker compose -f "$out/compose.json" down

bin/senketsu package plan "${package[@]}" preview | jq -eS .workloads.web >"$out/preview.json"
chmod 0444 "$out/preview.json"
pin=$(sha256sum <"$out/preview.json" | cut -d' ' -f1)
docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges \
    -e SENKETSU_BIND_ALL=1 -e "SENKETSU_RUNTIME_SHA256=$pin" \
    --mount "type=bind,src=$PWD/$out/preview.json,dst=/app/runtime.json,readonly" \
    -p 127.0.0.1:9400:9400 "$image"
```

For a release, pin the image by digest. Run `package plan` with the reviewed catalog and placement for each destination. Export `.workloads.<group>` for each workload; approve and store the **exact bytes** and lowercase SHA-256 separately in trusted deployment configuration. Don't calculate the expected checksum from an untrusted mount at boot. Protect the parent directory (the builder uses mode 0700); the non-secret file must be readable by UID 65532. Mount a regular file, at most 16 MiB, read-only at `/app/runtime.json`. Keep it unchanged for the process lifetime. Set `SENKETSU_RUNTIME_SHA256` from the approved release and retain the image's `SENKETSU_RUNTIME` path. Update the file and checksum together and recreate the container to change environments.

The launcher checks those inputs, the security profile and target, development/ephemeral metadata, placement, exact service grants and declared peers before replacing itself with `/app/app` and forwarding arguments. A missing file, stale checksum or different workload fails before the app starts. The pin detects drift, not a malicious operator controlling both inputs. Use `Runtime` or `Workload.load` for compiled-catalog checks. The application and operator remain responsible for settings, provider mappings, database roles and the actual peer environment. For AWS or GCP supply matching `SENKETSU_TARGET` and [external security](../secure/README.md); the loopback HTTP example is not that deployment. Changing the service grouping, workers, gateway list or grants requires rebuilding. The default baked mode, standalone library demo and existing deployment templates do not opt in automatically.

Alternatively, the **same mounted image** can consume a pinned infrastructure
JSON file or an Encore runtime configuration (inline or file) **instead of**
the native `runtime.json`. See [runtime inputs and SDK metadata](runtime-inputs.md)
for wire formats, deployment values, precedence, safety checks and limits.

This is Senketsu's JSON handoff, not an Encore config parser, supervisor or in-container compiler. Compare the [Encore build](https://encore.dev/docs/self-host/build), [CI/CD](https://encore.dev/docs/self-host/ci-cd) and [infrastructure](https://encore.dev/docs/self-host/configure-infra) guides with v2.0.6's [per-image generation](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/infra.rs#L812-L877), [worker placement test](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/infra.rs#L1609-L1633) and [startup check](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_supervisor/src/supervise.rs#L147-L155). Neither mode can remove values embedded in application code.

`bash tests/images.sh` also runs the [promotion test](../../tests/promotion.sh) with Python 3 and Docker. It checks image layers and history, startup failures, two disposable PostgreSQL environments using one grouped image, and split peer and worker execution. It uses synthetic provider IDs only.

## Run it

From the repo root with Blood 0.0.25, Bash, jq 1.6+, Linux Docker and Compose:

```sh
bin/senketsu setup
b=deploy/workloads
bin/senketsu package plan "$b/library.json" "$b/split.json" development
bin/senketsu package plan "$b/library.json" "$b/grouped.json" preview
bash tests/workloads.sh
```

The test builds three local images, starts two disposable Compose projects and
cleans up. It verifies the actual container files, database permissions, remote
call and outage, hidden private route, grouped call and preview page size. It
also checks malformed manifests and filters synthetic AWS and GCP identifiers
offline. It never pushes images or applies infrastructure changes.

To inspect a **split** run yourself in Bash:

```sh
b=deploy/workloads
tmp=$(mktemp -d)
out=$tmp/library
bin/senketsu package build "$b/library.json" "$b/split.json" development "$out"
export LIBRARY_ADMIN_PASSWORD=$(openssl rand -hex 24)
export LIBRARY_DB_PASSWORD=$(openssl rand -hex 24)
stack() { docker compose --env-file /dev/null -p "library-$$" -f "$out/compose.json" "$@"; }
stack up -d --wait postgres
stack run --rm migrate
stack up -d
base=http://$(stack port web 9400)
curl --retry 8 --retry-connrefused -fsS "$base/readyz"
curl -fsS "$base/books"
stack run --rm schedule
stack run --rm index
curl -fsS "$base/books"
stack --profile tasks down --volumes
xargs -r docker image rm < "$out/images"
unset LIBRARY_DB_PASSWORD LIBRARY_ADMIN_PASSWORD
rm -rf -- "$tmp"
```

The first count is zero. `schedule` enqueues three IDs; the one-shot
`catalog.index` worker moves them into `books`. The split reader returns three,
`discovery: remote` and the development origin. To try the **grouped** run,
use `grouped.json` and `preview` and change `stack port web` to `stack port
library`. Expect one result (`PageSize: 1`), `discovery: colocated`, environment
`pr-42` and `http://preview.localhost`. These origins are metadata, not DNS
records, generated certificates or a Host-header authentication mechanism.

Without `--entries`, `build` only accepts the library catalog, its worker and edge. It compiles a
single executable against the checkout's SDK and lockfile in a temporary
workspace. Each nonroot image contains its own `runtime.json`; only the catalog
image carries migration SQL. Build contexts contain no checkout or environment
files. `OUTPUT` must be new. `plan.json` and `*.runtime.json` are deterministic;
the local Docker tags recorded in `images` are unique per build. Compose
substitutes temporary hexadecimal passwords at launch, not at build time.
Treat Docker access and rendered Compose config as privileged. Only the
reader's HTTP listener is published, on an OS-selected loopback port. The
private peer and SQL networks have no external routes. PostgreSQL binds no
host port. The reader receives neither the SQL network nor the database URL
when split. Grouped services and their named worker **share** runtime access.

The privileged migration must run before first boot. Runtime processes cannot
create application tables. The operator supplies the schedule and worker
invocations separately: the demo has no autonomous scheduler, supervisor or
distributed lease. It uses local-profile HTTP and PostgreSQL on Docker networks,
not authenticated service transport. Don't put these containers on a public or
shared network.

## Plan other catalogs

```sh
tmp=$(mktemp -d)
bin/senketsu plan > "$tmp/storefront.json"
printf '%s\n' '{"groups":{"web":["orders","reports"],"back":["pricing","receipts"]}}' > "$tmp/groups.json"
bin/senketsu package plan "$tmp/storefront.json" "$tmp/groups.json" development
rm -rf -- "$tmp"
```

Inputs are single JSON documents of at most 1 MiB each, without duplicate keys.
Start with the app's compiled catalog. The packager checks placement, references,
discovery and grants; it isn't a replacement for the app's SDK route, schedule
or source validation. `groups` assigns every service to exactly one nonempty
workload. `workers` maps services to lists of worker names, always placed with
that service. `service_discovery` includes only declared calls to other groups,
using `http://<workload>:9400` and the corresponding `SENKETSU_SERVICE_*` key.
`colocated` lists direct targets hosted in the same workload instead.

`gateways` maps each gateway to a hosting `service` and an ordered `origins`
array. Use lowercase HTTP(S) origins with no path, userinfo or query. The first
is canonical; `*` may occur only once globally and never first. There is no
implicit gateway. `config` maps audience → config name → value. Legacy
service settings use nonnegative 32-bit signed integers. [Typed settings](../../docs/config-deploy.md)
use schema-checked JSON, including `shared` and `all` audiences.
The optional `preview` overlay has a distinct `name`, optional
replacement origin lists by gateway and optional config overrides by service.
Selecting preview requires that overlay and emits environment type `ephemeral`.
It doesn't create or destroy a hosted preview.

Optional top-level `uses` in the catalog is an array of
`{"service":"reader","kind":"bucket","name":"covers","action":"read"}` entries.
**No use, no grant** for private and shared settings, including for owners.
Private secret and config names resolve within the using service; global
settings are projected to every service without an edge. Subscriptions and cron jobs require their owner.
The emitted `service_grants` preserve service intent, `workload_grants` are
their union and `runtime_env` lists variable names, not values.

A service with only `database:read` gets a `SENKETSU_DB__READ_*` reader
binding in the plan, never the writer variable. If another service in the
same workload has `write`, both bindings are listed and both are accessible
to the process. A service with both actions defaults to the writer. The
catalog does not distinguish `read_primary()` from `read()` or record if
a writer also uses an explicit reader. Supply any additional or primary-only
[reader bindings](../../sdk/database/READERS.md) the application uses.

| Kind | Explicit actions |
| --- | --- |
| database, cache | `read`, `write` |
| bucket | `read`, `write`, `list`, `delete` |
| topic | `publish` |
| subscription | `consume` |
| secret | `read` |
| config | `read` |
| cron | `run` |

Append `aws BINDINGS` or `gcp BINDINGS` to **plan** to filter an existing
Terraform `bindings` JSON document. Supply only identifiers, never credentials,
DSNs, access tokens or secret values. The resulting
`.workloads.<group>.provider_bindings` is a [bridge](../../providers/bridge/README.md)
map restricted to explicitly used buckets, topics, subscriptions and secret
IDs. Don't run a bridge for an empty map. Ambiguous service-local secret names
are refused for cloud maps. No API calls are made, and no IAM policy is
installed. Binding maps limit resource names, **not actions per caller**.
Use [operation grants](../roles/README.md) in separate role namespaces for additional checks.
Actual action-level enforcement requires separately reviewed provider identities,
SQL roles, ACLs and network controls. The generated maps do not verify O8 or
grant cloud access.
