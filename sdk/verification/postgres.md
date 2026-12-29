# PostgreSQL executors: modeling assumptions and limits

The models exercise the SDK entry points and native wire codecs with a finite
in-memory PostgreSQL peer. A trace records connection, startup, extended query
and reset writes. The exchange matrix supplies zero, one or two rows, a
deliberately different command count, malformed frames, interrupted output,
statement and startup errors, reset failures and non-idle replies. The
one-slot peer has no cancellation key; early abandonment exercises discard,
not the server's delivery of a CancelRequest.

The transaction graph has one lease, one two-row statement, one grant
revocation and one terminal decision. It models the atomicity policy, not
the server's filesystem, concurrent scheduling, trusted SQL that takes over
transaction control, or the outcome of an interrupted autocommit. Input
partitions cover valid and invalid identities, exact operation checks,
projected names, representative SQLSTATEs and every subset of eight
optional diagnostic fields. Assume trusted launcher projection and
PostgreSQL replies. The [SQL](sql.md) and [replica](replicas.md) rules
cover the underlying binding, role, provider and routing contracts.

Neither authentication, network timing, arbitrary SQL, parsing application
source, nor actual PostgreSQL commits are proved here. The [live SDK
tests](../database/postgres_tests.blood) check real blocked and interrupted
results, including the distinction between server output and caller EOF.

| Rule | Source | Safety contract |
| --- | --- | --- |
| postgres-states | sdk/database/postgres_error.blood:16 | Map all 14 categories to stable spellings, including exactly five-byte class 08 and the unknown-state fallback. |
| postgres-origin | sdk/database/postgres_error.blood:108 | Keep server reports distinct from transport failures and from caller/configuration/codec errors. |
| postgres-diagnostics | sdk/database/postgres_wire.blood:68 | Preserve the primary message and nonlocalized severity plus each supplied diagnostic, without appending optional values to display output. |
| postgres-headers | sdk/database/postgres_wire.blood:35 | Admit only complete headers and declared lengths from four bytes through the native codec limit. |
| postgres-packets | sdk/database/postgres_protocol.blood:103 | Separate SQL from bound data; include explicit OIDs and one Execute in a single Parse/Bind/Describe/Execute/Sync packet, rejecting missing typed OIDs. |
| postgres-owner | sdk/database/postgres_protocol.blood:116 | Prepared binds require the same acquired identity, parameter count and compatible supplied types, without a new Parse. |
| postgres-types | sdk/database/postgres_wire.blood:53 | A prepared parameter description must carry exactly its announced OIDs in order. |
| postgres-count | sdk/database/postgres_protocol.blood:141 | Read the final unsigned command count including SELECT and UPDATE, with zero for a nonnumeric or overflowing suffix. |
| postgres-options | sdk/database/postgres_transaction.blood:10 | Enforce read-only access and preserve requested isolation, mode and deferral independently. |
| postgres-native-names | sdk/database/postgres_grant.blood:23 | Validate logical names before projecting writer, reader or primary keys. Native hyphens project to underscores only in keys. |
| postgres-binding | sdk/database/postgres_grant.blood:31 | Require matching app, service, process, worker and precise database operation in managed processes. Reject incomplete, ambiguous, duplicate, malformed and colliding grants. |
| postgres-mounted | sdk/database/postgres_grant.blood:66 | A mounted workload can narrow but never widen service permissions. |
| postgres-group | sdk/database/postgres_grant.blood:70 | Legacy grouped processes require a matching hosted grant. An identified service cannot borrow another member's grant. |
| postgres-rows | sdk/database/postgres_query.blood:12 | Expose each row before completion. Only valid completion and readiness publish the command count, never a failed, dropped or truncated stream. |
| postgres-release | sdk/database/postgres_pool.blood:167 | An active stream holds one slot. Only a synchronized idle session with a successful reset is reusable; early drop, disconnection or failed reset retires the session. |
| postgres-startup | sdk/database/postgres_wire.blood:170 | Require successful authentication before readiness and do not send or repeat application SQL after admission failure. |
| postgres-cardinality | sdk/database/postgres_query.blood:100 | Preserve no-row, single-row, excess-row and PostgreSQL failure outcomes through both cardinality APIs. |
| postgres-execution | sdk/database/postgres_query.blood:122 | Both execution methods discard result rows, returning the server count or the error without replay. |
| postgres-reader | sdk/database/postgres_pool.blood:124 | Require exactly one valid recovery flag and a primary when requested, or discard without dispatching application SQL. |
| postgres-atomic | sdk/database/postgres_transaction.blood:52 | A failed, unfinished, abandoned or revoked transaction must not commit staged rows; only a completed and authorized commit can publish both writes. |
