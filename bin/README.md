# Senketsu CLI

Use `bin/senketsu` from the checkout, or put its `bin/` directory on `PATH`.
Commands run from the repository root, including when invoked through a symlink.
The CLI orchestrates the Blood workspace and local services; the Blood app
owns migrations and serves both the API and dashboard.

```sh
bin/senketsu setup
bin/senketsu check
bin/senketsu build                 # .senketsu/app, or use -o FILE
bin/senketsu plan                  # build and print JSON without Docker
bin/senketsu run --watch           # omit --watch to run once
```

Use Linux with Bash, Clang 16+, OpenSSL 3 headers and `libcrypto`, curl 7.76+, jq, GNU coreutils, findutils, tar,
`flock` and a local Docker daemon. `setup` uses Blood 0.0.25 on `PATH` if
available. Otherwise, on Linux x86-64 it downloads the official release,
checks its pinned SHA-256 before extraction and installs it under
`${XDG_DATA_HOME:-$HOME/.local/share}/senketsu/`. It then runs `blood pkg fetch`
against `package.lock`. Repeat `setup` after dependency changes. Checks,
builds and tests run with `--frozen`.

## Starting a Blood app

`bin/senketsu app new book-shop` creates `examples/book-shop` with an editable `greeter/handler.blood`, `main.blood`, package and discovery manifests, and a generated `registry.blood`. It prints the exact entry and source root to run. `bin/senketsu service new catalog --app examples/book-shop` adds `catalog/handler.blood` and updates registration. Start the app with `SENKETSU_ENTRY=app_book_shop.main SENKETSU_SOURCES=examples/book-shop bin/senketsu run`. A name such as `book-shop` becomes `app_book_shop` in Blood; registered service names and paths retain their hyphens.

`service new` is for generated starters. It doesn't overwrite existing services or replace hand-edited registry or manifest contents. Once you customize registration, declare additional services manually. For an existing member, `bin/senketsu app init ROOT APP SERVICE DIR` writes only a `senketsu.app.json` for `SERVICE` at the existing subdirectory `ROOT/DIR`. It never rewrites the package, application or workspace; follow up with `bin/senketsu discover ROOT --locations` to verify the compiler can resolve it.

## Local development

`bin/senketsu run --settings examples/storefront --watch` opts into [layered app and service variables and local secrets](../docs/settings.md). A valid environment or secret change restarts the app, not the databases. The same flag works before `--detach`.

For [typed config](../sdk/storage/CONFIG.md), set `SENKETSU_ENTRY=configured.main` and use `bin/senketsu config list --settings examples/configured` or `bin/senketsu run --settings examples/configured --watch`. Config edits update the running readers in place. See [commands and file editing](../docs/config-cli.md).

Use `bin/senketsu secret list --settings examples/storefront --missing` to find unconfigured names. `bin/senketsu secret set reports.ReportsKey --settings examples/storefront` reads from a pipe or file and updates the private, Git-ignored `secrets.user.toml`. It does not contact a cloud service.

`bin/senketsu secret check development stage` checks actual environment bindings for that target without reading local files. `bin/senketsu test --settings ROOT` explicitly loads [test secret layers](../docs/settings.md#service-secrets). Use synthetic inputs only.

`bin/senketsu discover ROOT --locations` prints a [static infrastructure catalog](../codegen/discovery/README.md) for a package with service roots. Use `SENKETSU_SOURCES=ROOT` to cross-check a compiled plan. The ordinary explicit-catalog workflow does not require a manifest.

`bin/senketsu run --redact` removes application text from local spans and paths before storage. Use it before `--watch` or `--detach`. Run `bin/senketsu mcp` in another process to connect a [read-only stdio client](../cli/mcp/README.md) to the same loopback `PORT`.

`run` and `test` build the static dashboard with Bun 1.5.0.
`run` reuses the last successful build until the sources,
lockfile or generated files change. To build and check the UI independently:

```sh
cd dashboard
bun install --frozen-lockfile
bun run typecheck
bun test
bun run generate
```

Blood serves `dashboard/.output/public` at `/` on the app port; no Bun or
Node server is needed. To use a trusted prebuilt directory instead, set
`SENKETSU_DASHBOARD` to the directory containing `index.html` when running
`bin/senketsu run`. This bypasses the dashboard build. `setup`, `check`,
`plan`, `build` and the production image don't need frontend tools or assets.

`run` builds the entry and reads its JSON plan. For each `database` it
creates a database on a shared PostgreSQL 17 server. Each `cache` gets its
own Redis 7 instance and volume, so reordering or adding caches can't
reassign their data. Docker selects random loopback ports.

Set a resource's URL to skip provisioning it. For example, database `orders`
uses `SENKETSU_DB_ORDERS`, and cache `user-sessions` uses
`SENKETSU_CACHE_USER_SESSIONS`. Names are uppercased and cache hyphens become
underscores. Supply all URLs to run without Docker. Use development resources
only: the app applies migrations on startup.

Ctrl+C stops the app and removes containers, retaining named Docker volumes.
The `senketsu-<hash>` prefix and matching data directory under the install
location are scoped to the checkout path, Blood entry and plan's app name.
Keep the generated PostgreSQL password file with its volume. Only one `run`
per app and checkout may hold the lock.

`--watch` polls Blood sources, lockfiles, JSON, non-migration SQL and dashboard sources once
per second. It ignores generated Nuxt directories and dependencies. With
`SENKETSU_DASHBOARD`, it watches that prebuilt tree instead. A successful
rebuild restarts the app; a build error leaves the previous app running.
A change to the app name or database/cache list stops
the session with a restart prompt, so it can't run with stale resource URLs.
In another terminal, talk to the running development server:

```sh
bin/senketsu inspect               # GET /dev/catalog
bin/senketsu cron NAME             # POST /dev/cron/NAME
bin/senketsu cron trigger daily-summary --execution-id replay-42
```

- `PORT` defaults to `9400`; set it for `run`, `inspect` and `cron` together.
- `run` sets `SENKETSU_DEV=1`. Set `SENKETSU_SQL=1` to enable local SQL controls.
- `SENKETSU_STORAGE` overrides file storage with an absolute directory.
- `SENKETSU_ENTRY` selects a Blood entry other than `storefront.main`.
- `run`, `inspect` and `cron` are development commands. Use the [external profile](../deploy/secure/README.md) separately, never as a flag on a local dashboard.

An explicit execution ID sends an empty POST and `X-Senketsu-Cron-Execution` (1–128 printable ASCII characters, no spaces). Implement `CronReplay` and call `runtime.run_with_replay()` to support it. The storefront deduplicates a repeated ID in PostgreSQL and reserves the `daily-summary:` prefix for scheduled runs. Use `cron NAME` without the flag to generate a fresh ID.

`bin/senketsu run --detach` starts a [checkout-local watch session](../docs/sessions.md); `session status` prints the port, `session attach` follows its lifecycle and `session stop` shuts it down.
`run list`, `run status`, `run attach` and `run stop` are aliases for the corresponding session commands.

`bin/senketsu namespace fork SOURCE_CHECKOUT` [copies stopped development data](../docs/namespaces.md) into a fresh matching checkout without transferring queue or acknowledgement state. `namespace smoke /orders` checks the checkout's own app and data on a temporary loopback port.

Use [local inspection](../docs/inspect.md) to query the running process: `trace list`, `trace get ID`, `metrics list`, `postgres tables orders` and `bucket list invoices`. When using a detached session, set `PORT` to the value in its status.

`postgres status -d orders` lists [local PostgreSQL migrations](../sdk/database/README.md#local-migration-cli). Up/down files added during a session stay pending until you apply them or restart an app that migrates on startup. Use `postgres migrate -d orders --up`; see `postgres migrate --help` before reverting or forcing history.

`bin/senketsu pubsub history issue-receipt` shows delivery transitions. Use `queue` or `failed` in place of `history` for outstanding work or dead letters. [Pause, resume and release](../docs/inspect.md#pubsub) change local broker state; they are unavailable with a preview host.

For whole-topic or namespace selection, publication history, publishing, bulk controls and queue-specific MCP, enable the [private Pub/Sub operator](../docs/pubsub-operator.md) on a disposable checkout.

Run `bin/senketsu policy check policy/storefront.json` to check [declared permissions](../policy/README.md). This is an offline review step, not an authorization grant. [OpenAPI generation](../codegen/README.md) writes typed Blood clients to stdout, separately for gateway and internal routes; `generate recording` emits a server-side telemetry policy instead. [GraphQL generation](../codegen/graphql/README.md) validates a schema and named operations, then writes a typed Blood client to a separate source file.

For [gRPC](../sdk/grpc/README.md), run `bin/senketsu generate grpc setup`, then `bin/senketsu generate grpc --protos DIR --out DIR` or `bin/senketsu generate grpc --spec SERVICE.json --app APP.json --out DIR`. Only the independent wire tests use `protoc`. Add `--streaming` to opt into server, client and bidirectional streams. The generator and consumer have a separate locked Blood workspace. Exposing methods in a generated client does not configure a public listener.

## Deployment

`bin/senketsu package plan CATALOG TOPOLOGY development` previews service placement, discovery and permission unions. Use `preview` to apply an explicit overlay. `package build CATALOG TOPOLOGY development OUTPUT --entries FILE` builds a [native image for each workload](../deploy/workloads/README.md). Add `--mount-runtime` immediately after the entry map to [promote the same image with different bindings](../deploy/workloads/README.md#promote-one-image). Without `--entries` it runs the library demonstration. See [isolated storefront roles](../deploy/isolated/README.md) for two independent entries, database grants and provider scopes.

`bin/senketsu provider` builds a static bridge with Go 1.26+ and packages it as `senketsu-provider` (override with `SENKETSU_PROVIDER_IMAGE`). This is not needed for local development or self-hosting.

`bin/senketsu deploy TARGET ACTION` runs the reference storefront stack with Docker Compose 2.24.4+. `TARGET` is `aws`, `gcp` or `self-hosted`. `plan` prints a filtered Compose summary; it does not run Terraform. `migrate` runs the isolated owner job. `up` starts the runtime, `status` shows containers and `stop` takes down the dedicated project without deleting named volumes. See [the operator sequence](../deploy/targets.md) for database grants, workload identity, project naming and HTTPS. Do not use a project name shared with unrelated services.

## Isolated tests

`bin/senketsu test` always uses fresh Docker containers, temporary storage
and a separate app port, ignoring development URLs, storage, `PORT`,
`SENKETSU_DASHBOARD` and inherited `SENKETSU_SECRET_*` values. The storefront gets a fresh reports key
for the duration of the end-to-end checks. The CLI runs frozen `check`, `lint`, `build`
and `test`, disabling cached test verdicts. The broker
(`SENKETSU_TEST_DATABASE_URL`) and database SDK (`SENKETSU_DB_SDK_TEST`)
get their own PostgreSQL databases, separate from the app. Cache tests
use a separate Redis instance (`SENKETSU_CACHE_TEST_REDIS`). These SDK
environment keys are reserved in test mode.
If `tests/e2e.sh` exists, it starts the app, waits for the catalog and
runs the script with Bash. The script inherits the isolated service URLs,
`SENKETSU_STORAGE`, `PORT`, `SENKETSU_DEV=1` and `SENKETSU_SQL=1`.
Test containers, their anonymous volumes and temporary files are removed on
exit, including failures and Ctrl+C.
