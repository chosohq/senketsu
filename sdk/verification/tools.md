# Developer tooling and generated client safety

## Modeling assumptions, limitations and effect abstractions

This inventory covers the local CLI including isolated test launches, read-only observers and the implemented client subsets in docs/release.md (M5 and O3–O5). It does not assume all the Encore comparison targets are implemented. The explicit SDK test scopes, gateway, SQL engine, journal, broker, policy, discovery and deployment have separate responsibilities. Client selection does not grant server access; loopback addresses do not authenticate a peer.

Assume trusted local checkouts, synthetic data, cooperative users of the same lock domain, fresh random IDs, no digest collisions and no out-of-band edits. Readiness is an observation of a listener, not continuous health or protection against a listener replacement between system calls. These are safety checks, not liveness proofs.

Finite models abstract processes, locks, Docker, storage and HTTP into ownership, state changes, failure outcomes and observable requests or results. They distinguish conflicts, partial progress and retries; an ordinary rollback assumes cleanup itself succeeds. They do not prove OS, toolchain, parser, transport, cryptographic or database internals, survive arbitrary crashes, or verify arbitrary source text. Language and size restrictions refer to the supported subsets in codegen/README.md, codegen/graphql/README.md and sdk/grpc/README.md. Representative inputs are not a proof of parser completeness.

- Runner models use one compatible and one incompatible rebuild, one competing session, two start generations, a preferred port with a free successor and a conflicting listener. Timeouts are outcomes, not elapsed-time guarantees. Installation models a digest comparison, not archive parsing. The session log is an event mask with a generation owner; actual file permissions and log text require the session integration test.
- Fork states use distinct source, sibling and target identities. The two low row bits represent application data and migration state; the high bits represent excluded job and queue state. File staging, label ownership, logical dump, checked Redis restore and ordinary rollback are separate effects. The pending marker blocks a stranded target; there is no cross-system atomicity claim. A smoke GET distinguishes successful, failed and interrupted requests; curl redirect and proxy behavior is an external assumption.
- The models call SDK profile, naming, catalog, URL, request-field and typed client code directly. Fixed environments, a fixed clock and the in-memory HTTP recorder supply controlled inputs and inspect outgoing calls without a listener. The shell, jq, JavaScript, MCP observer and RPC generator live outside this package. Their decision and publication models represent input classes, selected fields, symbol and reference graphs, and output ownership, not executions of those other programs. Repeatability compares emitted binding sets, not generated file bytes; fixture comparisons still check those. The gRPC helper model covers endpoint and timeout configuration, not HTTP/2 behavior.
- Protocol evidence remains in tests/sessions.sh, tests/namespaces.sh, tests/debug.sh, tests/codegen.sh, tests/graphql.sh and tests/grpc.sh. In particular the models do not establish arbitrary SQL safety, prove a complete GraphQL validator, inspect every error string, check a real listener's process tree or guarantee rollback after a cleanup failure.

| Rule | Source | Safety contract |
| --- | --- | --- |
| tools-install-integrity | bin/senketsu:140 | Setup may install a downloaded toolchain only after its pinned archive checksum passes. |
| tools-locked-build | bin/README.md:21 | Workspace checks, builds and tests must use frozen dependencies, not resolve new versions. |
| tools-dev-target | bin/senketsu:79 | Run, inspect, cron and MCP require the local self-hosted profile and a valid TCP port. |
| tools-cron-request | bin/senketsu:95 | Manual cron sends an empty loopback dashboard POST to one literal job and only attaches a validated explicit replay ID. |
| tools-plan-effects | bin/senketsu:304 | Printing a plan must not provision services or start the app listener. |
| tools-run-ownership | bin/senketsu:331 | Only one run may hold a checkout, entry and app namespace and no run may enter a fork in progress or a pending fork. |
| tools-managed-resources | bin/README.md:48 | Development preserves explicit bindings and otherwise assigns persistent resources by checkout, entry, app and logical name, never declaration order. |
| tools-run-cleanup | bin/senketsu:118 | Runner cleanup stops its own app before its managed containers and retains development volumes. |
| tools-watch-replacement | bin/senketsu:396 | A failed build leaves the previous app running and a rebuilt app may replace it only under an unchanged managed manifest. |
| tools-dashboard-build | bin/senketsu:258 | Reuse a dashboard only with a nonempty index and either an explicit prebuilt root or matching input and output stamps in run mode. |
| tools-build-environment | bin/senketsu:274 | Dashboard builds, GraphQL generation and MCP startup discard inherited database, cache and secret bindings. |
| tools-test-environment | bin/README.md:107 | Test mode replaces development bindings, storage, port and dashboard settings, drops inherited secrets and supplies a fresh storefront E2E key. |
| tools-test-services | bin/senketsu:349 | Tests reserve SDK binding names and use disposable app, SDK and broker databases and a distinct SDK cache. |
| tools-test-gates | bin/senketsu:369 | Run E2E only after uncached native tests pass and the launched app is alive with a responding catalog. |
| tools-test-cleanup | bin/README.md:119 | Test exit, failure or interrupt removes the runner's disposable containers, anonymous volumes and scratch data without removing checkout data. |
| tools-checkout-local | bin/session:86 | Detached sessions and namespace operations require local loopback development, checkout-managed bindings and a local Unix Docker endpoint. |
| tools-session-exclusive | bin/session:111 | A checkout and entry may have at most one session even across data homes, and the supervisor must inherit the matching locks and start ID. |
| tools-session-port | bin/session:68 | Reserve an unused locked port in 1024–65535, failing rather than substituting for an unavailable explicit port. |
| tools-session-ready | bin/session:137 | Startup and restart report running only after the runner's own loopback child listener passes readiness, not another process winning the bind. |
| tools-session-status | bin/session:44 | An unlocked stale active record reports failed and cannot appear as active in the session list. |
| tools-session-stop | bin/session:204 | Stop targets only the current locked session ID; stale requests, client disconnects and timeouts cannot terminate another runner. |
| tools-session-log | docs/sessions.md:45 | Each start resets private lifecycle logs and records only fixed events and ports, never inherited values, application output or diagnostics. |
| tools-namespace-environment | bin/namespace:20 | Namespace operations discard inherited secrets, test database URL and developer SQL enablement. |
| tools-fork-locks | bin/namespace:220 | Fork requires distinct stopped checkouts with exclusive checkout, session and run locks, a complete source and an empty destination. |
| tools-fork-inputs | bin/namespace:225 | Fork requires matching Blood sources, locks and up migrations and executes only the destination plan. |
| tools-fork-volumes | bin/namespace:96 | Fork requires exactly the expected unattached plain local source volumes, no managed containers and no destination volumes. |
| tools-fork-workers | bin/namespace:134 | Copy helpers cannot pull images, use a network or write through source volume mounts. |
| tools-fork-objects | bin/namespace:82 | Only private single-link regular files of declared buckets with recognized object or revision names cross the fork; locks do not. |
| tools-fork-postgres | bin/namespace:159 | Copy only a clean PostgreSQL 17 source with expected databases, matching recorded migrations per managed database and no foreign servers. |
| tools-fork-database-copy | docs/namespaces.md:51 | Preserve application schema, rows, sequences and migrations in a fresh cluster without source credentials, ownership or grants. |
| tools-fork-queues | bin/namespace:189 | New database copies exclude deliveries, confirmed acknowledgements, subscriptions, outbox and durable cron rows. |
| tools-fork-cache | bin/namespace:199 | Copy each cache's checked append-only data with its expirations, refusing missing or invalid persistence. |
| tools-fork-independent | tests/namespaces.sh:162 | Writes to a published fork cannot change its source or another fork's database, cache or objects. |
| tools-fork-rollback | bin/namespace:120 | Publish only after all stages succeed; on ordinary failure roll back only the fork's owned containers, volumes and staged or partially moved files. |
| tools-smoke | bin/namespace:25 | Smoke sends a single literal-path GET to its ready child on loopback, fails on boot or HTTP errors and stops its own runner on exit. |
| tools-debug-local | bin/debug:29 | Debug inspection requires loopback development, local self-hosted settings and a valid port, without starting or provisioning an app. |
| tools-debug-inputs | bin/debug:35 | Accept only the declared read commands with valid identifiers, single applicable filters and bounded status, prefix, limit and offset. |
| tools-debug-sql | bin/debug:98 | The query command submits only a single SELECT of at most 8192 bytes without comment openers, NUL or internal semicolons and exposes no insert. |
| tools-debug-response | bin/debug.jq:6 | Inspect fixed loopback endpoints without redirects or proxies, fail closed on timeout, non-200, oversized or invalid data and omit raw errors. |
| tools-debug-trace | bin/debug.jq:26 | Group only identical trace IDs, apply filters to the same segment before limiting whole groups and omit span details. |
| tools-debug-metric | bin/debug.jq:49 | Reject malformed, nonfinite or duplicate metric series and duplicate labels; lookup returns only the named series. |
| tools-debug-rows | bin/debug.jq:62 | Return only a successful rectangular table of text or null cells with a consistent total, never a raw database error. |
| tools-debug-bucket | bin/debug.jq:73 | Filter object keys by literal prefix before paging and return only key, size, content type, ETag and revision. |
| tools-mcp-local | bin/senketsu:173 | The stdio observer requires local loopback development without preview hosts and a nonprivileged port. |
| tools-mcp-tools | cli/mcp/observer/main.blood:82 | Only catalog, counters and trace reads may issue fixed loopback GETs; accept no arguments except a nonzero lower-hex trace ID for trace_get. |
| tools-mcp-projection | cli/mcp/README.md:9 | Project only catalog structure, built-in integer counters, at most 20 recent summaries or matching structural trace links, never payloads or resource values. |
| tools-mcp-bounds | cli/mcp/observer/main.blood:154 | Bound messages to 64 KiB, fetches to 3 seconds and 4 MiB and replies to 512 KiB, using generic errors for unavailable data. |
| tools-openapi-document | bin/generate:10 | Accept one local unique-key JSON document per input within 1 MiB and depth 32 and only the supported OpenAPI 3.0 or 3.1 subset without server directives. |
| tools-openapi-schema | bin/generate.jq:214 | Only supported bounded object models with valid required fields, known acyclic literal local references and supported wire types may generate. |
| tools-openapi-identifiers | bin/generate.jq:106 | Reject invalid or reserved generated identifiers and ambiguous operation IDs or parameter bindings. |
| tools-openapi-signature | bin/generate.jq:112 | Generate only supported methods with bodyless GET or required JSON input, one JSON success response in 200–203 and exact whole-segment path parameters. |
| tools-openapi-catalog | bin/generate.jq:136 | Every operation must exactly match a unique method and path of the selected catalog service before filtering, with no extra typed passthrough routes. |
| tools-openapi-exposure | bin/generate.jq:220 | Internal clients contain all documented operations, gateway clients only explicit public operations, and both include only the transitive signature models. |
| tools-openapi-resolution | bin/generate.jq:154 | Resolve only declared edges using service settings internally or a validated local-profile gateway origin, never an operation-supplied origin. |
| tools-openapi-context | codegen/testdata/main.blood:6 | Both client forms propagate trace context but only internal calls forward request fields. |
| tools-openapi-target | bin/generate.jq:164 | Reject empty, dot, separator, control or oversized string segments; percent-encode path and query values and reject targets over 8192 bytes before sending. |
| tools-openapi-response | codegen/testdata/main.blood:125 | Only successfully decoded 2xx data returns a typed result; redirects and other non-2xx statuses remain errors. |
| tools-graphql-documents | codegen/graphql/generate.mjs:167 | Validate bounded local SDL independently without executable definitions and validate the separate operation and fragment document against it. |
| tools-graphql-subset | codegen/graphql/generate.mjs:47 | Emit only named queries and mutations without executable directives, introspection, unsupported result types or recursive or one-of input variables. |
| tools-graphql-shape | codegen/graphql/generate.mjs:70 | Reject invalid or colliding mapped symbols and records, enums, lists, selections or operation counts beyond the documented generation limits. |
| tools-graphql-output | bin/graphql:14 | Replace only a separate regular non-manifest Blood output atomically after successful nonempty locked generation; failures leave the prior file unchanged. |
| tools-graphql-request | codegen/graphql/generate.mjs:135 | POST only the named operation and its reachable fragments to a fixed service path on the supplied peer with variables separate from query text. |
| tools-graphql-wire | codegen/graphql/generate.mjs:77 | Preserve original wire names and nullable values and omit absent optional or defaulted inputs instead of sending explicit null. |
| tools-graphql-response | codegen/graphql/client.blood.tmpl:35 | Keep partial data and GraphQL errors together and reject failed transport, non-2xx, malformed or empty envelopes. |
| tools-grpc-roots | bin/grpc:82 | Stage only distinct safe schema paths from declared roots without links or special files, bounded to 256 files and 4 MiB for sources and descriptors. |
| tools-grpc-selection | codegen/grpc/generator/main.blood:35 | Default to root services only; explicit fully qualified selectors must resolve and cannot select undeclared imports. |
| tools-grpc-unary | codegen/grpc/generator/main.blood:48 | Require supported packaged proto3 services, at most 256 selectors and 1–256 selected unary methods with canonical paths. |
| tools-grpc-exposure | codegen/grpc/generator/main.blood:47 | Internal bindings include all selected methods; gateway requires explicit service or exact method exposure and removes other RPCs before descriptors and dispatchers are emitted. |
| tools-grpc-output | bin/grpc:118 | Under an output lock replace only a separate absent, empty or checksum-matching generated tree, restoring the old tree on ordinary publish failure. |
| tools-grpc-loopback | codegen/grpc/consumer/loopback.blood:5 | The cleartext helper uses literal loopback only and a two-second connect and default RPC timeout. |
| tools-generation-repeatability | docs/encore-rs.md:443 | Repeating generation with the same validated inputs and options must not change the emitted bindings. |
| tools-generation-authority | sdk/grpc/README.md:6 | Generating a client or method inventory cannot add a catalog route, grant runtime access or start a listener. |
