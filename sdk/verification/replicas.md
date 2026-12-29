# PostgreSQL replica routing: modeling assumptions and limits

Routing is opt-in. The [SQL inventory](sql.md) covers the original reader and
writer bindings and the server-side privilege predicates. These proofs use the
real route, driver and pool with a simulated network and clock. The peer
records connection attempts and SQL and supplies PostgreSQL frames, not real
authentication, replication or privilege enforcement. A recovery flag is a
snapshot, not evidence of cluster lineage, fencing, freshness or future role.

Inputs partition URL and JSON syntax, size boundaries, security profiles,
driver errors and server evidence. The peer records dials (`D`), certificate
or SCRAM checks (`C` or `S`), reader checks (`R`) and application SQL (`Q`).
Cold selection crosses every recovery arrangement for two to four nodes and
explores failure sequences on four. Pool histories use one slot, a competing
borrower and up to three checkouts with changes between probes. Deadlines
concern configured budgets and cooperative waits, not wall-clock latency.
The SQL replay check covers a caller operation, not retries by external drivers.

| Rule | Source | Safety contract |
| --- | --- | --- |
| replicas-list | sdk/database/replicas.blood:29 | Require the selected reader binding and its database's JSON list of one to three additional URLs, at most 16 KiB, preserving declaration order. |
| replicas-identity | sdk/database/replicas.blood:37 | Validate every additional URL before use: same reader login, physical database, password presence and SSL mode, no startup options, and no URL or credential in configuration failures. |
| replicas-distinct | sdk/database/replicas.blood:41 | Reject repeated host and port pairs, including the base, regardless of password; retain each distinct endpoint's own credentials and redacted URL. |
| replicas-transport | sdk/database/replicas.blood:18 | Require IPv4 and sslmode=require or explicit disable on 127.0.0.1, applying the stricter external provider URL policy to the base and every candidate. |
| replicas-startup | sdk/database/replicas.blood:22 | Override the driver startup timeout on every endpoint to one second without modifying the configured URL. |
| replicas-profile | sdk/database/replicas.blood:54 | Before open, URL export or pool checkout reject invalid configuration or a change of security profile or authentication mode without dialing. |
| replicas-deadline | sdk/database/replicas.blood:78 | Cap probe waits at the remaining verification budget without extending shorter waits and fail at or past the deadline. |
| replicas-probe-budget | sdk/database/replicas.blood:88 | Provider and reader checks share one second after startup; a blocked check at the deadline makes that node unavailable. |
| replicas-failures | sdk/database/replicas.blood:61 | Only closure, I/O and SQLSTATE 57P01, 57P02, 57P03 or 53300 permit another candidate; other failures become a generic configuration error. |
| replicas-evidence | sdk/database/reader.blood:95 | Require exactly one reader evidence row with one non-null decodable recovery flag; malformed or missing evidence stops routing. |
| replicas-provider | sdk/database/replicas.blood:94 | External probes require backend TLS evidence for the pinned client certificate or managed SCRAM mode before reader verification. |
| replicas-read-order | sdk/database/replicas.blood:131 | Ordinary reads try listed standbys in order before the base, which may be in either recovery state. |
| replicas-primary-order | sdk/database/replicas.blood:106 | Primary reads try their base before the list and may select a promoted node but never one in recovery. |
| replicas-fallback | sdk/database/replicas.blood:130 | Attempt each endpoint at most once, advance only on unavailability or wrong role, stop on authentication or verification failure, and return generic I/O on exhaustion. |
| replicas-export | sdk/database/replicas.blood:153 | URL export closes the probe and returns only the selected endpoint's redacted URL on success. |
| replicas-no-replay | sdk/database/replicas.blood:145 | Dedicated and pooled connections stay pinned after handoff; never replay application SQL or hide server errors or a lost reply behind failover. |
| replicas-pool-options | sdk/database/replica_pool.blood:18 | Apply 15-second statement and 5-second lock timeouts to every local pooled endpoint and leave external startup options empty. |
| replicas-capacity | sdk/database/replica_pool.blood:45 | One lazy positive-sized pool spans all nodes; full checkout fails immediately with Busy without another dial or lease. |
| replicas-reservation | sdk/database/replica_pool.blood:50 | A failed selection discards its ticket and restores capacity, including after a failed warm verification. |
| replicas-recheck | sdk/database/replicas.blood:123 | Recheck a live idle session before other nodes, reject changed provider or reader evidence, and skip a just-probed unavailable or wrong-role node during fallback. |
| replicas-expiry | sdk/database/replica_pool.blood:16 | Retire and close sessions reaching 30 seconds on return or checkout rather than handing them out again. |
| replicas-return | sdk/database/replica_pool.blood:67 | Only a released, open, transaction-idle lease can return to idle; discard, closed, active and failed sessions are invalidated and closed. |
| replicas-shutdown | sdk/database/replica_pool.blood:59 | Closing the pool does not revoke a live lease; the last owner closes remaining idle sessions. |
