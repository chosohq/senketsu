# Native JSON Pub/Sub

The partitions check the SDK's typed publish, registration selection,
per-test journal, provider envelope and retry decisions. The service cases
use an actual isolated journal. The transport models assume the broker's
documented response and durable history boundaries; neither a handler return
nor a socket write proves a persisted acknowledgment. They do not exhaust
network, scheduling, SQL, clocks, identifier collisions or arbitrary payloads.
The session protocol tracks one publication, one channel and one owner at a
time. Its distinct FIN-write and broker-ACK steps allow a crash between them.
Operator, startup and settlement decision tables abstract the CLI over the
listed combinations, not all argument strings or operating-system behavior.
The separate native operator and selected-app tests exercise real commands,
processes, streams, envelopes and reopened store records.

Service-test delivery follows [Encore's per-call guard](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/src/pubsub.rs#L1311-L1355)
and [journal cursor](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/test_scope.rs#L860-L910).
The limit model runs the SDK on preloaded and handler-extended journals of
9,999, 10,000 and 10,001 messages. The resume model checks a queued tail
after exhaustion, with and without a subsequent handler failure, and a
failure on the last permitted callback. These finite cases do not model
unbounded recursion, concurrent callers, filters or Request Context.
The Rust core expects settlement before asking again but can return an
unsettled head twice. Senketsu rejects same-channel reentry while busy.

Workspace transitions model two competing starts, two clients, one service,
two successive Run generations, one retained broker, and one paused or
eligible publication. They distinguish demand from pins, idle expiry from
an explicit close, and graceful shutdown from owner loss. Decision partitions
cover peer and checkout identity, explicit, remembered and fallback ports,
publisher assignment, caller environment and scope selection. A successful
attachment or bind is an input, not a proof of Linux locks, socket buffering,
the compiler, HTTP, signal timing, or eventual delivery. The installed
`signupcheck.main` exercises those boundaries with real processes.

| Rule | Source | Guarantee |
| --- | --- | --- |
| signups-declaration | sdk/pubsub/declaration.blood:97 | Distinguish topic names, channel names and malformed declarations. |
| signups-journal | sdk/pubsub/journal.blood:63 | One service-test scope intercepts typed calls in publication order, preserves content type and isolates the next scope. |
| signups-retry | sdk/pubsub/journal.blood:128 | An error leaves the same message pending at the next attempt; successful delivery advances only that channel. |
| signups-reentry | sdk/pubsub/journal.blood:104 | Recursive delivery cannot run the same channel while a handler is still processing its head. |
| signups-delivery-limit | sdk/pubsub/journal.blood:113 | Handle up to 10,000 matches per call, including matching same-topic publications by the handler. Return ResourceExhausted only if another match remains, before invoking it. |
| signups-delivery-resume | sdk/pubsub/journal.blood:159 | A later call has a fresh budget and starts at the untouched head on attempt one. Only actual failures increase the attempt, and the first handler error wins. |
| signups-attributes | sdk/pubsub/declaration.blood:119 | Reject reserved context injection before delivering; preserve application content type overrides. |
| signups-assignment | sdk/pubsub/binding.blood:164 | A subscriber requires an exact service, topic and subscription match, never a publisher-only assignment. |
| signups-local | sdk/pubsub/binding.blood:72 | Only loopback endpoints with a real port and consistent service, instance and system assignments are accepted. |
| signups-instance | sdk/pubsub/binding.blood:154 | Explicit instance names qualify both physical resources without affecting unsuffixed system and run bindings. |
| signups-budget | sdk/pubsub/binding.blood:16 | Preserve 100 attempts including first, positive concurrency, valid retention, deadline and ordered backoff bounds. |
| signups-backoff | sdk/pubsub/binding.blood:25 | Double from the first failure, cap at the configured maximum and one-hour NSQ delay. |
| signups-body | sdk/pubsub/wire.blood:39 | JSON data round-trips byte for byte, binary and whitespace use base64; distinguish missing or malformed bodies from non-envelope messages. |
| signups-size | sdk/pubsub/wire.blood:35 | Reject the complete encoded envelope above ten MiB, not the bare user payload. |
| signups-scope | sdk/pubsub/wire.blood:82 | Recover only valid request-context test IDs and withhold internal context fields from delivered attributes. |
| signups-description | sdk/pubsub/wire.blood:90 | The broker sees decoded byte count, publisher identity and scope, independent of its wire counter. |
| signups-consent | cli/pubsub/daemon/state.blood:78 | The private operator needs a current matching checkout grant and a non-preview local profile; ordinary publication does not. |
| signups-selection | cli/pubsub/daemon/operator.blood:79 | Unknown IDs and invalid, unconfirmed or ambiguous selectors cannot change the queue. |
| signups-namespaces | cli/pubsub/daemon/state.blood:38 | Use a different store for each checkout, app and namespace, and a single owner for a given store. |
| signups-link | cli/pubsub/daemon/plan.blood:167 | The launcher validates a complete source graph, entries, handler, independently attributed grants and shared policy before starting a service. |
| signups-lifetime | cli/pubsub/daemon/session.blood:467 | The listener is active before publish or cold wake, survives callback drain and closes before the store owner is released. |
| signups-handler | sdk/pubsub/subscriber.blood:21 | Decode or handler failure is a retry, never an early finish, and a lost lease never sends a resolution. |
| signups-drain | sdk/pubsub/subscriber.blood:235 | Stop admission while draining active callbacks, and abandon pulled but unstarted work without charging an attempt. |
| signups-recovery | cli/pubsub/daemon/units.blood:240 | Preserve durable FIN, interrupt unfinished work on reopen and resume waiting messages even when starting cold. |
| signups-fin | sdk/pubsub/subscriber.blood:50 | A written FIN is not the broker's persisted acknowledgment. A crash can still return that message to the queue. |
| signups-observe | sdk/pubsub/local.blood:19 | Structural metadata requires opt-in and never reveals payload, raw attributes or an invalid trace identifier. |
| signups-test-mode | cli/pubsub/daemon/test_sessions.blood:268 | A service journal, explicit in-memory instance and isolated disk system session have distinct lifetime and data ownership. |
| signups-settlement | cli/pubsub/daemon/test_sessions.blood:83 | Test-id attribution excludes unrelated work; global settlement includes each pending scope, with a fresh quiet interval after activity. |
| signups-stuck | cli/pubsub/daemon/test_sessions.blood:99 | After two seconds, fail still-pending work for a failed service without a consumer or active handler instead of waiting the full test timeout. |
| signups-owner | cli/pubsub/daemon/workspace.blood:185 | Competing starts rendezvous on one owner; a dead owner and stale socket cannot keep a run alive. |
| signups-detach | cli/pubsub/daemon/session.blood:172 | Client loss retains both session listeners and drops only that client's keep-up. |
| signups-pins | cli/pubsub/daemon/session.blood:159 | Preserve a shared service until the last pin leaves; unpinned demand does not pin it. |
| signups-demand | cli/pubsub/daemon/session.blood:370 | An open cold service can wake for its own unpaused backlog or direct HTTP request, never merely for a paused queue. |
| signups-idle | cli/pubsub/daemon/session.blood:389 | Reap quiet unpinned services but not work in flight; expire only a run without clients or running service. |
| signups-replace | cli/pubsub/daemon/session.blood:324 | Replacement ends the old clients and listeners before admitting the new generation without erasing the namespace. |
| signups-offline | cli/pubsub/daemon/workspace.blood:18 | Stop leaves the store available for authorized offline operations without starting a service or binding an app port. |
| signups-guard | cli/pubsub/daemon/guard.blood:51 | A lost owner ends the guard's subscriber; a service failure cannot close the workspace or charge an interrupted attempt. |
| signups-control | cli/pubsub/daemon/control.blood:64 | A socket alone is not authority: require a current owner, same user and matching workspace executable. |
| signups-port | cli/pubsub/daemon/port.blood:3 | Opening prefers an explicit port, then a free remembered one, then the first available default candidate. Conflicting attach never relocates a live port. |
| signups-choice | cli/pubsub/daemon/session.blood:326 | Existing-only attach and stale stop cannot open or replace; catalog or namespace mismatch cannot join the active Pub/Sub service. |
| signups-exec | cli/pubsub/daemon/process.blood:15 | Typed exec opens or joins, receives only a publisher assignment and detaches without pinning. |
| signups-environment | cli/pubsub/daemon/session.blood:212 | Cold demand adopts a supplied caller environment or the daemon fallback. A warm service retains its snapshot and does not give values to other clients. |
| signups-app-port | cli/pubsub/daemon/port.blood:46 | Route by service host or stripped path only, never waking a different service or allowing management through the app port. |
| signups-caller | cli/pubsub/daemon/workspace.blood:95 | Only an unpinned, grant-free service caller of the same workspace may join independent of an unrelated topic change. |
| signups-generation | cli/pubsub/daemon/port.blood:80 | A bound request must name the serving generation even if its port has been recycled. |
