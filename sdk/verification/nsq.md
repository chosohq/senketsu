# Embedded NSQ: modeling assumptions and limits

The wire cases call the Blood codecs over representative names, counters, command prefixes, sizes, commands, negotiation options and heartbeat ticks. Filtering crosses missing, empty and matching attributes with valid and invalid source and provider limits. The store cases run the real manager on a fresh native memory SQLite database, with a deterministic clock, at most two channels, three messages and two scopes. They do not substitute any application database or web service.

The protocol graph abstracts a single delivery, two consumers, one ready slot each, one deadline, one renewal, a two-attempt budget, one durable attempt in progress and a queued discard. Operations can recur indefinitely; the saved state distinguishes outcomes even when an interruption gives the same next attempt number. The write graph models one private owner and a single atomic store transaction, including reply loss and restart. Time, locks, socket writes and atomic commit are abstract events, not proofs of OS, TCP, SQLite, elapsed time, the compiler, user code, fairness, unbounded queues, crash durability or exactly-once effects. Real subprocess, network and recovery checks are separate.

| Rule | Source | Obligation |
| --- | --- | --- |
| nsq-names | sdk/internal/nsq/identity.blood:9 | V2 topic and channel names count the optional suffix in the 64-byte budget and require a base name. |
| nsq-identity | sdk/internal/nsq/identity.blood:19 | Positive broker sequences round trip as sixteen hex digits; invalid, zero or out-of-range IDs cannot select receipts. |
| nsq-loopback | sdk/internal/nsq/client/wire.blood:17 | Only one bare IPv4 loopback endpoint with a usable port is accepted. |
| nsq-framing | sdk/internal/nsq/server/codec.blood:51 | A partial binary command cannot consume the next command; invalid lines and over-budget frames are fatal. |
| nsq-batch | sdk/internal/nsq/server/codec.blood:76 | Inconsistent batch count or truncated member cannot publish a prefix. |
| nsq-rdy | sdk/internal/nsq/server/codec.blood:40 | RDY is clamped to 0–2500; malformed counts cannot silently activate delivery. |
| nsq-subscribe | sdk/internal/nsq/server/session.blood:56 | Consumer commands require SUB, repeated SUB is refused, AUTH is unavailable. |
| nsq-heartbeat | sdk/internal/nsq/server/session.blood:52 | Disabled or premature heartbeats are suppressed, with defaults for short intervals. |
| nsq-negotiation | sdk/internal/nsq/server/session.blood:35 | IDENTIFY rejects malformed inputs and clamps positive timeouts without enabling unsupported features. |
| nsq-filter | sdk/internal/nsq/filter/filter.blood:18 | Attribute matches distinguish absence, empty values, identity, prefix and negation. |
| nsq-filter-admission | sdk/internal/nsq/filter/filter.blood:13 | Portable filter compilation rejects malformed, reserved and provider-incompatible expressions. |
| nsq-fanout | sdk/internal/nsq/topics.blood:138 | Only matching channels present at publication get a delivery; late registration cannot backfill. |
| nsq-no-dedup | sdk/internal/nsq/history.blood:3 | Reusing a publisher key does not coalesce publications and latest-key lookup does not replace direct wire-ID lookup. |
| nsq-reconfigure | sdk/internal/nsq/topics.blood:47 | Narrowing the subscription removes excluded waiting and deferred deliveries; invalid replacement preserves the old policy. |
| nsq-pause | sdk/internal/nsq/control.blood:12 | Topic and channel pause bits gate work independently but never inhibit publication. |
| nsq-pending | sdk/internal/nsq/inspection.blood:76 | Scoped outstanding work excludes unrelated tests, completed and paused work, while a global view includes all scopes. |
| nsq-queue | sdk/internal/nsq/inspection.blood:111 | State, ID and scope selection precede offset and limit; total describes all matching items. |
| nsq-history | sdk/internal/nsq/history.blood:63 | History is newest-first with exclusive sequence cursor and topic/channel scope. |
| nsq-discard | sdk/internal/nsq/control.blood:76 | Targeted discard is atomic and does not affect an unrelated channel or unknown selector. |
| nsq-release | sdk/internal/nsq/control.blood:87 | Only selected held states can return, never unselected or already waiting work. |
| nsq-expiry | sdk/internal/nsq/queue.blood:153 | Retention is measured from original publication, even across pause and deferred delivery. |
| nsq-collection | sdk/internal/nsq/cleanup.blood:11 | Purge and history bounds cannot delete a publication with unfinished work. |
| nsq-attempt-outcome | sdk/internal/nsq/queue.blood:99 | Recorded outcomes determine retry, deadline, terminal and tombstone precedence without billing an interruption. |
| nsq-credit | sdk/internal/nsq/attempts.blood:35 | Paused, occupied and zero-credit consumers cannot claim. |
| nsq-receipt | sdk/internal/nsq/attempts.blood:86 | Only a live owning session may write FIN, REQ or TOUCH. |
| nsq-interruption | sdk/internal/nsq/queue.blood:136 | Disconnect and cold recovery preserve the message and repeat the interrupted attempt, not the log ordinal. |
| nsq-discard-flight | sdk/internal/nsq/queue.blood:124 | Discard does not preempt a live attempt; its end always removes the delivery. |
| nsq-retry | sdk/internal/nsq/queue.blood:144 | REQ and timeout spend budget, delayed work cannot run early, release resets the exhausted budget. |
| nsq-transaction | sdk/internal/nsq/store.blood:90 | Only a committed publication can receive OK; failure or restart cannot expose a partial write. |
| nsq-ambiguity | sdk/internal/nsq/client/producer.blood:56 | Losing OK can leave a stored publication and a subsequent duplicate, never a false success for an uncommitted send. |
| nsq-ownership | sdk/internal/nsq/store.blood:130 | Only a new exclusive owner recovers unfinished claims; a live management attach cannot interrupt them. |
