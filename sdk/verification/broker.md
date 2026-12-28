# Local broker: assumptions and limits

These extend [delivery](delivery.md) for the local PostgreSQL broker. The
Protobuf fixture is the adapter and `protoc` vector from
`sdk/broker/protobuf_tests.blood`, plus a reader that stops after one field.
The checks run the SDK codecs and parser, and use the SQL suite's simulated
connection to drive registration, batch publication, claims, trigger setup
and inspection. Scripted replies test requests, parameters and error paths;
they do not execute SQL. The expression partition interprets the emitted
paths for one attribute against missing, empty, case, list and literal-prefix
examples. It assumes PostgreSQL's JSON path semantics, not arbitrary CEL.

Row models assume trusted registrations, READ COMMITTED statement snapshots,
atomic commit, distinct sequence values and the database clock as in delivery.
They cover a filter change racing a publish to two subscriptions, competing
claims around pause commit, and two release callers for one delayed retry or
dead letter. The decision holds one registration and delivery through commit
or rollback; one competing filter change can commit before or after it.
Restart reads durable positions with one same-key successor. Attribute cases
use a missing, empty, matching or differing value, malformed shapes and
indeterminate evaluations. The check applies at release, not on later claim.
Times stand for either side of a deadline or equality. Journal pruning uses
representative IDs around two cutoffs, including gaps and locked rows. Pages
use a mixed queue and retained events, not every possible history. These are
safety checks, not proofs about PostgreSQL, arbitrary adapters, eventual
cleanup, exactly-once effects or the dashboard transport.

The concurrency decisions run the Blood builder, validator and catalog. The
source parser, catalog comparison and jq checks are represented by their
literal and value contracts, not by executing Bun or jq. The wire probe
checks admission, guard and resolution calls against simulated PostgreSQL.
The protocol explores three pollers, one or two slots, independent messages
or a same-key pair and a third key, with one competing scope (another
instance or queue). A poll can start before a rival commits. The final
check abstracts a fresh READ COMMITTED snapshot under the slot lock. One
attempt per poller includes rollback, manual or managed delivery, cancellation,
overrun, loss and repeated completion; the existing delivery models cover
later attempts. Assume distinct runtime seeds and advisory keys, a stable
session through each callback, and drained workers for policy changes.
These graphs do not prove PostgreSQL lock implementation, process uniqueness,
timing, arbitrary connection pools, or any cloud transport.

| Rule | Source | Safety contract |
| --- | --- | --- |
| broker-proto-wire | sdk/broker/encoding.blood:42 | Protobuf is distinct from JSON and raw, preserves acknowledgement mode, emits unframed bytes including the empty default and returns the original wire even when decoded fields re-encode in a different order. |
| broker-proto-consumption | sdk/broker/encoding.blood:38 | Reject malformed data and readers that leave bytes unconsumed on encode and decode. |
| broker-proto-limits | sdk/broker/encoding.blood:34 | Bound messages and retained unknown bytes at 8 MiB, with the reader's depth 100 and 1,048,576-field limits. |
| broker-proto-preflight | sdk/broker/topic.blood:146 | Validate every encoded batch item before sending any; valid publications use the Protobuf binary binding and return IDs in input order. |
| broker-proto-claim | sdk/broker/delivery.blood:119 | A corrupt Protobuf claim retries as invalid-payload under the current receipt instead of exposing a delivery, including the final attempt. |
| broker-filter-registration | sdk/broker/topic.blood:73 | Only complete attribute expressions reach registration; rejected syntax neither writes nor includes private literals in configuration errors. |
| broker-filter-keys | sdk/broker/filters.blood:67 | Selectors require non-reserved field names of 1–63 bytes; hyphens need quoted keys rather than dot notation. |
| broker-filter-literals | sdk/broker/filters.blood:48 | Single or double quoted values contain 1–1,024 UTF-8 bytes, no escapes, double quotes or controls; operators inside a literal stay bound data. |
| broker-filter-budgets | sdk/broker/filters.blood:10 | Admit at most 4,096 source bytes, 16 levels of unary or group nesting, 64 predicates and 64 bound values across lists and comparisons. |
| broker-filter-predicates | sdk/broker/filters.blood:105 | Both operand orders, presence, nonempty lists and literal prefixes test attributes only, case-sensitively; missing differs from present empty for presence and matches inequality. |
| broker-filter-precedence | sdk/broker/filters.blood:155 | Negation binds before conjunction before disjunction; grouping overrides this order and variables follow source order. Reject negation of a bare string or attribute value rather than treating it as a negated comparison. |
| broker-filter-format | sdk/broker/filters.blood:187 | Only string equality maps and well-formed attrs-v1 arrays with string variables and a definite result permit publication; a bad or incompatible subscriber blocks all recipients. |
| broker-filter-change | sdk/broker/topic.blood:102 | Plain, map and expression re-registration replace the previous filter only at commit; registration itself never rewrites existing deliveries. |
| broker-filter-fanout | sdk/broker/topic.blood:189 | One statement snapshot gives each matching subscription a copy with the same ID; no matches still returns an ID. |
| broker-publish-atomic | sdk/broker/README.md:53 | The application write, filtered copies and their publication events are invisible until commit and all disappear on rollback. |
| broker-pause-binding | sdk/broker/inspection.blood:98 | Pause and resume update only the named matching wire, mode and policy and require exactly one affected registration. |
| broker-pause-durable | sdk/broker/schema.blood:13 | Registrations start unpaused; only a committed control changes the durable flag, preserved across restart and re-registration. |
| broker-pause-claims | sdk/broker/delivery.blood:38 | A committed pause blocks new claims, not an earlier reservation or another subscription; resume restores eligibility. |
| broker-pause-leases | sdk/broker/README.md:162 | A live lease can still finish or retry during pause; neither expiration nor stale completion is undone. |
| broker-pause-retention | sdk/broker/delivery.blood:40 | Paused subscriptions still accept publishes and expire waiting work without consuming a claim. |
| broker-journal-local | sdk/broker/inspection.blood:4 | Journal installation and inspection require the local security profile; reject external and invalid profiles before SQL. Development route mounting is checked separately by ingress. |
| broker-journal-events | sdk/broker/inspection.blood:25 | Structural changes distinguish publish, claim, retry, failure, release, filter discard, acknowledgement and expiry; mere clock advances and lease renewals add no event. |
| broker-journal-metadata | sdk/broker/inspection.blood:43 | History and live entries expose only decimal string ID, state, attempt, time, encoded byte count and a trace ID from a matching parent, never body, fields, keys or reasons. |
| broker-journal-pruning | sdk/broker/inspection.blood:48 | Prune globally by the last 1,000 event IDs, allowing gaps on rollback and deferring locked rows to a later write. |
| broker-queue-request | sdk/broker/inspection.blood:158 | Reject unknown fields, malformed requests and unknown actions before SQL; page size defaults to 50 and must be 1–200. |
| broker-queue-id | sdk/broker/inspection.blood:160 | Show and release require a canonical positive signed-bigint decimal string; other operations reject nonempty IDs. |
| broker-queue-controls | sdk/broker/inspection.blood:169 | Reads work without control; pause, resume and release require control and return a fresh scoped snapshot on success. |
| broker-queue-errors | sdk/broker/inspection.blood:173 | Report failed updates or snapshot errors as 503, ineligible release as 409, and a show with no current or retained row as 404. |
| broker-queue-counts | sdk/broker/inspection.blood:111 | Live counts distinguish due failures, live leases, expiry and delay; delayed rows count as waiting and expired rows do not count. |
| broker-queue-pages | sdk/broker/inspection.blood:121 | Limit within topic and subscription: outstanding rows in position order, failures newest first, history newest event first, and show with the matching current row before its retained events. |
| broker-release-atomic | sdk/broker/dead_letters.blood:73 | Competing releases can commit only once per hold; rollback leaves both the held row and journal unchanged and permits retry. |
| broker-release-paused | docs/inspect.md:46 | Release never changes pause; a matching dead letter keeps its identity and gets a fresh attempt budget and retention at the tail. |
| broker-release-eligibility | sdk/broker/dead_letters.blood:68 | Only a due dead letter or attempted, unexpired retry still in backoff without a live lease is eligible; replay cannot wake a retry. |
| broker-release-filter | sdk/broker/dead_letters.blood:61 | Release uses the locked registration, not publication-time admission. A definite exclusion removes exactly the selected delivery without returning it to the queue. |
| broker-release-uncertain | sdk/broker/dead_letters.blood:99 | Evaluate only stored attributes using map or expression semantics; malformed shapes and indeterminate results cannot authorize requeue or deletion. |
| broker-release-retry-order | sdk/broker/dead_letters.blood:86 | A released retry keeps its position ahead of later same-key work even across restart. A released dead letter rejoins behind that work. |
| broker-release-retry-reset | sdk/broker/dead_letters.blood:89 | A woken retry is available immediately with no stale lease or failure, zero attempts and the original retention deadline, identity and publication time. |
| broker-release-outcome | sdk/broker/inspection.blood:177 | Only a confirmed change yields a release disposition in the snapshot: woken, requeued or discarded. Unknown outcomes fail closed. |
| broker-concurrency-policy | sdk/broker/topic.blood:43 | Omission keeps the legacy policy shape and selects 100. One explicit limit must be in 1–2147483647; invalid or repeated settings fail before admission. |
| broker-concurrency-catalog | sdk/catalog.blood:157 | Only subscription resources may carry an explicit in-range integer; validation and serialization preserve omission and topic-scoped permission. |
| broker-concurrency-source | bin/subscriptions.mjs:8 | Extract one integer literal, reject expressions, duplicates, zero and overflow; an omitted option is distinct from an explicit 100 in compiled-source agreement. |
| broker-concurrency-wire | sdk/broker/delivery.blood:38 | Claims supply the instance, policy and cap, require a slot and store it with the lease. An absent slot or expired claim cannot invoke the callback. |
| broker-concurrency-resolution | sdk/broker/delivery.blood:297 | The callback guard is released before resolution. Success attempts fenced acknowledgement; handler errors retry and preserve the original error. |
| broker-concurrency-unwind | sdk/broker/delivery.blood:270 | Release the receipt guard once, rolling back unfinished handler transactions or recovering the caller's savepoint first. An aborted handler or missing guard cannot signal success. |
| broker-concurrency-reservation | sdk/broker/schema.blood:85 | A slot is exclusive even across concurrent transactions that observed it free; losing or rolled-back reservations spend no attempt. |
| broker-concurrency-scope | sdk/broker/schema.blood:75 | Full capacity restricts contenders for the same instance and queue, not an independent instance, topic or subscription. |
| broker-concurrency-order | sdk/broker/delivery.blood:65 | A later same-key message cannot enter while the head is reserved, leased or still executing. Other keys may run in parallel. |
| broker-concurrency-overrun | sdk/broker/schema.blood:87 | Expiry alone cannot free an executing managed callback's place. The stale callback cannot acknowledge, including after the place is reused. |
| broker-concurrency-recovery | sdk/broker/delivery.blood:298 | Cancellation, rollback, retry, acknowledgement and expired abandonment return one place. No late completion can free a successor's place. |
