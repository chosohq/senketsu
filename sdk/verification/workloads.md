# Workloads: assumptions and limits

The SDK models use the actual catalog validator, workload checks, binding
loader and route projection with finite inputs, in-memory files and a test
environment. The external profile is validated before normal split startup.
Assume trusted deployment files and a private worker marker on one monotonic
clock. These checks enforce consistency with declared uses, not arbitrary code
isolation or automatic authorization of every SDK operation.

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
| workloads-catalog | sdk/workloads/bindings.blood:52 | Reject an invalid compiled catalog even when its bindings appear internally consistent. |
| workloads-identity | sdk/workloads/bindings.blood:53 | Workload metadata must identify the same application and carry a valid service-style workload name. |
| workloads-membership | sdk/workloads/bindings.blood:62 | Hosted services must be a nonempty duplicate-free subset of the catalog. |
| workloads-grant-owners | sdk/workloads/bindings.blood:65 | Every hosted service has its own grant list, including empty lists, and no unhosted grant owner is accepted. |
| workloads-grant-lookup | sdk/workloads/bindings.blood:46 | An operation is allowed only for a hosted service with an exact kind, resource name and action match in its own grants. |
| workloads-grant-coverage | sdk/workloads/bindings.blood:70 | Each declared use of each hosted service must be covered even when a different hosted service has that grant. |
| workloads-grant-surplus | sdk/workloads/bindings.blood:75 | Undeclared and duplicate grants are rejected even for the owner of a resource. |
| workloads-colocation | sdk/workloads/bindings.blood:80 | Colocated entries are exactly the distinct local targets of calls from hosted services, without duplicates. |
| workloads-discovery | sdk/workloads/bindings.blood:83 | Remote discovery contains exactly the nonhosted call targets of hosted services, never unrelated or colocated peers. |
| workloads-peer-address | sdk/workloads/bindings.blood:85 | Every discovered peer uses its normalized SENKETSU_SERVICE_ key and an origin accepted for the declared client edge. |
| workloads-worker-placement | sdk/workloads/bindings.blood:98 | Workers are distinct service.worker pairs with a hosted service and a valid service-style worker name. |
| workloads-load | sdk/workloads/bindings.blood:105 | Missing, unreadable, malformed or inconsistent bindings fail loading rather than yielding a partial or permissive workload. |
| workloads-target | sdk/workloads/bindings.blood:108 | The binding must match the resolved deployment target including the self-hosted default; an invalid target fails closed. |
| workloads-listen-gate | sdk/server.blood:78 | A configured runtime must decode its path and validate the selected binding before exposing the catalog or listening; absent configuration preserves the full plan. |
| workloads-route-projection | sdk/workloads/bindings.blood:119 | Restriction removes only unhosted services' routes, preserving hosted routes, service identities, resources and call edges. |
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
