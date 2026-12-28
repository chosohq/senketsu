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

| Rule | Source | Guarantee |
| --- | --- | --- |
| signups-declaration | sdk/pubsub/declaration.blood:54 | Distinguish topic names, channel names and malformed declarations. |
| signups-journal | sdk/pubsub/journal.blood:18 | One service-test scope intercepts typed calls in publication order, preserves content type and isolates the next scope. |
| signups-retry | sdk/pubsub/journal.blood:37 | An error leaves the same message pending at the next attempt; successful delivery advances only that channel. |
| signups-reentry | sdk/pubsub/journal.blood:41 | Recursive delivery cannot run the same channel while a handler is still processing its head. |
| signups-attributes | sdk/pubsub/declaration.blood:70 | Reject reserved context injection before delivering; preserve application content type overrides. |
| signups-assignment | sdk/pubsub/binding.blood:83 | A subscriber requires an exact service, topic and subscription match, never a publisher-only assignment. |
| signups-local | sdk/pubsub/binding.blood:54 | Only loopback endpoints with a real port and consistent service, instance and system assignments are accepted. |
| signups-instance | sdk/pubsub/binding.blood:73 | Explicit instance names qualify both physical resources without affecting unsuffixed system and run bindings. |
| signups-budget | sdk/pubsub/binding.blood:16 | Preserve 100 attempts including first, positive concurrency, valid retention, deadline and ordered backoff bounds. |
| signups-backoff | sdk/pubsub/binding.blood:25 | Double from the first failure, cap at the configured maximum and one-hour NSQ delay. |
| signups-body | sdk/pubsub/wire.blood:39 | JSON data round-trips byte for byte, binary and whitespace use base64; distinguish missing or malformed bodies from non-envelope messages. |
| signups-size | sdk/pubsub/wire.blood:35 | Reject the complete encoded envelope above ten MiB, not the bare user payload. |
| signups-scope | sdk/pubsub/wire.blood:82 | Recover only valid request-context test IDs and withhold internal context fields from delivered attributes. |
| signups-description | sdk/pubsub/wire.blood:90 | The broker sees decoded byte count, publisher identity and scope, independent of its wire counter. |
| signups-consent | cli/pubsub/daemon/state.blood:62 | The private operator needs a current matching checkout grant and a non-preview local profile; ordinary publication does not. |
| signups-selection | cli/pubsub/daemon/operator.blood:77 | Unknown IDs and invalid, unconfirmed or ambiguous selectors cannot change the queue. |
| signups-namespaces | cli/pubsub/daemon/state.blood:27 | Use a different store for each checkout, app and namespace, and a single owner for a given store. |
| signups-link | cli/pubsub/daemon/plan.blood:62 | The launcher validates a complete source graph, entry, handler, both grants and shared policy before starting a service. |
| signups-lifetime | cli/pubsub/daemon/session.blood:97 | The listener is active before publish or cold wake, survives callback drain and closes before the store owner is released. |
| signups-handler | sdk/pubsub/subscriber.blood:21 | Decode or handler failure is a retry, never an early finish, and a lost lease never sends a resolution. |
| signups-drain | sdk/pubsub/subscriber.blood:138 | Stop admission while draining active callbacks, and abandon pulled but unstarted work without charging an attempt. |
| signups-recovery | cli/pubsub/daemon/session.blood:71 | Preserve durable FIN, interrupt unfinished work on reopen and resume waiting messages even when starting cold. |
| signups-fin | sdk/pubsub/subscriber.blood:50 | A written FIN is not the broker's persisted acknowledgment. A crash can still return that message to the queue. |
| signups-observe | sdk/pubsub/local.blood:17 | Structural metadata requires opt-in and never reveals payload, raw attributes or an invalid trace identifier. |
| signups-test-mode | cli/pubsub/daemon/test_sessions.blood:211 | A service journal, explicit in-memory instance and isolated disk system session have distinct lifetime and data ownership. |
| signups-settlement | cli/pubsub/daemon/test_sessions.blood:67 | Test-id attribution excludes unrelated work; global settlement includes each pending scope, with a fresh quiet interval after activity. |
| signups-stuck | cli/pubsub/daemon/test_sessions.blood:82 | After two seconds, fail still-pending work for a failed service without a consumer or active handler instead of waiting the full test timeout. |
