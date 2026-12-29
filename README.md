# <img src="dashboard/public/_nuxt/favicon.svg" width="32" height="32" alt=""> Senketsu

Declare services and infrastructure in Blood. Run them with local PostgreSQL, Redis, durable messages and object storage. Inspect the resulting application in a browser.

**Experimental, not a production release.** The SDK and example services are native [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25). For a database-free local Pub/Sub app, use the [native application CLI](sdk/cmd/launcher/README.md), installed as `.senketsu/bin/senketsu`. The existing `bin/senketsu` repository commands below use Bash and jq to supervise processes and Docker. Blood serves the local Nuxt and Nuxt UI dashboard as static files alongside the API. The project is independent of Encore, not a drop-in implementation of its managed platform.

For a [database-free Pub/Sub application](examples/signups/README.md), run the native Blood signup service. It uses an embedded NSQ-compatible listener, not the PostgreSQL queue in the older storefront. It needs no Docker, installed `nsqd`, Redis, frontend build or cloud account.

For [two services in the same Run](examples/onboarding/README.md), start users and leave mailer cold. A typed HTTP or CLI caller publishes to `signups`. The service that subscribes by name wakes when there is eligible work. The app also includes an opt-in cron job on users and a [checked policy](examples/onboarding/README.md#follow-personal-data) about where personal data can flow.

For [live application settings](examples/configs/README.md), edit a typed value without restarting the HTTP service or its order worker. The [configuration SDK](sdk/config/README.md) uses the native application CLI, not the storefront’s storage adapter.

For [native local cron](examples/cron/README.md), declare `senketsu.cron.Job` constants and serve ordinary HTTP endpoints. The same CLI's Run session schedules opt-in jobs and sends real requests. It needs no application database. The storefront's `bin/senketsu cron` callback below is a separate, older example.

## Run a service

On Linux x86-64 with an AVX2-capable CPU, Clang 16+, OpenSSL 3 development headers (`libssl-dev` on Ubuntu), Bash, curl, jq and `flock`, install [Bun 1.5.0](https://bun.com/docs/installation) for the dashboard build:

```sh
bin/senketsu setup
SENKETSU_ENTRY=hello.main bin/senketsu run
```

The first `run` installs the locked dashboard dependencies and generates `dashboard/.output/public`. No separate frontend server runs. Open `http://127.0.0.1:9400/hello/Ada` and then `http://127.0.0.1:9400/#traces`. The [hello service](examples/hello/main.blood) needs no database or Docker. Stop with Ctrl+C.

## Try all six resources

Start Docker locally. The default example is a small storefront built with the same public SDK:

```sh
bin/senketsu plan
bin/senketsu run --watch
```

The CLI reads the compiled application's catalog, brings up the declared databases and caches on dynamically assigned loopback ports, and starts the app. The app applies migrations and registers its subscription before listening. In another terminal:

```sh
curl -fsS http://127.0.0.1:9400/orders \
  --json '{"shopper":"shp_104","total":49000,"currency":"IDR"}'
bin/senketsu cron daily-summary
bin/senketsu pubsub history issue-receipt
bin/senketsu inspect
```

The order ID is in the response. Read `/orders/{id}` twice to see a database lookup followed by a Redis hit. `/receipts/{id}` becomes available after the consumer runs. For a busier demo, `bash examples/storefront/traffic.sh` creates 21 **real local orders** and a report. It is never run on startup.

| Open on `http://127.0.0.1:9400` | What to try |
| --- | --- |
| `/#requests` | Send a request to a public route and follow its trace. |
| `/#traces` | Inspect parent/child timing, resource names, SQL templates and logs. |
| `/#pubsub` | Follow deliveries to traces, pause or resume a subscription, and release delayed retries or dead letters under the current filter. |
| `/#databases` | Browse live PostgreSQL rows and structure. `SENKETSU_SQL=1 bin/senketsu run` also enables the query console and inserts. Use only with disposable local data. |
| `/#catalog` | Filter services, group by domain or folder, and expand the directed architecture map. |
| `/#buckets`, `/#cron` | Inspect generated receipts or trigger the daily summary manually. |

The developer plane is loopback-only by default. Don't proxy it to an untrusted network or point it at production data. Only metadata about secrets belongs in a catalog. The sample's optional `ReportsKey` protects `/reports` when supplied through `SENKETSU_SECRET_SERVICE_REPORTS__ReportsKey`; the sample is **not** a production authorization model.

## Build your own application

Create a local Blood workspace member and add a second service:

```sh
bin/senketsu app new book-shop
bin/senketsu service new catalog --app examples/book-shop
export SENKETSU_ENTRY=app_book_shop.main SENKETSU_SOURCES=examples/book-shop
bin/senketsu run --watch
```

Open `/greeter/Ada` and `/catalog/Ada` on the local app. The [starter](bin/README.md#starting-a-blood-app) creates editable handlers, a registry and a discovery manifest. No cloud account is involved. Unset `SENKETSU_ENTRY` and `SENKETSU_SOURCES` to return to the storefront.

Use `examples/hello` as a workspace member template. Choose a new package name, namespace and entry in `package.blood` and `main.blood`. Select it with `SENKETSU_ENTRY=<namespace>.main`. The only entry-specific instruction to the runner is `plan`: the app must be able to validate and print a JSON catalog **without** connecting to infrastructure.

1. Return a `senketsu.Catalog` from Blood. Declare service names, domains, downstream calls and routes. A route is private unless `public: true`. `senketsu.configure` validates the plan before acquiring resources.
2. Use `senketsu.Application` for the optional gateway adapter, or call the resource types directly from another Blood HTTP app. `provide` wires layers and `needs` declares dependencies. Blood services are interfaces, not OS processes.
3. Open pools once per application, bound their sizes, use `defer` for every lease and close, and bind query parameters. Connect `senketsu.Lifecycle` for readiness and background work. Provide a `senketsu.Inspector` only for the development operations the app should offer.
4. Set `SENKETSU_ENTRY` before `bin/senketsu run` or `build`. Re-run `setup` after lockfile changes. The CLI respects explicit database/cache URLs in development and uses fresh resources for tests.

| Guide | Focus |
| --- | --- |
| [CLI](bin/README.md) · [Sessions](docs/sessions.md) · [Inspection](docs/inspect.md) · [Runtime](docs/runtime.md) | Watch, detach, reattach, planning, trace lookup, request context and shutdown |
| [Gateway](sdk/routing/README.md) · [Private calls](sdk/peers/README.md) | Explicit path rules, rewrites, hooks, browser write protection and authenticated private calls |
| [OpenAPI](codegen/README.md) · [GraphQL](codegen/graphql/README.md) · [gRPC](sdk/grpc/README.md) | Generate typed Blood clients, including opt-in streaming RPC |
| [Source discovery](codegen/discovery/README.md) · [MCP](cli/mcp/README.md) | Infer resource permissions from restricted Blood declarations and inspect a running app over stdio |
| [PostgreSQL](sdk/database/README.md) · [Readers](sdk/database/READERS.md) · [ClickHouse](sdk/clickhouse/README.md) | Pools, migrations, typed cardinality checks, read-only roles and dirty migration recovery |
| [Messages](sdk/broker/README.md) | JSON, bytes and Protobuf, checked attribute filters, trace propagation, ordered keys, batches, retry and replay |
| [Local settings](docs/settings.md) | Load app and service defaults plus scoped secrets, check deployment selectors and isolate test overrides |
| [Objects](sdk/storage/README.md) · [Conditions](sdk/storage/CONDITIONS.md) · [Settings](sdk/storage/CONFIG.md) | Streaming writes, ETags, revisions, retention, scoped secrets and validated configuration reloads |
| [Local cron](examples/cron/README.md) · [Legacy durable jobs](sdk/jobs/DURABILITY.md) | Run-owned UTC scheduling versus explicit PostgreSQL-backed missed runs |
| [Redis](sdk/jobs/REDIS.md) | Key namespaces and optimistic transactions |
| [Isolated tests](sdk/testing/README.md) · [Service policy](policy/README.md) | Independent fixtures, explicit event delivery, declared permission checks and removal previews |
| [Tracing](sdk/export/README.md) · [Metrics](sdk/metrics/README.md) | Redacted local spans, optional bounded OTLP/HTTP trace export and Prometheus measurements |
| [Namespaces](docs/namespaces.md) | Fork stopped development data, then smoke-test a checkout |
| [External security profile](deploy/secure/README.md) | Mutual TLS, separate database identities and OpenSSL-backed operations |
| [Admin roles](sdk/access/README.md) · [Provider grants](deploy/roles/README.md) | Private routes with key rotation and audit records, role-specific cloud operations |
| [Managed connections](deploy/managed/README.md) · [Recovery drills](deploy/operations/README.md) | Opt-in SCRAM and Redis authentication over TLS, backup, restore and rollback |
| [Cloud SDK](sdk/cloud/README.md) · [Deployment](deploy/targets.md) | AWS, Google Cloud and self-hosted runtimes, workload identity, automatic HTTPS |
| [Workload packaging](deploy/workloads/README.md) · [Split storefront](deploy/isolated/README.md) | Build images from workspace entries; separate API and worker process, data and network access |
| [Infrastructure](deploy/README.md) · [Release checks](docs/release.md) | Terraform plans, container checks, measurements and known gaps |

## Preview a deployment

With Docker Compose 2.24.4+ these commands render service summaries without starting containers, contacting cloud APIs or requesting certificates:

```sh
bin/senketsu deploy self-hosted plan
bin/senketsu deploy aws plan
bin/senketsu deploy gcp plan
```

The storefront uses the same Blood application and PostgreSQL/Redis security profile on all three targets. AWS and Google Cloud add a Blood worker and an isolated Go bridge to the official cloud SDKs for objects, messaging and secrets. Self-hosting needs no cloud identity or bridge. See [deployment prerequisites](deploy/targets.md) before running a migration or starting a stack. Automatic Let's Encrypt issuance and renewal are opt-in via [Caddy](deploy/acme/README.md) or [cert-manager on Kubernetes](deploy/chart/README.md#tls-and-renewal). Clients still need a trusted certificate.

## Verify

```sh
bin/senketsu check
bin/senketsu verify
bin/senketsu test
SENKETSU_ENTRY=hello.main bin/senketsu test
bash tests/policy.sh
bash tests/codegen.sh
bash tests/graphql.sh
bash tests/discovery.sh
bash tests/scaffold.sh
bin/senketsu generate grpc setup
bash tests/grpc.sh
bash tests/grpc-streaming.sh
bash tests/access.sh
bash tests/images.sh
bash tests/sessions.sh
bash tests/settings.sh
bash tests/settings-watch.sh
bash tests/namespaces.sh
bash tests/debug.sh
bash tests/workloads.sh
bash tests/peers.sh
bash tests/clickhouse.sh
bash tests/replicas.sh
BLOOD_CPU=generic bin/senketsu build
docker build -t senketsu-storefront .
docker run --rm --read-only senketsu-storefront plan
bash tests/container.sh
bash tests/deploy.sh
bin/senketsu provider
(cd providers/bridge && go mod verify && go vet ./... ./testdata/emulator && go test -race ./... ./testdata/emulator)
bash tests/multiworker.sh
bash tests/roles.sh
bash tests/permissions.sh
bash tests/isolated-cloud.sh
bash tests/managed.sh
bash tests/recovery.sh
bash tests/staging.sh
bash tests/chart.sh
~/.local/share/senketsu/blood-0.0.25/blood --frozen run --dev acmecheck.main
```

`verify` runs the [framework safety proofs](docs/verification.md) without Docker. It checks a completed, exact Blood proof against every inventoried rule. This measures coverage of finite models, not line coverage or proof of the deployed implementation.

`test` includes the same gate and needs Docker. It typechecks and generates the dashboard, checks and lints the Blood workspace, builds the selected entry, disables cached test verdicts, and runs the native suite plus a live HTTP exercise with temporary resources. Running plain `blood test` alone does **not** establish integration coverage.

The provider build and tests need Go 1.26+; the deployment tests need current Docker Compose, Python 3.10+, OpenSSL 3 and curl 7.88+ with OpenSSL. The peer test uses Linux user/network namespaces, HAProxy with OpenSSL and iproute2. For gRPC, install `protobuf-compiler` and curl with HTTP/2 support. `tests/multiworker.sh` includes `tests/cloud.sh` and `tests/external.sh`. The ClickHouse test that skips in an ordinary workspace run executes in `tests/clickhouse.sh`. These checks use ephemeral databases, certificates, mock cloud transports and a local ACME CA, not cloud accounts or public DNS.

## Research and scope

Read the [Blood engineering notes](docs/blood.md), [versioned Encore.rs reference](docs/encore-rs.md), [design targets](docs/design.md) and [release gaps](docs/release.md). Blood's maintainers explicitly [warn against production use of its cryptography and TLS](https://github.com/anomalyco/blood/blob/v0.0.25/README.md). The external profile moves the storefront's security boundary to other providers, not the entire compiler or runtime. Do not deploy this stack with customer data.
