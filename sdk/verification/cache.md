# Redis and isolated fixtures

## Modeling assumptions and limits

The boundary is the Blood SDK in sdk/jobs/cache* and sdk/testing (docs/release.md:11 and docs/release.md:15). Rules describe SDK decisions, wire commands, replies and effects, not Redis internals or the CLI's Docker lifecycle. Methods sharing a single safety obligation, such as namespacing all multi-key stores, share a rule. Command selection, decoding and rejection are distinct obligations.

Assume Redis 7 command semantics, ordered RESP replies, atomic execution of a single operation or EXEC, and conflict detection only on watched physical keys. Network effects can fail, including after commit. Prefixes prevent accidental collisions, not unauthorized access. The caller watches every dependency, keeps callback side effects replay-safe, and bounds data and collection sizes. Finite keys, values, command sequences and failure classes cannot establish arbitrary-length protocol, numeric, TLS or server correctness.

Fixtures assume trusted tests, disposable services, fresh random IDs and private temporary directories. SQL, filesystem, clock and worker effects are modeled as resource ownership, snapshots of outstanding work and ordered state changes. The caller explicitly propagates scopes, joins tasks and releases handles before close. A test ID is not authentication; a sampled quiet interval cannot guarantee success, eventual progress or the absence of unobserved, future or detached work.

## What the models check

- Configuration, raw command and decoding partitions exercise SDK functions. A deterministic in-memory socket pair supplies Redis replies. The peer compares the bytes produced by the SDK with independently framed requests. For atomic operations, the two state bits describe relevant facts at execution (such as source and destination presence); a competitor can change either between invocation and execution. The proof checks the choice of command, its arguments and the interpretation of the reply, relying on Redis for the actual mutation. This does not execute a Redis server, implement geospatial or estimator math, or test every command alias.
- Batch histories cross three slots, including local refusals, server arity errors and WRONGTYPE. For `pipeline_exec`, compare the first rejection or all indexed server failures, the complete namespaced transcript and a follow-up PING. A separate three-command exchange cuts the reply stream at each command boundary. These transcripts check request order and absence of MULTI, not TCP packet counts or scheduler interleavings.
- WATCH histories check callback count, return value, emitted transcript and connection retirement. The limit graph includes every possible conflict count through 64; other WATCH graphs use zero to two conflicts with a changed value or a separate guard. A dropped EXEC reply leaves commit status unknown, so the safety condition is no duplicate command. Pool graphs use one slot, a competing borrower, dial failure and both lease release orders. The stale probe's fresh read can fail; the model checks that it is attempted once.
- Fixture models call the SDK's settings, cache, envelope, peer resolution, attachment, decoding, route mounting, trace and recorded-topic operations. Recorded histories include two subscriptions, failures and recursive publication, with a separate drain model crossing the real 10000-item limit. The load graph runs the owner methods with a simulated PostgreSQL handshake. The fixture router models layer wiring around the production scope and context operations; it is not a network listener.
- Resource creation, fixed environment construction, cursor cleanup and deferred teardown are effect models, not executions of SQL or SCAN. They retain a pre-existing owner, an optional neighbor, failure points and mixed pages. Tracking and settlement model two requests, a separate scope, one delivery with two allowed attempts, a stop signal and time partitions before and at the deadline.
- Settlement calls the production decision and polling loop with monotonic test times, including sub-millisecond boundaries and work arriving on a poll. Simulated PostgreSQL replies check query predicates and snapshot decoding, not SQL execution. Paused and expired work use the local broker's statement-time semantics. These checks do not prove the clock, broker internals, database behavior or visibility between polls. See the [disposable integration tests](../testing/system_tests.blood).

| Rule | Source | Safety contract |
| --- | --- | --- |
| cache-name | sdk/jobs/README.md:3 | Only a lowercase ASCII letter followed by lowercase letters, digits or hyphens is a valid cache name. |
| cache-binding | sdk/jobs/cache_tests.blood:9 | Resolve only the named uppercase, hyphen-to-underscore cache variable and distinguish missing from invalid configuration without exposing its value. |
| cache-provider | sdk/jobs/cache.blood:66 | Reject invalid security settings and in external mode accept only canonical passwordless redis://127.0.0.1:PORT/0 on an unprivileged port. |
| cache-timeouts | sdk/jobs/cache.blood:75 | Supply a five-second default for each unset read or write timeout without overriding an explicit positive timeout. |
| cache-error-classes | sdk/jobs/cache.blood:36 | Map Redis authentication, wrong type, aborted execution, ordinary server, timeout, closed and connection failures to distinct value-free SDK errors, never misses. |
| cache-namespace | sdk/jobs/REDIS.md:3 | Direct and pooled commands, including WATCH, address only senketsu:NAME:KEY even for physical-looking logical keys, never another cache or an unprefixed alias. |
| cache-allowlist | sdk/jobs/REDIS.md:57 | All raw command entry points refuse unlisted, blocking, administrative, discovery, scripting and session commands, allowing only the exact ID form of CLIENT. |
| cache-key-layout | sdk/jobs/cache_commands.blood:37 | Refuse missing required key positions, incomplete alternating pairs, short BITOP and sorted stores without an exact positive source count or with trailing options. |
| cache-key-translation | sdk/jobs/cache_commands.blood:43 | Scope every source and destination exactly once per logical argument while preserving command, fields, values, counts, operators and argument boundaries. |
| cache-pool-admission | sdk/jobs/cache_tests.blood:51 | Reject zero capacity, dial lazily, and immediately refuse a concurrent acquisition when all slots are reserved or leased. |
| cache-pool-reservation | sdk/jobs/cache_pool.blood:58 | A failed dial releases its reserved slot without publishing a lease or idle connection. |
| cache-pool-reuse | sdk/jobs/cache_pool.blood:74 | Only healthy released connections can be reused, with occupancy, reuse and rejection statistics reflecting actual acquisition outcomes. |
| cache-pool-lifetime | sdk/jobs/cache_tests.blood:86 | Closing the pool preserves outstanding leases and the last owner closes all remaining idle sockets. |
| cache-probe | sdk/jobs/cache_pool.blood:33 | A successful GET including a miss is healthy; only a stale connection or closed GET permits one fresh read after retiring the lease. |
| cache-closed | sdk/jobs/cache.blood:101 | Poisoned or transport-closed connections reject further commands without sending bytes. |
| cache-no-replay | sdk/jobs/README.md:21 | A failed or ambiguous write, including interrupted EXEC, must not trigger automatic replay. |
| cache-variadic | sdk/jobs/REDIS.md:38 | Typed variadic commands reject empty input slices before issuing or queuing the operation. |
| cache-finite | sdk/jobs/cache_sorted_sets.blood:48 | Reject nonfinite counter deltas, write scores and coordinates before sending or queuing any part of the affected operation. |
| cache-reply-shape | sdk/jobs/cache_values.blood:20 | Reject malformed typed replies rather than coercing invalid booleans, negative sizes, bad pairs, non-OK acknowledgments or wrong cardinalities. |
| cache-misses | sdk/jobs/REDIS.md:38 | Preserve null versus empty string and the positions of duplicates and misses in multi-reads, including non-string MGET misses. |
| cache-json | sdk/jobs/cache.blood:173 | JSON reads preserve misses, decode present values and fail with InvalidJson on malformed or incompatible data. |
| cache-conditional-write | sdk/jobs/cache.blood:128 | Apply the requested presence condition and expiry in one SET, report whether it wrote and preserve both value and TTL on a rejected condition. |
| cache-expiry-options | sdk/jobs/REDIS.md:29 | Preserve or clear TTL as selected, distinguish seconds from milliseconds, reject zero explicit durations and treat zero convenience SET TTL as persistent. |
| cache-expiry-state | sdk/jobs/cache_typed_tests.blood:8 | TTL reads distinguish absent, persistent and expiring keys; nonpositive relative expiry deletes, absolute expiry uses Unix seconds, and persistence never creates a key. |
| cache-read-change | sdk/jobs/REDIS.md:28 | GETDEL and GETEX return the prior value and apply the deletion or requested expiry without an intervening operation or creating a missing key. |
| cache-counters | sdk/jobs/REDIS.md:40 | Counter changes are single signed or floating operations preserving existing TTL and adding none; invalid contents or overflow surface as server errors. |
| cache-multi-write | sdk/jobs/cache_typed_tests.blood:46 | Send all key-value pairs together and apply MSETNX to none of them if any key exists. |
| cache-key-transfer | sdk/jobs/cache_typed_tests.blood:54 | RENAME moves the source, RENAMENX and typed COPY never replace an existing destination, and COPY cannot select another database. |
| cache-byte-ranges | sdk/jobs/cache_typed_tests.blood:49 | String lengths, offsets and inclusive range replies use bytes, including slices inside a UTF-8 character. |
| cache-hash-fields | sdk/jobs/REDIS.md:30 | Preserve field-value associations, count newly added fields rather than replacements, and leave an existing field unchanged on HSETNX. |
| cache-list-order | sdk/jobs/cache_typed_tests.blood:99 | Preserve list end selection, inclusive signed indices and pop order; existing-only pushes never create a list and counted pops reject zero. |
| cache-list-move | sdk/jobs/cache_lists.blood:139 | Move one item between the specified ends atomically and return a miss without changing the destination for an empty source. |
| cache-set-membership | sdk/jobs/cache_typed_tests.blood:130 | Set changes count distinct affected members, multi-membership preserves duplicate input positions and an absent member cannot be moved. |
| cache-set-stores | sdk/jobs/cache_typed_tests.blood:135 | Difference, intersection and union stores replace only the specified destination using the ordered source list and return the resulting cardinality. |
| cache-sorted-sets | sdk/jobs/cache_typed_tests.blood:158 | Preserve score-member association, inclusive score and rank bounds, forward or reverse ordering and min or max pop selection. |
| cache-scored-replies | sdk/jobs/cache_sorted_sets.blood:10 | Decode both flat and nested scored replies in order and reject incomplete or malformed member-score pairs. |
| cache-bitmaps | sdk/jobs/REDIS.md:34 | SETBIT returns the previous bit, bit offsets differ from byte-count ranges and bit operations write only the requested destination. |
| cache-estimators | sdk/jobs/cache_typed_tests.blood:252 | HyperLogLog operations distinguish elements from source keys, report register changes or estimates and merge only into the named destination. |
| cache-geo | sdk/jobs/cache_geo.blood:37 | Preserve longitude before latitude, requested distance units, per-member position or hash misses and absent distances. |
| cache-geo-bounds | sdk/jobs/cache_geo.blood:54 | Radius searches require finite nonnegative radius and positive count, use read-only GEOSEARCH and request nearest results first. |
| cache-stream-range | sdk/jobs/cache_streams.blood:48 | Stream reads preserve direction and ID bounds and reject a supplied zero count. |
| cache-stream-write | sdk/jobs/cache_streams.blood:29 | XADD carries explicit or generated ID selection, returns the server ID and uses exact rather than approximate MAXLEN when trimming. |
| cache-stream-fields | sdk/jobs/cache_streams.blood:9 | Preserve ordered duplicate stream fields and reject malformed entries or empty field lists. |
| cache-pipeline | sdk/jobs/cache_commands.blood:70 | The compatibility pipeline sends only locally accepted commands in order and returns one result per original slot, preserving both local and server errors around successful neighbors. |
| cache-pipeline-preflight | sdk/jobs/cache_commands.blood:118 | pipeline_exec rejects the first invalid slot with its zero-based index and sends no commands from that batch. An empty batch succeeds without output. |
| cache-pipeline-exec | sdk/jobs/cache_commands.blood:124 | A valid pipeline_exec sends one ordered namespaced batch without MULTI and drains all replies. It returns ordered values or one failure containing every server error by slot, leaving the connection synchronized. |
| cache-pipeline-transport | sdk/jobs/cache_commands.blood:113 | An interrupted pipeline_exec fails as a transport error even after partial server replies, closes the connection and never replays a write. A closed connection sends nothing. |
| cache-transaction-validation | sdk/jobs/cache_transactions.blood:105 | An invalid local transaction command rejects the entire batch before MULTI or any queued write reaches Redis. |
| cache-transaction-queue | sdk/jobs/cache_transactions.blood:91 | After MULTI, any queue error or non-QUEUED reply prevents EXEC and triggers DISCARD. |
| cache-transaction-exec | sdk/jobs/cache_transactions.blood:110 | EXEC returns ordered per-command successes and errors without rolling back neighbors, and a null unwatched EXEC fails as TransactionAborted. |
| cache-watch-affinity | sdk/jobs/cache_transactions.blood:127 | WATCH requires a nonempty key set and pins immediate reads and all transaction phases to one connection while callback writes stay local. |
| cache-watch-conflict | sdk/jobs/cache_tests.blood:151 | A change to any watched physical key invalidates that attempt and forces fresh reads and a fresh queue, without committing stale work. |
| cache-watch-limit | sdk/jobs/cache_tests.blood:177 | Only conflicts are retried and the 64th consecutive conflict aborts without a 65th callback. |
| cache-watch-callback | sdk/jobs/cache_tests.blood:210 | A callback failure discards its local queue, attempts UNWATCH and propagates the original error without retrying. |
| cache-watch-result | sdk/jobs/cache_transactions.blood:143 | Return only the winning callback result after successful EXEC, otherwise report the first execution error without replaying successful neighbors. |
| cache-session-cleanup | sdk/jobs/cache_transactions.blood:76 | Failed DISCARD or UNWATCH poisons the connection so a later borrower cannot inherit uncertain session state. |
| cache-fixture-settings | sdk/testing/scope.blood:30 | Before connecting, require local runner bindings on unprivileged loopback ports with the expected disposable database, role, password shape, no SQL options, no TLS and credential-free Redis DB zero. |
| cache-fixture-create | sdk/testing/scope.blood:47 | Expose only a newly created random template0 database after migrations, broker and tracking setup; on failure attempt cleanup only of resources acquired by this scope. |
| cache-fixture-environment | sdk/testing/scope.blood:53 | The fixed fixture environment contains only the logical database URL and a private temporary bucket root, shared by copies but isolated across owners. |
| cache-fixture-redis | sdk/testing/cache.blood:6 | A fixture connection requires a valid cache name and scopes keys by both the fixture ID and cache name. |
| cache-fixture-load | sdk/testing/scope.blood:74 | Load runs at most once and only before first data access; a failed load permanently blocks data access from that owner. |
| cache-fixture-scan | sdk/testing/cache.blood:18 | Follow nonzero scan cursors including empty pages and validate every returned key against the full owner prefix before deleting any key on that page. |
| cache-fixture-close | sdk/testing/scope.blood:99 | Teardown targets only the owned Redis prefix, generated database and temporary root, still attempting deferred cleanup after a cache failure. |
| cache-fixture-publish | sdk/testing/events.blood:31 | A publication appends a stable ordered ID, payload and fields at attempt zero without triggering handlers or later mutating the recorded message. |
| cache-fixture-delivery | sdk/testing/events.blood:50 | Each subscription independently drains its unread messages serially in order, including publications added by the current handler, and reports the number drained. |
| cache-fixture-retry | sdk/testing/events.blood:59 | A handler failure stops the drain and retries only the failed item with incremented attempt, resetting attempts on success regardless of production retry policy. |
| cache-fixture-delivery-guard | sdk/testing/events.blood:48 | Reject wrong-topic and nested delivery without disturbing any cursor or the outer drain. |
| cache-fixture-delivery-limit | sdk/testing/events_tests.blood:63 | One drain handles at most 10000 items and preserves the first excess item for the next call. |
| cache-fixture-service-peer | sdk/testing/events.blood:69 | Service-test peers require a declared call edge and respond only at the exact test URL with a 501 identifying the target and path. |
| cache-fixture-system-peer | sdk/testing/system.blood:42 | System peers require a declared call edge and resolve only the supplied unprivileged loopback port, ignoring ambient service URLs. |
| cache-fixture-context | sdk/testing/system.blood:76 | Attach the selected test ID and allow fixture dispatch only for a decodable ID matching an active scope, never falling back to another scope. |
| cache-fixture-trace | sdk/testing/system.blood:61 | A matched authorized fixture route dispatches to its catalog owner with the supplied valid trace parent, returns the trace ID and records the response status. |
| cache-fixture-envelope | sdk/testing/system.blood:13 | Check envelope scope before payload decoding and reject mismatched or malformed messages before invoking a worker handler. |
| cache-fixture-worker | sdk/testing/system.blood:30 | A worker stops claiming after observing stop, passes the broker attempt to the handler and requests retry rather than acknowledgment on a false result. |
| cache-fixture-tracking | sdk/testing/system.blood:96 | Register each tracked request before invoking it and attempt deletion of only its own row on either normal or failing exit. |
| cache-fixture-settlement | sdk/testing/system.blood:124 | Each poll uses one valid snapshot of this scope's tracked requests and pending deliveries, counting queued, leased and retrying work but not dead letters. No busy or failed snapshot permits settlement. |
| cache-fixture-deadline | sdk/testing/system.blood:155 | Use a monotonic polling deadline, defaulting to 30 seconds, and report both latest counts on timeout, even if both are zero. Observe once for a zero deadline. A complete quiet interval wins on the same poll. |
| cache-fixture-quiet | sdk/testing/system.blood:151 | The first empty sample starts the window, not the start of the call. Require at least 60 ms of observed quiet without rounding up or treating clock regression as elapsed time. |
| cache-fixture-quiet-reset | sdk/testing/system.blood:148 | A sampled request or delivery, even at the quiet boundary, cancels the window. Wait 60 ms from the next empty sample, without extending the original deadline. |
| cache-fixture-sampling | sdk/testing/system.blood:165 | Sample immediately, timestamp after reading the snapshot, then sleep 10 ms between incomplete observations. A snapshot failure ends the wait without another sleep or success. |
| cache-fixture-snapshot | sdk/testing/system.blood:132 | Decode a single two-column snapshot of nonnegative counts; missing, corrupt or failed reads cannot stand in for zero work. |
| cache-fixture-paused | sdk/testing/system.blood:127 | Match each delivery to its subscription by topic and name and exclude a paused channel's work until resume. |
| cache-fixture-retention | sdk/testing/system.blood:129 | Exclude terminal dead letters and expired messages without a live lease. Count an unexpired lease, including on a final attempt, even past retention. |
