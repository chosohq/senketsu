# Framework verification rules

Run `bin/senketsu setup`, then `bin/senketsu verify`. The focused check runs
entirely in Blood 0.0.25 after the repository adapter starts it. The same
check runs inside `bin/senketsu test` on pull requests and main. It needs no
cloud account and adds no deployment step. The focused command does not
replace the live tests in [release checks](release.md).

Coverage is **distinct inventoried rules with a completed exact proof / all
inventoried rules**. Both the denominator and the model implementations are
reviewable below. The tables describe shipped safety obligations, not every
statement, test case, example feature or future goal in the Encore comparison.
Each ID occurs in the table and at the corresponding `assert_rule` or
`assert_inputs` call. Adjacent proofs share a native test named for its first ID;
they do not share a verdict.

| Inventory and assumptions | Native models | Subject |
| --- | --- | --- |
| [Verification accounting](../sdk/verification/accounting.md) | [Blood](../sdk/verification/accounting_tests.blood) | Required areas, model bindings, compiler execution, proof receipts and totals |
| [Installed application commands](../sdk/verification/appcommands.md) | [Blood](../sdk/verification/appcommands_tests.blood) | Foreground Exec, lazy workspace ownership, stable Check scripts, readiness, framing and teardown |
| [Declaration](../sdk/verification/declaration.md) | [Blood](../sdk/verification/declaration_tests.blood) | Catalog, discovery, ownership, policy, workload bindings |
| [Typed app configuration](../sdk/verification/appconfig.md) | [Blood](../sdk/verification/appconfig_tests.blood) | Declaration and grant admission, selectors, checked layers, secrets, process bootstrap and live revisions |
| [Ingress](../sdk/verification/ingress.md) | [Blood](../sdk/verification/ingress_tests.blood) | Routing, browser policy, gateway, private admin authorization and audit, developer plane, lifecycle |
| [Shutdown](../sdk/verification/shutdown.md) | [Blood](../sdk/verification/shutdown_tests.blood) | Process intake, drain budget, resource release, final export and forced exit |
| [Boundary](../sdk/verification/boundary.md) | [Blood](../sdk/verification/boundary_tests.blood) | Profiles, peers, cloud SDK, bridge and workers |
| [OpenSSL bindings](../sdk/verification/digest.md) | [Blood](../sdk/verification/digest_tests.blood) | Digest context ownership, provider status and size checks, byte lengths and comparison cleanup |
| [OpenSSL client transport](../sdk/verification/tlsnative.md) | [Blood](../sdk/verification/tlsnative_tests.blood) | Trust bundle decoding and cleanup, session and BIO ownership, native buffer and error handling |
| [SQL](../sdk/verification/sql.md) | [Blood](../sdk/verification/sql_tests.blood) | PostgreSQL, reader roles, explorer, ClickHouse, migration and recovery |
| [PostgreSQL executors](../sdk/verification/postgres.md) | [Blood](../sdk/verification/postgres_tests.blood) | Service grants, framed queries, prepared ownership, row streaming, transaction outcomes, error diagnostics and pool recovery |
| [ClickHouse reads](../sdk/verification/clickhouse.md) | [Blood](../sdk/verification/clickhouse_tests.blood) | Read-only streaming transport, RowBinary, typed and dynamic projections, cardinality and cancellation |
| [Replicas](../sdk/verification/replicas.md) | [Blood](../sdk/verification/replicas_tests.blood) | Read-only routing, recovery state, eligibility, pool lifecycle and no statement replay |
| [Storage](../sdk/verification/storage.md) | [Blood](../sdk/verification/storage_tests.blood) | Conditional writes, versioned reads, publication, retention and lifecycle |
| [Object metadata](../sdk/verification/objectmeta.md) | [Blood](../sdk/verification/objectmeta_tests.blood) | Final map validation, preflight and preservation, provider limits, native mutation decoding and conditional streams |
| [Provider objects](../sdk/verification/objects.md) | [Blood](../sdk/verification/objects_tests.blood) | Ranges, revisions, metadata, optional action scopes and provider conditions |
| [Lifecycle](../sdk/verification/lifecycle.md) | [Blood](../sdk/verification/lifecycle_tests.blood) | Local object lifecycle preview, execution, archival and failures |
| [Settings](../sdk/verification/settings.md) | [Blood](../sdk/verification/settings_tests.blood) | Secret resolution, layers, validation and reload |
| [Local environment](../sdk/verification/environment.md) | [Blood](../sdk/verification/environment_tests.blood) | Local settings scope, file handling, stdin, secret replacement and watch sessions |
| [Cache](../sdk/verification/cache.md) | [Blood](../sdk/verification/cache_tests.blood) | Redis protocol and transactions, test fixtures and isolation |
| [Redis streams](../sdk/verification/streams.md) | [Blood](../sdk/verification/streams_tests.blood) | Stream reads, group administration, pending entries, ACK, claims and dedicated blocking sockets |
| [Named fixtures](../sdk/verification/fixtures.md) | [Blood](../sdk/verification/fixtures_tests.blood) | Module selection, named snapshots, concurrent reuse, invalidation, recovery and teardown |
| [Delivery](../sdk/verification/delivery.md) | [Blood](../sdk/verification/delivery_tests.blood) | Publication, ordering, retry, fencing, acknowledgment, UTC jobs |
| [Local broker](../sdk/verification/broker.md) | [Blood](../sdk/verification/broker_tests.blood) | Protobuf, attribute expressions, pause, structural journal and release |
| [Embedded NSQ](../sdk/verification/nsq.md) | [Blood](../sdk/verification/nsq_tests.blood) | NSQ V2, private SQLite queues, control, delivery and recovery |
| [Native JSON Pub/Sub](../sdk/verification/signups.md) | [Blood](../sdk/verification/signups_tests.blood) | Typed declarations, registration, scoped journals, NSQ envelope, delivery and session lifecycle |
| [Subscription filters](../sdk/verification/filters.md) | [Blood](../sdk/verification/filters_tests.blood) | Portable predicates, checked assignments, filtered service-test cursors and atomic channel selection |
| [Named Pub/Sub](../sdk/verification/named.md) | [Blood](../sdk/verification/named_tests.blood) | Typed name resolution, positioned grants, per-main assignments, channel activation and recovery |
| [Named workers](../sdk/verification/workers.md) | [Blood](../sdk/verification/workers_tests.blood) | Process layout, role assignment, service-level authority, demand, lifecycle and replacement |
| [Architectural policy](../sdk/verification/policy.md) | [Blood](../sdk/verification/policy_tests.blood) | Checked CEL, graph projection, directed reachability, scope, diagnostic sites, nonblocking Run updates |
| [Native local cron](../sdk/verification/cron.md) | [Blood](../sdk/verification/cron_tests.blood) | Static jobs, minute grid, service calls, checkout overrides and Run lifetime |
| [Pub/Sub operator](../sdk/verification/operator.md) | [Blood](../sdk/verification/operator_tests.blood) | Private checkout, consent, selectors, delivery administration and bounded history |
| [Telemetry](../sdk/verification/telemetry.md) | [Blood](../sdk/verification/telemetry_tests.blood) | Context, spans, logs, redaction, metrics, OTLP and dashboard projections |
| [GraphQL recording](../sdk/verification/graphql.md) | [Blood](../sdk/verification/graphql_tests.blood) | Endpoint binding, operations, safe copies, stream frames and scope restoration |
| [gRPC recording](../sdk/verification/grpcrecord.md) | [Blood](../sdk/verification/grpcrecord_tests.blood) | Method and field options, protobuf copies, metadata, caller ownership, stream completion and wire status |
| [Tools](../sdk/verification/tools.md) | [Blood](../sdk/verification/tools_tests.blood) | Runner, scaffolding, sessions, namespace forks, inspection, MCP, client and streaming RPC generation |
| [Native OpenAPI](../sdk/verification/openapi.md) | [Blood](../sdk/verification/openapi_tests.blood) | Retained input, strict client and policy schemas, diagnostics, generated source and recorded copies |
| [Workloads](../sdk/verification/workloads.md) | [Blood](../sdk/verification/workloads_tests.blood) | Runtime bindings, isolated API and worker roles, readiness and worker progress |
| [Permissions](../sdk/verification/permissions.md) | [Blood](../sdk/verification/permissions_tests.blood) | Offline role compilation and provider-specific permission projections |
| [Release](../sdk/verification/release.md) | [Blood](../sdk/verification/release_tests.blood) | Deployment admission, data identities, topology, scaling and recovery |

## What counts

The [test-only harness](../sdk/verification/proof_tests.blood) uses Blood
0.0.25's `pkg/verify`. `verify.spec` and `try_explore` must exhaust the exact
graph, without depth or state caps, and return `verify.Proof.Proved` with graph
statistics. An invariant violation is a model failure. A proof must also reach
both normal and adverse observations for that specific rule. A pending state is
not a witness. For example, the create race checks both possible winners; a
separate control disables exclusion and requires a six-action counterexample.
The [real filesystem race](../sdk/storage/conditions_race_tests.blood) still runs.

Protocol models enumerate enabled operations from each state, including
conflicting operations, failed effects and retries. For decisions, `InputSpace`
models each member of a finite input partition as an action from a common
initial state. The successor retains the input and the outcome of checking the
decision against the contract. For example, the range model crosses invalid
and valid offsets with zero, short, exact and overflow-sized lengths against
the actual in-memory bucket. An input may not be silently discarded. Exhaustion
is over these specified domains, **not** every concrete string, machine word,
possible deployment or unbounded population of clients.

The [runner](../sdk/cmd/launcher/proofcheck/main.blood) validates inventory IDs, source locations and
model bindings before starting Blood with verdict caching disabled. It matches
the ordered receipts emitted **after** the native assertions to the corresponding
completed tests in Blood's JSON output. Missing, duplicate, refused, cached,
skipped, failed, sampled, unknown and bounded proofs cannot satisfy the gate.
Skips of unrelated live tests do not count as proofs or invalidate a proof.
The child has a 15-minute budget and a 16 MiB stdout limit. Its exit status
and test counts must agree with the report. No previous report is reused.

To run the native mutation tests separately, use
`BLOOD_NO_VERDICT_CACHE=1 blood --frozen test -k 'proofcheck.' --all-reaching`
from the checkout. If `setup` installed Blood outside `PATH`, substitute
`~/.local/share/senketsu/blood-0.0.25/blood` for `blood` (default Linux location).
For the focused runner directly, use
`blood --frozen run --dev appcli.proofcheck.main -- blood`. The full
`bin/senketsu test` gates still prepare the dashboard and live test services.

## Maintaining the inventory

Run `bin/senketsu verify` for **every** pull request and put the proved/total count in the description alongside the relevant scenario evidence and model limits. If a PR adds an area, put its stem on one line in [areas.txt](../sdk/verification/areas.txt) and link the pair in the table above. Each registered stem requires both `STEM.md` and `STEM_tests.blood`. Unregistered files of either kind are rejected; `proof_tests.blood` is the shared harness, not an inventory area.

When changing a contract, inspect the SDK, its callers, documented behavior,
and scenario tests. Register each independent guarantee **before** implementing
its model. Preserve the ID for an existing obligation. Add a table row with a
repo-relative `path:line` and a single matching assertion in the area's
`*_tests.blood` file, keeping the call on one line. Use a distinct model
selector or decision evaluator per ID. Check that a change violating the
contract would break the invariant, not just change an unrelated witness.
Keep live tests, including the exceptional paths a model abstracts. The gate
detects missing mappings, not an unregistered new requirement; reviewing the
inventory against the code remains necessary.

These are proofs about Senketsu decisions at the boundaries stated in each
table. Many exercise production Blood functions using in-memory effects.
Others describe protocol transitions, including SQL atomicity, OS ownership,
provider responses and non-Blood tooling, **not** a proof of equivalence to
the actual Bash, jq, JS, Go, SQL or infrastructure templates. They do not
certify the compiler, third-party implementations, cryptography, cloud IAM,
real transport or disk persistence, arbitrary application code, liveness,
throughput, visual layout or production readiness.
