# Developer tooling and generated client safety

## Modeling assumptions, limitations and effect abstractions

This inventory covers the local CLI including isolated test launches, read-only observers and the implemented client subsets in docs/release.md (M5 and O3–O5). It does not assume all the Encore comparison targets are implemented. The explicit SDK test scopes, gateway, SQL engine, journal, broker, policy, discovery and deployment have separate responsibilities. Client selection does not grant server access; loopback addresses do not authenticate a peer.

Assume trusted local checkouts, synthetic data, cooperative users of the same lock domain, fresh random IDs, no digest collisions and no out-of-band edits. Readiness is an observation of a listener, not continuous health or protection against a listener replacement between system calls. These are safety checks, not liveness proofs.

Finite models abstract processes, locks, Docker, storage and HTTP into ownership, state changes, failure outcomes and observable requests or results. They distinguish conflicts, partial progress and retries; an ordinary rollback assumes cleanup itself succeeds. They do not prove OS, toolchain, parser, transport, cryptographic or database internals, survive arbitrary crashes, or verify arbitrary source text. Language and size restrictions refer to the supported subsets in codegen/README.md, codegen/graphql/README.md and sdk/grpc/README.md. Representative inputs are not a proof of parser completeness.

- Runner models use one compatible and one incompatible rebuild, one competing session, two start generations, a preferred port with a free successor and a conflicting listener. Timeouts are outcomes, not elapsed-time guarantees. Installation models a digest comparison, not archive parsing. The session log is an event mask with a generation owner; actual file permissions and log text require the session integration test.
- Fork states use distinct source, sibling and target identities. The two low row bits represent application data and migration state; the high bits represent excluded job and queue state. File staging, label ownership, logical dump, checked Redis restore and ordinary rollback are separate effects. The pending marker blocks a stranded target; there is no cross-system atomicity claim. A smoke GET distinguishes successful, failed and interrupted requests; curl redirect and proxy behavior is an external assumption.
- Queue inspection crosses canonical and bad decimal IDs, optional flags and page limits. The projection uses native request and response types. View selection models two overlapping requests and response completion order; mutation inputs include a pending write, stale confirmations and read-only snapshots. These are decision models, not a browser implementation.
- The models call SDK profile, naming, catalog, URL, request-field and typed client code directly. Fixed environments, a fixed clock and the in-memory HTTP recorder supply controlled inputs and inspect outgoing calls without a listener. The shell, jq, JavaScript, MCP observer and RPC generator live outside this package. Their decision and publication models represent input classes, selected fields, symbol and reference graphs, and output ownership, not executions of those other programs. Repeatability compares emitted binding sets, not generated file bytes; fixture comparisons still check those. The gRPC helper model covers endpoint and timeout configuration, not HTTP/2 behavior.
- OpenAPI intake models distinguish the plan from the spec, YAML-only syntax from JSON, and parser outcomes, resolved scalar types, key collisions and size boundaries. The recording models cover extension shape, tri-state inheritance, two occurrences of one component, masks, response conflicts and policy budgets. They do not execute jq or the separate reader or prove YAML conformance. Native tests check normalization; tests/codegen.sh compares generated sources and exercises both clients and a policy-bound listener.
- Scaffolding assumes a trusted workspace and cooperating scaffold writers. Staging and each filesystem publication are separate effects. The low file bit denotes the original handler; two other bits denote candidate additions. Faults represent occupied paths, links, edited manifest or registry and conflicting registration. A failed service addition may leave an unregistered directory or mismatched registration files, not a transaction across three renames. Generated names and paths need not pass a later catalog validation: for example the syntactically valid service name dev produces a reserved dashboard path. The model keeps the SDK's subsequent refusal distinct from scaffold admission.
- Streaming models use the mixed Shelf descriptor, discrete monotonic time, symbolic messages and three counter IDs. The duplex model uses two ordered payloads (161 with a retained unknown-field marker, then 7), a separate invalid zero ID, and message token 1 for missing book. It distinguishes staged, flushed and received replies, late errors and interrupted siblings. The counter model explores individual sends through the first excess message. The fixture's limits are not global transport limits. Wire decoding, HTTP/2 framing, polling and socket delivery are abstract effects, not proofs about Blood's transport or live networks.
- Protocol evidence remains in tests/sessions.sh, tests/namespaces.sh, tests/debug.sh, tests/codegen.sh, tests/graphql.sh, tests/grpc.sh, tests/grpc-streaming.sh and tests/scaffold.sh. In particular the models do not establish arbitrary SQL safety, prove a complete GraphQL validator, inspect every error string, check a real listener's process tree or guarantee rollback after a cleanup failure.

| Rule | Source | Safety contract |
| --- | --- | --- |
| tools-install-integrity | bin/senketsu:183 | Setup may install a downloaded toolchain only after its pinned archive checksum passes. |
| tools-locked-build | bin/README.md:21 | Workspace checks, builds and tests must use frozen dependencies, not resolve new versions. |
| tools-run-alias | bin/senketsu:111 | Run forwards attach, list, stop and status to the same session actions and options after optional redaction; only detach requests a new session. |
| tools-scaffold-dispatch | bin/scaffold:14 | Dispatch only app new, app init and service new with their exact operand counts and required app option, never a runner launch. |
| tools-scaffold-name | bin/scaffold:7 | App and service names must be lowercase ASCII slugs of 1–63 characters with an initial letter, single internal hyphens and no all or shared. |
| tools-scaffold-path | bin/scaffold:11 | Adoption and service addition require canonical relative package members with regular nonlinked manifests; adopted directories must resolve inside the member and generated apps must be under examples. |
| tools-scaffold-lock | bin/scaffold:39 | Serialize scaffold writers through validation and publication so contenders cannot both claim one destination or discard a successful sibling registration. |
| tools-scaffold-new | bin/scaffold:84 | Publish a complete staged starter under a real examples directory only into an absent destination, never replacing an existing file, directory or link. |
| tools-scaffold-init | bin/scaffold:78 | Adoption adds only a previously absent app manifest for the supplied service root, rejecting conflicting service manifests and preserving source, package and workspace. |
| tools-scaffold-ownership | bin/scaffold:121 | Add a service only to matching generated manifest and registry contents, rejecting missing, linked, edited or already registered targets. |
| tools-scaffold-publication | bin/scaffold:126 | Install the new handler without replacement before registry then manifest, never replacing another handler or reporting success after a partial move. |
| tools-scaffold-identity | bin/README.md:26 | Normalize hyphens only in Blood symbols and entry names; emitted source roots, registry services and their public GET routes must retain the original identities. |
| tools-scaffold-routing | bin/scaffold:71 | Generated dispatch must select the route's service and reject unknown services; the generated entry must configure a valid catalog before running. |
| tools-dev-target | bin/senketsu:122 | Run, inspect, cron and MCP require the local self-hosted profile and a valid TCP port. |
| tools-cron-request | bin/senketsu:138 | Manual cron sends an empty loopback dashboard POST to one literal job and only attaches a validated explicit replay ID. |
| tools-plan-effects | bin/senketsu:375 | Printing a plan must not provision services or start the app listener. |
| tools-run-ownership | bin/senketsu:406 | Only one run may hold a checkout, entry and app namespace and no run may enter a fork in progress or a pending fork. |
| tools-managed-resources | bin/README.md:58 | Development preserves explicit bindings and otherwise assigns persistent resources by checkout, entry, app and logical name, never declaration order. |
| tools-run-cleanup | bin/senketsu:161 | Runner cleanup stops its own app before its managed containers and retains development volumes. |
| tools-watch-replacement | bin/senketsu:487 | A failed build leaves the previous app running and a rebuilt app may replace it only under an unchanged managed manifest. |
| tools-dashboard-build | bin/senketsu:303 | Reuse a dashboard only with a nonempty index and either an explicit prebuilt root or matching input and output stamps in run mode. |
| tools-build-environment | bin/senketsu:319 | Dashboard builds, GraphQL generation and MCP startup discard inherited database, cache and secret bindings. |
| tools-test-environment | bin/senketsu:385 | Test mode replaces development bindings, storage, port and dashboard settings, drops inherited runtime settings and secrets and supplies a fresh storefront E2E key. |
| tools-test-services | bin/senketsu:425 | Tests reserve SDK binding names and use disposable app, SDK and broker databases and a distinct SDK cache. |
| tools-test-gates | bin/senketsu:453 | Run E2E only after uncached native tests pass and the launched app is alive with a responding catalog. |
| tools-test-cleanup | bin/README.md:134 | Test exit, failure or interrupt removes the runner's disposable containers, anonymous volumes and scratch data without removing checkout data. |
| tools-checkout-local | bin/session:86 | Detached sessions and namespace operations require local loopback development, checkout-managed bindings and a local Unix Docker endpoint. |
| tools-session-exclusive | bin/session:111 | A checkout and entry may have at most one session even across data homes, and the supervisor must inherit the matching locks and start ID. |
| tools-session-port | bin/session:68 | Reserve an unused locked port in 1024–65535, failing rather than substituting for an unavailable explicit port. |
| tools-session-ready | bin/session:137 | Startup and restart report running only after the runner's own loopback child listener passes readiness, not another process winning the bind. |
| tools-session-status | bin/session:44 | An unlocked stale active record reports failed and cannot appear as active in the session list. |
| tools-session-stop | bin/session:204 | Stop targets only the current locked session ID; stale requests, client disconnects and timeouts cannot terminate another runner. |
| tools-session-log | docs/sessions.md:45 | Each start resets private lifecycle logs and records only fixed events and ports, never inherited values, application output or diagnostics. |
| tools-namespace-environment | bin/namespace:20 | Namespace operations discard inherited secrets, test database URL and developer SQL enablement. |
| tools-fork-locks | bin/namespace:221 | Fork requires distinct stopped checkouts with exclusive checkout, session and run locks, a complete source and an empty destination. |
| tools-fork-inputs | bin/namespace:226 | Fork requires matching Blood sources, locks and up migrations and executes only the destination plan. |
| tools-fork-volumes | bin/namespace:96 | Fork requires exactly the expected unattached plain local source volumes, no managed containers and no destination volumes. |
| tools-fork-workers | bin/namespace:134 | Copy helpers cannot pull images, use a network or write through source volume mounts. |
| tools-fork-objects | bin/namespace:82 | Only private single-link regular files of declared buckets with recognized object or revision names cross the fork; locks do not. |
| tools-fork-postgres | bin/namespace:159 | Copy only a clean PostgreSQL 17 source with expected databases, matching recorded migrations per managed database and no foreign servers. |
| tools-fork-database-copy | docs/namespaces.md:51 | Preserve application schema, rows, sequences and migrations in a fresh cluster without source credentials, ownership or grants. |
| tools-fork-queues | bin/namespace:189 | New database copies exclude deliveries, confirmed acknowledgements, subscriptions including pause flags, outbox, delivery history and durable cron rows. |
| tools-fork-cache | bin/namespace:200 | Copy each cache's checked append-only data with its expirations, refusing missing or invalid persistence. |
| tools-fork-independent | tests/namespaces.sh:163 | Writes to a published fork cannot change its source or another fork's database, cache or objects. |
| tools-fork-rollback | bin/namespace:120 | Publish only after all stages succeed; on ordinary failure roll back only the fork's owned containers, volumes and staged or partially moved files. |
| tools-smoke | bin/namespace:25 | Smoke sends a single literal-path GET to its ready child on loopback, fails on boot or HTTP errors and stops its own runner on exit. |
| tools-debug-local | bin/debug:34 | Debug inspection requires loopback development, local self-hosted settings and a valid port, without starting or provisioning an app. |
| tools-debug-inputs | bin/debug:40 | For read commands accept only valid identifiers, single applicable filters and bounded status, prefix, limit and offset. |
| tools-debug-sql | bin/debug:120 | The query command submits only a single SELECT of at most 8192 bytes without comment openers, NUL or internal semicolons and exposes no insert. |
| tools-debug-response | bin/debug.jq:6 | Inspect fixed loopback endpoints without redirects or proxies, fail closed on timeout, non-200, oversized or invalid data and omit raw errors. |
| tools-debug-trace | bin/debug.jq:29 | Group only identical trace IDs, apply filters to the same segment before limiting whole groups and omit span details. |
| tools-debug-metric | bin/debug.jq:52 | Reject malformed, nonfinite or duplicate metric series and duplicate labels; lookup returns only the named series. |
| tools-debug-rows | bin/debug.jq:65 | Return only a successful rectangular table of text or null cells with a consistent total, never a raw database error. |
| tools-debug-bucket | bin/debug.jq:76 | Filter object keys by literal prefix before paging and return only key, size, content type, ETag and revision. |
| tools-queue-input | bin/debug:78 | Queue commands require a valid subscription, a canonical positive signed 64-bit ID only for show and release, and bounded limits only on list operations. |
| tools-queue-selector | bin/debug:75 | The two-argument topic and local name form reaches the same selector as the dotted form. Never interpret a message ID or a limit flag as a subscription name. |
| tools-queue-projection | bin/debug.jq:83 | Preserve exact decimal ID strings and only structural fields; reject a mismatched subscription, invalid state or oversized page rather than printing raw diagnostics. |
| tools-queue-identity | bin/debug.jq:86 | The CLI checks both components of a qualified selector against the response, even when the topic contains periods. |
| tools-queue-links | dashboard/app/utils/catalog.ts:74 | An ambiguous or stale resource link does not open the first queue; an explicit topic opens only its one matching queue. |
| tools-queue-selection | dashboard/app/components/PubSubQueue.vue:36 | A stale view response or superseded lookup must not display one message's rows for a different selection. |
| tools-queue-mutation | dashboard/app/components/PubSubQueue.vue:56 | The UI dispatches a release only after confirming the selected dead letter or delayed retry under local control and never issues a second mutation while the first is pending. |
| tools-queue-release | bin/debug.jq:88 | Project only a known disposition on release, never one on reads or other controls. Distinguish a discard from both returns to the queue. |
| tools-mcp-local | bin/senketsu:216 | The stdio observer requires local loopback development without preview hosts and a nonprivileged port. |
| tools-mcp-tools | cli/mcp/observer/main.blood:82 | Only catalog, counters and trace reads may issue fixed loopback GETs; accept no arguments except a nonzero lower-hex trace ID for trace_get. |
| tools-mcp-projection | cli/mcp/README.md:9 | Project only catalog structure, built-in integer counters, at most 20 recent summaries or matching structural trace links, never payloads or resource values. |
| tools-mcp-bounds | cli/mcp/observer/main.blood:154 | Bound messages to 64 KiB, fetches to 3 seconds and 4 MiB and replies to 512 KiB, using generic errors for unavailable data. |
| tools-openapi-document | bin/generate:12 | Require one local unique-key document per input within 1 MiB and depth 32; validate both JSON and normalized YAML against the same OpenAPI 3.0 or 3.1 subset without server directives. |
| tools-openapi-format | bin/generate:17 | Read plans and specs ending in literal .json as JSON only. Other spec names require the frozen Blood YAML reader; never retry a rejected document as another format. |
| tools-openapi-yaml-bounds | codegen/openapi/reader/main.blood:80 | Cap YAML source and decoded storage at 1 MiB each, the parse at 131072 nodes, paths at depth 32 and normalized output at 4 MiB. |
| tools-openapi-yaml-tree | codegen/openapi/reader/main.blood:9 | Normalize only a single well-formed UTF-8 mapping; reject anchors, aliases, explicit tags and plain merge keys without expanding a graph. |
| tools-openapi-yaml-keys | codegen/openapi/reader/main.blood:67 | Require string keys or plain decimal status keys 100–599; reject duplicates both by YAML equality and by decoded JSON key, including quoted and plain forms of one status. |
| tools-openapi-yaml-normalization | codegen/openapi/reader/main.blood:31 | Emit sorted JSON objects, preserving sequence order and distinguishing strings, nulls, booleans and finite numbers before shared validation. Reject non-finite numbers. |
| tools-openapi-schema | bin/generate.jq:264 | Only supported bounded object models with valid required fields, known acyclic literal local references and supported wire types may generate. |
| tools-openapi-identifiers | bin/generate.jq:125 | Reject invalid or reserved generated identifiers and ambiguous operation IDs or parameter bindings. |
| tools-openapi-signature | bin/generate.jq:131 | Generate only supported methods with bodyless GET or required JSON input, one JSON success response in 200–203 and exact whole-segment path parameters. |
| tools-openapi-catalog | bin/generate.jq:159 | Every operation must exactly match a unique method and path of the selected catalog service before filtering, with no extra typed passthrough routes. |
| tools-openapi-exposure | bin/generate.jq:272 | Internal clients contain all documented operations, gateway clients only explicit public operations, and both include only the transitive signature models. |
| tools-openapi-resolution | bin/generate.jq:204 | Resolve only declared edges using service settings internally or a validated local-profile gateway origin, never an operation-supplied origin. |
| tools-openapi-context | codegen/testdata/main.blood:6 | Both client forms propagate trace context but only internal calls forward request fields. |
| tools-openapi-target | bin/generate.jq:214 | Reject empty, dot, separator, control or oversized string segments; percent-encode path and query values and reject targets over 8192 bytes before sending. |
| tools-openapi-response | codegen/testdata/main.blood:125 | Only successfully decoded 2xx data returns a typed result; redirects and other non-2xx statuses remain errors. |
| tools-openapi-annotations | bin/generate.jq:15 | At supported locations admit only empty x-encore objects (unmarked) or one boolean sensitive key, even in unused schemas or hidden operations. |
| tools-openapi-sensitivity | bin/generate.jq:155 | Resolve endpoint sensitivity from operation, path, then document, preserving explicit false and defaulting to false. |
| tools-openapi-projection | bin/generate.jq:165 | Record each occurrence of a schema through object and array edges, masking entire marked nodes without inferring from password or writeOnly; omit sensitive endpoints' shapes and conflicting response shapes. |
| tools-openapi-policy-bounds | bin/generate.jq:182 | Reject recording generation above 128 endpoints, 128 KiB compact policy, 256 fields per side, depth 16 or 256 bytes per field path. |
| tools-graphql-documents | codegen/graphql/generate.mjs:167 | Validate bounded local SDL independently without executable definitions and validate the separate operation and fragment document against it. |
| tools-graphql-subset | codegen/graphql/generate.mjs:47 | Emit only named queries and mutations without executable directives, introspection, unsupported result types or recursive or one-of input variables. |
| tools-graphql-shape | codegen/graphql/generate.mjs:70 | Reject invalid or colliding mapped symbols and records, enums, lists, selections or operation counts beyond the documented generation limits. |
| tools-graphql-output | bin/graphql:14 | Replace only a separate regular non-manifest Blood output atomically after successful nonempty locked generation; failures leave the prior file unchanged. |
| tools-graphql-request | codegen/graphql/generate.mjs:135 | POST only the named operation and its reachable fragments to a fixed service path on the supplied peer with variables separate from query text. |
| tools-graphql-wire | codegen/graphql/generate.mjs:77 | Preserve original wire names and nullable values and omit absent optional or defaulted inputs instead of sending explicit null. |
| tools-graphql-response | codegen/graphql/client.blood.tmpl:35 | Keep partial data and GraphQL errors together and reject failed transport, non-2xx, malformed or empty envelopes. |
| tools-grpc-roots | bin/grpc:90 | Stage only distinct safe schema paths from declared roots without links or special files, bounded to 256 files and 4 MiB for sources and descriptors. |
| tools-grpc-selection | codegen/grpc/generator/main.blood:40 | Default to root services only; explicit fully qualified selectors must resolve and cannot select undeclared imports. |
| tools-grpc-unary | codegen/grpc/generator/main.blood:53 | Require supported packaged proto3 services, at most 256 selectors and 1–256 canonical methods, rejecting any selected streaming method unless streaming was enabled. |
| tools-grpc-exposure | codegen/grpc/generator/main.blood:52 | Gateway filters exact services or methods before shape checks and dispatcher generation so a unary selection from a mixed service works without exposing private streams; internal includes all selected methods. |
| tools-grpc-stream-flag | bin/grpc:38 | Streaming requires exactly one explicit opt-in, rejecting duplicate flags without publishing output. |
| tools-grpc-stream-inventory | codegen/grpc/generator/main.blood:63 | Streaming inventories record both direction flags for every selected method including unary; legacy inventories omit both fields. |
| tools-grpc-stream-order | tests/grpc-streaming.sh:52 | Selector duplicates and order cannot change descriptor order, method counts or generated dispatch, and an invalid selection must preserve previous bindings. |
| tools-grpc-stream-envelope | tests/grpc-streaming.sh:116 | Malformed, over-1024-byte and truncated fixture requests terminate with invalid-argument, resource-exhausted and internal respectively, not a successful count. |
| tools-grpc-list-request | sdk/grpc/README.md:145 | Invoke the server-stream hook exactly once after half-close for one request only; missing or multiple requests fail without replies. |
| tools-grpc-list-page | codegen/grpc/fixtures/streaming.blood:19 | List emits ordered IDs from one through the requested limit including an empty page, rejecting limits above 32 without partial output. |
| tools-grpc-list-metadata | codegen/grpc/fixtures/streaming.blood:29 | Successful pages expose the reference header and exact count trailer, including zero, before handle release. |
| tools-grpc-count-admission | codegen/grpc/fixtures/streaming.blood:37 | Admit at most two concurrent counters; refusing a third cannot change a live call's count. |
| tools-grpc-count-limit | codegen/grpc/fixtures/streaming.blood:43 | Each counter permits 1024 messages; a further message fails without incrementing or returning a successful total. |
| tools-grpc-count-end | codegen/grpc/fixtures/streaming.blood:47 | A successful client stream returns exactly one total of its own messages, including zero, only after finish. |
| tools-grpc-count-close | codegen/grpc/fixtures/streaming.blood:52 | Closing a completed, failed or reset counter releases only that stream ID and makes its slot reusable. |
| tools-grpc-bidi-open | tests/grpc-streaming.sh:143 | Echo opens without waiting for headers and permits the first response before the next send or request half-close. |
| tools-grpc-bidi-order | codegen/grpc/fixtures/streaming.blood:61 | Echo returns each accepted message once in order with its unknown fields intact. |
| tools-grpc-half-close | sdk/grpc/README.md:132 | Finishing closes only the send side; further sends fail and queued responses remain readable until the terminal status. |
| tools-grpc-late-status | codegen/grpc/fixtures/streaming.blood:167 | A late zero-ID echo preserves earlier replies then returns not-found with message and binary details, never a successful stream end. |
| tools-grpc-hook-visibility | sdk/grpc/README.md:143 | Messages queued in a synchronous server hook cannot reach a client before that hook returns. |
| tools-grpc-stream-deadline | codegen/grpc/fixtures/streaming.blood:142 | The fixture charges connection time against its single two-second budget and receiving a reply cannot restart the remaining call deadline. |
| tools-grpc-stream-isolation | sdk/grpc/README.md:140 | Cancellation or expiry affects only the owning live call, returns the corresponding error and leaves a sibling stream usable on the same client. |
| tools-grpc-output | bin/grpc:127 | Under an output lock replace only a separate absent, empty or checksum-matching generated tree, restoring the old tree on ordinary publish failure. |
| tools-grpc-loopback | codegen/grpc/consumer/loopback.blood:5 | The cleartext helper uses literal loopback only and a two-second connect and default RPC timeout. |
| tools-generation-repeatability | docs/encore-rs.md:445 | Repeating generation with the same validated inputs and options must not change the emitted bindings. |
| tools-generation-authority | sdk/grpc/README.md:6 | Generating a client or method inventory cannot add a catalog route, grant runtime access or start a listener. |
