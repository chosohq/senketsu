# Workloads: assumptions and limits

The SDK models use the actual catalog validator, workload checks, binding
loader and route projection with finite inputs, in-memory files and a test
environment. The external profile is validated before normal split startup.
Assume trusted deployment files and a private worker marker on one monotonic
clock. These checks enforce consistency with declared uses, not arbitrary code
isolation or automatic authorization of every SDK operation.

The mount checks exercise the launcher's SDK gate on real encoded bytes under
MemFs and use the build's trusted projection of hosted services, calls and
uses. Equal bytes model equal checksums; actual SHA-256 through OpenSSL is
exercised in tests/images.sh, not modeled. The pin is independently supplied by the
operator; assume an immutable, read-only deployment file for the process
lifetime. It is a freshness check, not authentication. Launcher execution
and argument forwarding are modeled, not a proof of POSIX exec or Docker.
The application still owns its compiled catalog, settings and provider checks.

For release inputs, finite witnesses exercise the actual native source selector,
config decoders, metadata and resource projection, SDK checks and process
environment construction. The model covers the supported self-host fields, not
all protobuf messages, compression streams, schema versions or deployment
services. Assume one immutable placement descriptor, trusted pins, operator-
controlled paths and environment, and synthetic values. No proof of compression,
cryptography, PostgreSQL authentication, role privileges, OS size limits or
provider behavior. `tests/runtime-inputs.sh` uses v2.0.6 writer and protoc
vectors, two disposable databases and real container starts.

Storefront depends on the SDK, not vice versa. Its entry points, split catalog,
PostgreSQL privilege queries, signal waits, poll effects and marker writes are
therefore modeled as transitions, not calls into the example. SQL privileges
are effective privilege answers, including inherited grants; the database
checks are startup checks, not a continuous audit. Receipt settlement and
independent API and worker restarts are covered separately.
Health measures recent error-free polling, not completion of every order.
These finite graphs do not execute SQL, deploy containers or verify OS, proxy,
IAM or cloud-provider enforcement. See docs/release.md:17 and deploy/isolated/README.md.

| Rule | Source | Safety contract |
| --- | --- | --- |
| workloads-catalog | sdk/workloads/bindings.blood:54 | Reject an invalid compiled catalog even when its bindings appear internally consistent. |
| workloads-identity | sdk/workloads/bindings.blood:61 | Workload metadata must identify the same application and carry a valid service-style workload name. |
| workloads-membership | sdk/workloads/bindings.blood:70 | Hosted services must be a nonempty duplicate-free subset of the catalog. |
| workloads-grant-owners | sdk/workloads/bindings.blood:73 | Every hosted service has its own grant list, including empty lists, and no unhosted grant owner is accepted. |
| workloads-grant-lookup | sdk/workloads/bindings.blood:48 | An operation is allowed only for a hosted service with an exact kind, resource name and action match in its own grants. |
| workloads-grant-coverage | sdk/workloads/bindings.blood:78 | Each declared use of each hosted service must be covered even when a different hosted service has that grant. |
| workloads-grant-surplus | sdk/workloads/bindings.blood:83 | Undeclared and duplicate grants are rejected even for the owner of a resource. |
| workloads-colocation | sdk/workloads/bindings.blood:88 | Colocated entries are exactly the distinct local targets of calls from hosted services, without duplicates. |
| workloads-discovery | sdk/workloads/bindings.blood:91 | Remote discovery contains exactly the nonhosted call targets of hosted services, never unrelated or colocated peers. |
| workloads-peer-address | sdk/workloads/bindings.blood:93 | Every discovered peer uses its normalized SENKETSU_SERVICE_ key and an origin accepted for the declared client edge. |
| workloads-worker-placement | sdk/workloads/bindings.blood:106 | Workers are distinct service.worker pairs with a hosted service and a valid service-style worker name. |
| workloads-load | sdk/workloads/bindings.blood:113 | Missing, unreadable, malformed or inconsistent bindings fail loading rather than yielding a partial or permissive workload. |
| workloads-target | sdk/workloads/bindings.blood:132 | The binding must match the resolved deployment target including the self-hosted default; an invalid target fails closed. |
| workloads-listen-gate | sdk/server.blood:43 | A configured runtime must decode its path and validate the selected binding before exposing the catalog or listening; absent configuration preserves the full plan. |
| workloads-gateway-placement | sdk/routing/exposure.blood:257 | A named gateway requires both that gateway and every service targeted by its table to be hosted locally, even without documented routes. |
| workloads-route-projection | sdk/workloads/bindings.blood:142 | Restriction removes only unhosted services' routes, preserving hosted routes, service identities, resources and call edges. |
| workloads-mount-file | sdk/workloads/mount.blood:38 | Native JSON launcher inputs must be readable regular files at the fixed paths, not final symlinks, invalid UTF-8, malformed documents or files over 16 MiB. |
| workloads-mount-pin | sdk/workloads/mount.blood:94 | Only the exact independently pinned bytes can start, including fields outside the SDK projection; a missing or stale digest fails. |
| workloads-mount-target | sdk/workloads/mount.blood:106 | Mounted startup requires a valid security profile, the fixed runtime path and the binding's matching deployment target. |
| workloads-mount-environment | sdk/workloads/mount.blood:29 | Native mounted environment pairs are exactly development with the development name or ephemeral with a different valid placement slug. |
| workloads-mount-placement | sdk/workloads/mount.blood:18 | Mounted application, workload, full hosted service membership and ordered gateway and worker lists must match the image, even for shared program entries. |
| workloads-mount-edges | sdk/workloads/mount.blood:23 | Launch checks grants and local and remote calls against the image's hosted projection even for a custom program. |
| workloads-mount-exec | deploy/workloads/launcher/main.blood:14 | The launcher may replace itself only after successful validation, selecting the fixed application binary and preserving its arguments and native environment; validation and exec errors fail closed. |
| workloads-runtime-priority | sdk/workloads/runtime_input.blood:8 | Presence selects infra path, runtime inline, then runtime path; an empty, non-Unicode or unreadable winner never falls through. |
| workloads-runtime-file | sdk/workloads/runtime_input.blood:15 | Alternate files are bounded regular absolute paths, never final symlinks, directories or competing native mounts. |
| workloads-runtime-inline | sdk/workloads/runtime_input.blood:40 | Inline accepts runtime JSON or standard or old URL-safe protobuf base64 including wrapping, with gzip only when explicitly marked. |
| workloads-runtime-binary | sdk/workloads/runtime_input.blood:57 | Runtime files distinguish JSON, raw and gzip protobuf, including a protobuf beginning with a newline and opening brace, never base64 text. |
| workloads-runtime-gzip | sdk/workloads/runtime_input.blood:31 | Reject corrupted, truncated, multi-member and oversized compressed runtime data before projection. |
| workloads-runtime-json | sdk/workloads/runtime_config.blood:202 | Refuse duplicate keys, unsupported fields, invalid encoding, malformed or mismatched JSON shapes rather than silently reading a different document. |
| workloads-runtime-proto | sdk/workloads/runtime_proto.blood:7 | Decode actual v1 environment, deployment and resource wire fields with correct tags, enum numbers and types; reject incomplete nested data. |
| workloads-runtime-infra | sdk/workloads/infra_config.blood:78 | An infrastructure app ID becomes the slug, not the opaque ID. Accept the four metadata types, not the CLI selector preview; a missing type defaults to development. |
| workloads-runtime-meta | sdk/workloads/deployment.blood:56 | Preserve distinct runtime application ID and slug, independent name, type and cloud from enums by number or name, not from a request or profile. |
| workloads-runtime-deploy | sdk/workloads/deployment.blood:66 | Build, deployment time, hosted names and optional declared worker are taken from deployment metadata; reject malformed timestamps and invalid worker claims. |
| workloads-runtime-scope | sdk/workloads/deployment.blood:85 | Derive exact grants only from image placement, requiring matching application, services, workers, gateways and declared peers, independent of supplied settings. |
| workloads-runtime-subscriptions | sdk/workloads/deployment.blood:113 | Same-named subscriptions retain their full topic-qualified target and owning service through launch and catalog validation; neither a bare name nor the sibling topic grants access. |
| workloads-runtime-target | sdk/workloads/deployment.blood:90 | Descriptive cloud metadata never enables a provider. Explicit AWS and GCP deployments must match it and still require external security. |
| workloads-runtime-gateways | sdk/workloads/deployment.blood:133 | Gateway IDs and names are unique, with a concrete first origin and no ambiguous hosts or catch-alls. Legacy base URLs cannot claim another gateway's hostname. |
| workloads-runtime-settings | sdk/workloads/deployment.blood:165 | Settings must be valid JSON bytes with exactly one value per supplied declared service and name; shared values reach only declared consumers. |
| workloads-runtime-password | sdk/workloads/runtime_sql.blood:7 | Resolve one password source, preserving exact text, encoded or literal JSON-key values; missing, malformed, conflicting or unsupported sources fail closed. |
| workloads-runtime-url | sdk/workloads/runtime_sql.blood:39 | Bind only a primary SQL server through the existing SDK URL validator, encoding credentials as components and preserving the external security restrictions. |
| workloads-runtime-sql | sdk/workloads/runtime_sql.blood:74 | Require unique SQL names and roles covering the workload only, distinct reader logins and exact reader versus writer key selection. |
| workloads-runtime-child | sdk/workloads/mount.blood:64 | The child receives only the winning selector, validated scope, exact database and peer bindings and ordinary process values; conflicting bindings are refused. |
| workloads-runtime-cache-identity | sdk/workloads/mount.blood:66 | Preserve the runner's Redis application identity and database on every alternate transport; never infer a channel prefix from the opaque ID or environment when the runner key is missing or malformed. |
| workloads-runtime-sdk | sdk/workloads/bindings.blood:113 | SDK startup under an alternate selector requires the launcher scope and a matching compiled catalog, target and image projection. |
| workloads-runtime-recovery | sdk/workloads/deployment.blood:183 | Deployment loading verifies the raw transport pin and scope before exposing a stable metadata snapshot; changing an input cannot silently switch targets and a corrected launch recovers. |
| workloads-split-catalog | examples/storefront/isolation.blood:9 | Fulfillment takes subscription ownership, consumption, topic publication and bucket writes, gaining bucket read and database read and write without cache, secret or cron privileges. |
| workloads-split-profile | examples/storefront/isolation.blood:25 | Both split processes require valid external security and a validated split catalog binding at exactly /app/runtime.json before normal startup. |
| workloads-api-placement | examples/storefront/isolation.blood:33 | The api workload hosts exactly the four non-fulfillment services, only the edge gateway and no worker. |
| workloads-worker-role | examples/storefront/isolation.blood:28 | The worker workload hosts only fulfillment and fulfillment.issue with no gateway. |
| workloads-worker-environment | examples/storefront/isolation.blood:30 | An isolated worker rejects even empty cache or reports-secret variables before opening resources. |
| workloads-worker-entry | examples/storefront/worker/main.blood:7 | After security validation, only a lone health command probes; normal execution requires no arguments and chooses the local worker only for self-hosting. |
| workloads-database-identity | examples/storefront/runtime.blood:123 | Startup requires verified provider access, exactly one matching subscription, no database or public schema creation privilege and the correct API, worker or shared SQL user. |
| workloads-worker-sql | examples/storefront/isolation.blood:44 | Worker startup rejects table access to orders, reports or cron, subscription mutation, delivery insertion or truncation and delivery payload updates. |
| workloads-worker-queue | examples/storefront/isolation.blood:49 | Worker startup requires delivery read, delete, lease-token update and broker-sequence usage. |
| workloads-api-sql | examples/storefront/runtime.blood:126 | API startup requires orders and reports select and insert, queue insert and broker-sequence usage, but rejects delivery read, update, delete or truncate and subscription mutations. |
| workloads-shared-sql | examples/storefront/runtime.blood:132 | The shared runtime still requires delivery select, update and delete in addition to enqueue access, including for a nonisolated cloud worker. |
| workloads-cron-sql | examples/storefront/runtime.blood:136 | Runtime startup requires matching cron registration, sequence usage, read and all six cursor updates but prohibits cron row creation or removal and name or schedule changes. |
| workloads-api-readiness | examples/storefront/runtime.blood:67 | API readiness requires a database lease, successful probe query and cache probe, releasing any borrowed lease on success or failure. |
| workloads-api-consumption | examples/storefront/runtime.blood:85 | Cloud and isolated API ticks leave receipt delivery to workers without disabling scheduled work; only shared local ticks may consume up to eight receipts. |
| workloads-progress-start | examples/storefront/progress.blood:13 | Only an isolated worker with checks explicitly enabled clears prior progress at startup, failing startup if cleanup fails. |
| workloads-progress-write | examples/storefront/progress.blood:21 | Enabled completion writes the monotonic marker atomically at first completion and after at least five seconds or a clock regression, advancing last-write state only on success. |
| workloads-health-fence | examples/storefront/progress.blood:32 | Health requires an enabled check and a readable unsigned marker no later than now and at most 45 seconds old, inclusive. |
| workloads-local-poll | examples/storefront/isolation.blood:83 | Local progress follows a nonthrowing receipt poll including idle, never a signal, claim or resolution failure; failed readiness I/O terminates the worker. |
| workloads-cloud-poll | examples/storefront/cloud.blood:102 | Cloud progress requires both forward and pull to return without errors, counting idle as progress and suppressing a write on either error. |
| workloads-stop-fence | examples/storefront/cloud.blood:96 | A split worker stopping before polling cannot advance progress, and a stop after forwarding prevents the next pull and progress update. |
| workloads-progress-stop | examples/storefront/isolation.blood:85 | A stop observed after a receipt poll suppresses the next progress write in both local and cloud workers. |
| workloads-poll-delay | examples/storefront/cloud.blood:103 | Isolated workers poll immediately after work and delay when idle, 250 ms locally or 500 ms in cloud mode if neither stage handled work. |
| workloads-graph-members | sdk/resource_bindings.blood:155 | Each source-backed workload must project exactly the checked grant owners' used named resources, including empty members, without surplus, duplicate or omitted targets. |
| workloads-graph-settings | sdk/resource_bindings.blood:163 | Reject workload bindings that change the declaring service, name, kind, ClickHouse port, bucket options or topic wire and delivery contract. |
| workloads-graph-lookup | sdk/resource_bindings.blood:170 | Only a hosted service can obtain a workload graph, and a colocated caller cannot borrow another service's lookup. |
| workloads-graph-placement | sdk/workloads/mount.blood:20 | A mounted workload must match the image's resource projection; promoted deployments inherit it from the image rather than the supplied configuration. |
| workloads-graph-readers | sdk/workloads/runtime_sql.blood:79 | A checked image's read and read_primary sites must cover exactly its database read grants; derive only requested reader keys from a distinct primary-server reader login, including for a service that also writes. |
| workloads-graph-selection | sdk/resource_bindings.blood:114 | Derive binding targets from checked service grants, not merely listening services. A selected consume grant includes its own topic metadata, not an unselected sibling. |
