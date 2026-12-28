# Delivery: assumptions and limits

The scope is the local PostgreSQL broker and UTC jobs in docs/release.md:14–15. The registration race starts with two equivalent bindings or a conflicting pair. The three wire formats and two acknowledgement modes give six possible binding classes. See [broker.md](broker.md) for Protobuf, expression filters, the development journal and pause behavior.
Assume a trusted, consistent database and search path, READ COMMITTED, distinct
sequence values even after rollback, and a database clock that does not go
backwards. Workers normally use autocommit; an explicit transaction can hold a
lock and then commit or abort. Schema migrations and registration precede normal
traffic. A heartbeat uses a dedicated connection to that same database.

The checks exercise SDK validators, wire codecs, context fields, scheduling,
polling and dispatch directly. Input graphs cross representative classes and
boundary values; the interval graph checks each whole minute through 1441.
PostgreSQL effects are abstract row changes, transaction visibility, locks,
sequence allocation and clock advances, not execution of SQL. Delay, handler
results, crashes and lost responses are environment actions.

- Publication uses two initial subscriptions and a possible late registrant.
  Attribute bits represent equality of each required pair plus an extra pair.
  Batches use a six-item ordering and failure pattern with projected counts and
  byte lengths for size boundaries, not 1000 concrete payloads.
- Named topics exercise the SDK against a supplied lookup layer, not discovery
  or the catalog loader. All eight constructors cross the twelve canonical
  details and malformed samples. Raw bytes and UTF-8 share one wire; a detail
  cannot establish payload schema compatibility. Ordered publish checks inspect
  the actual SDK's PostgreSQL requests with simulated replies for individual
  messages and empty or two-item batches. They do not model provider concurrency.
- Broker traces use competing keys, three attempts, live and expired deadlines
  and stale receipts. The cleanup graphs use 72 expiry positions, a live lease,
  a dead letter, an unrelated subscription and a conflicting lock. The worker
  model separates handler completion from the heartbeat join. Receipt resolution
  includes an unchanged row held through expiry. The wire check exercises the
  native ack, confirmed ack, retry and extend paths with simulated PostgreSQL
  replies for one or zero affected rows. It checks the emitted lock and clock
  predicates, not PostgreSQL's evaluation order or elapsed time.
- In-memory polling explores three ticks including repeated and earlier times.
  Durable traces distinguish not due, overdue, waiting and available; a tick
  advances to a deadline or into downtime. Three consecutive missed occurrences
  exercise claim rollback, retry, abandonment, retirement and stale completion.
  The report model follows two occurrences with changing snapshot values.

Each proof covers its entire finite graph, not the database, driver, task
scheduler, every input, clock precision or progress under load. Independent
graphs do not explore every combination of failures across subsystems.
There is no promise of exactly-once processing: a handler can commit before its
lease is resolved. The report example explicitly deduplicates by execution ID;
this is not an SDK guarantee for arbitrary effects. Cloud brokers, managed
schedulers, developer HTTP endpoints and deployment grants are separate scopes.

| Rule | Source | Safety contract |
| --- | --- | --- |
| delivery-broker-schema | sdk/broker/schema.blood:5 | Serialized, repeated broker setup preserves existing registrations, queued deliveries, sequence progress and confirmations. |
| delivery-broker-identity | sdk/broker/schema.blood:32 | Each delivery belongs to a registered topic and subscription and is unique there by message ID. |
| delivery-queue-scope | sdk/broker/dead_letters.blood:67 | Claims, replay and confirmed acknowledgements use the original topic and local name separately, even for identical subscription names and message IDs. |
| delivery-legacy-upgrade | sdk/broker/README.md:19 | Legacy topics default to JSON and ordinary acknowledgements, retaining queued bytes without retroactive expiry or a fabricated policy. |
| delivery-binding-names | sdk/broker/README.md:17 | Broker names use 1–63 lowercase ASCII letters, digits or hyphens, starting with a letter and ending alphanumeric, with internal periods allowed only in topics. |
| delivery-policy-defaults | sdk/broker/topic.blood:11 | A new subscription defaults to 100 attempts, 30-second leases, 10-second to 10-minute backoff and seven days of retention. |
| delivery-policy-bounds | sdk/broker/topic.blood:28 | Reject attempts outside 1–100, leases outside 1–86400000 ms, retention outside 1–2678400000 ms and backoff outside 0 ≤ base ≤ cap ≤ 86400000 ms. |
| delivery-register-isolation | sdk/broker/topic.blood:72 | Registration requires READ COMMITTED and serializes competing definitions for one topic until transaction end. |
| delivery-register-compatibility | sdk/broker/topic.blood:81 | Registrations on a topic cannot mix JSON, raw and Protobuf or change its confirmed acknowledgement mode. |
| delivery-register-update | sdk/broker/topic.blood:84 | Re-registering a name replaces its policy and filter without duplicating the subscription or rewriting queued rows, and plain registration clears the filter. |
| delivery-confirmed-binding | sdk/broker/encoding.blood:80 | Opting into confirmations changes only the returned binding's mode, preserved along with its wire codec by subscription construction. |
| delivery-named-identity | sdk/broker/ordered.blood:46 | A named binding asks for the requested topic, propagates lookup failure and rejects an invalid name or a different returned name or kind. |
| delivery-named-binding | sdk/broker/ordered.blood:51 | Both topic types accept exactly the declared wire and ordering with a recognized mode; their subscriptions retain the declared confirmation mode and the requested codec. |
| delivery-ordered-binding | sdk/broker/ordered.blood:23 | Ordered declarations preserve topic, subscription and codec through binding, and enabling confirmations affects only the returned binding. |
| delivery-ordered-publish | sdk/broker/ordered.blood:33 | Single ordered sends require a valid key and context before any request and forward the topic, payload, key, metadata, mode and publication outcome. |
| delivery-ordered-batch | sdk/broker/ordered.blood:39 | On an ordered topic every item must have a valid key before any send. Valid batches retain key and input order, skipping later items of a failed key only. |
| delivery-json-wire | sdk/broker/encoding.blood:13 | JSON publishes require one valid encoded value and preserve those bytes alongside the decoded value. |
| delivery-raw-wire | sdk/broker/README.md:30 | Raw and text share the exact unquoted bytes, including empty and binary payloads, but only valid UTF-8 decodes as text. |
| delivery-payload-limit | sdk/broker/README.md:94 | Each publication rejects encoded payloads over 8 MiB regardless of codec. |
| delivery-ordering-key | sdk/broker/topic.blood:102 | Explicit keys must be 1–512 bytes without NUL, while an omitted key means unordered delivery. |
| delivery-context-export | sdk/broker/context.blood:11 | Message creation copies the current trace parent and only explicitly pubsub-enabled fields, not private fields or implicit attributes. |
| delivery-context-import | sdk/fields.blood:71 | Only a named, opted-in field with a valid typed value may update the receiving context; absent fields leave it unchanged. |
| delivery-trace-parent | sdk/broker/context.blood:28 | A message trace parent must be empty or a parseable 55-byte W3C parent. |
| delivery-map-entries | sdk/broker/context.blood:18 | Filters, fields and attributes reject invalid or reserved senketsu- names and values containing NUL or exceeding 1024 bytes. |
| delivery-map-budgets | sdk/broker/context.blood:15 | Each metadata or filter map independently admits at most 64 entries and 8192 aggregate value bytes. |
| delivery-publish-binding | sdk/broker/topic.blood:163 | A publish requires a registered subscriber and fails without enqueueing if any subscription lacks policy or disagrees on wire or acknowledgement mode. |
| delivery-publish-transaction | sdk/broker/README.md:53 | A publication and application write in one transaction become visible together on commit and neither survives rollback. |
| delivery-publish-independence | sdk/broker/ack_tests.blood:127 | A separate failed publish cannot undo an already committed application write. |
| delivery-publish-id | sdk/broker/README.md:138 | Independent successful publishes receive distinct IDs even for identical confirmed events, without waiting for handler success. |
| delivery-filter | sdk/broker/README.md:66 | For map filters a subscription matches exactly when every filter entry is present and equal in attributes; zero matches still yields an ID on a registered topic. |
| delivery-fanout | sdk/broker/README.md:17 | Each matching subscription at publication gets one independent delivery with the same ID, key, bytes, context and publication time, never retroactively. |
| delivery-publisher-order | sdk/broker/README.md:62 | Publishers for the same topic and nonempty key serialize until commit or rollback without requiring another key to wait. |
| delivery-batch-preflight | sdk/broker/topic.blood:121 | Before any enqueue, reject a batch over 1000 items or 32 MiB encoded, or with any invalid key, metadata or payload. |
| delivery-batch-results | sdk/broker/README.md:96 | Batch results correspond one-to-one in input order, including empty input, and autocommit preserves earlier successes on later errors. |
| delivery-batch-skip | sdk/broker/topic.blood:138 | After an ordered failure skip only subsequent entries of that key with a configuration error; other keys and unordered items remain eligible. |
| delivery-claim-binding | sdk/broker/delivery.blood:31 | A missing or mismatched registration, policy, wire or acknowledgement mode fails claim without consuming an attempt or cleaning rows. |
| delivery-claim-selection | sdk/broker/delivery.blood:48 | A claim takes at most one ready, nonexpired, nonterminal, unlocked candidate in availability then position order. |
| delivery-consumer-order | sdk/broker/delivery.blood:50 | A pending earlier position blocks its own subscription and nonempty key through locks, backoff and live leases, not other keys or unordered messages. |
| delivery-claim-lease | sdk/broker/delivery.blood:68 | Each committed claim increments the attempt from one and reserves the delivery for its configured lease with a fresh token not reused after rollback. |
| delivery-message-envelope | sdk/broker/delivery.blood:119 | A claimed delivery exposes the stored ID, bytes, decoded value, publication milliseconds, attempt, key and metadata, with empty context for legacy nulls. |
| delivery-context-rejection | sdk/broker/delivery.blood:98 | Malformed or invalid stored context causes a codec failure and a retry with invalid-context rather than invoking a handler. |
| delivery-codec-rejection | sdk/broker/delivery.blood:109 | Inconsistent wire columns or invalid typed payloads retry as invalid-payload only on the affected subscription and never reach its handler. |
| delivery-retention-start | sdk/broker/topic.blood:170 | Each new delivery expires relative to publication using the receiving subscription's retention policy. |
| delivery-retention-cleanup | sdk/broker/delivery.blood:35 | Claim cleanup removes at most 64 expired unlocked waiting rows in expiry order, never live leases or dead letters. |
| delivery-backoff | sdk/broker/delivery.blood:64 | Retry delay doubles from the configured base per attempt up to the cap and starts at lease expiry on abandonment or release on explicit retry. |
| delivery-retry-fence | sdk/broker/delivery.blood:228 | Only a current live matching receipt can release its lease for retry, invalidating the token immediately. |
| delivery-retry-reason | sdk/broker/delivery.blood:220 | Retry stores a subscription-name-shaped reason or substitutes handler-error instead of retaining arbitrary error text. |
| delivery-attempt-limit | sdk/broker/delivery.blood:72 | The final attempt is live until resolved or expired, with failure or expiry making a dead letter rather than another claim and unblocking the key. |
| delivery-extend-fence | sdk/broker/delivery.blood:160 | Extension succeeds only on the matching unlocked live token when the deadline can advance. |
| delivery-extend-budget | sdk/broker/README.md:122 | Renewal uses the database clock, cannot pass the later of one hour from claim or the original deadline, and preserves retry delay and final-attempt expiry. |
| delivery-resolution-lock | sdk/broker/delivery.blood:169 | Ordinary and confirmed ack and retry require a matching row still live on the database clock after locking it. Extension checks the locked deadline without waiting for a busy row. |
| delivery-ack-fence | sdk/broker/delivery.blood:209 | Ordinary acknowledgement removes only the matching live delivery once, rejecting expired, replaced, rolled-back and resolved tokens. |
| delivery-confirmation-atomicity | sdk/broker/delivery.blood:186 | A confirmed acknowledgement deletes the live delivery and stores its token without body or context atomically, undoing both on failure or rollback. |
| delivery-confirmation-retry | sdk/broker/README.md:140 | After a lost acknowledgement response only the accepted token for that topic, subscription and message confirms again within 24 hours. |
| delivery-confirmation-cleanup | sdk/broker/delivery.blood:192 | Confirmed acknowledgement prunes at most 64 expired unlocked receipts, oldest expiry first. |
| delivery-handler-result | sdk/broker/delivery.blood:243 | A delivery call handles at most one claim, returning Idle without work and Acked or Stale according to the fenced acknowledgement after success. |
| delivery-handler-failure | sdk/broker/delivery.blood:245 | A failing handler attempts a handler-error retry instead of acknowledgement and propagates its original error even if retry fails. |
| delivery-heartbeat-connections | sdk/broker/heartbeat.blood:30 | Automatic renewal refuses to claim unless the worker and dedicated heartbeat connections are open and idle. |
| delivery-heartbeat-lifetime | sdk/broker/heartbeat.blood:18 | Heartbeats renew short leases at intervals of at least 1 ms near a third of the lease, stop on renewal failure or handler completion, and join before final resolution. |
| delivery-dead-list | sdk/broker/dead_letters.blood:17 | Listing rejects limits above 1000 and returns only due dead-letter metadata for that subscription, newest death then highest ID first, without payload or context. |
| delivery-replay-gate | sdk/broker/dead_letters.blood:43 | Only an existing terminal letter under the matching subscription, policy, wire, mode and current filter can be replayed once before another death. A discard does not count as a replay. |
| delivery-replay-tail | sdk/broker/dead_letters.blood:85 | Replay joins the key's tail with fresh retention and attempts, clearing failure and lease state while preserving message identity, original time, bytes, key and context. |
| delivery-job-name | sdk/jobs/cron.blood:31 | Job names must start with a lowercase ASCII letter and contain only lowercase letters, digits and hyphens. |
| delivery-job-path | sdk/jobs/cron.blood:85 | Job paths must begin with a slash and contain no ASCII spaces, controls or DEL. |
| delivery-job-interval | sdk/jobs/cron.blood:65 | Interval schedules accept only whole hours and minutes totaling a positive divisor of 1440 minutes, with a nearest legal divisor reported for invalid durations. |
| delivery-job-cron | sdk/jobs/cron.blood:90 | Schedules are limited to 1024 bytes and cron requires five valid UTC fields with Sunday 0 rather than weekday 7. |
| delivery-job-next | sdk/jobs/README.md:38 | The next occurrence is strictly after the supplied instant on the UTC midnight interval grid or the next matching cron minute, never wrapping on overflow. |
| delivery-job-unique | sdk/jobs/cron.blood:186 | Runner initialization rejects invalid declarations and duplicate names even for disabled local jobs. |
| delivery-job-local | sdk/jobs/README.md:40 | Local scheduling includes only jobs explicitly enabled for local execution; hosted scheduling includes all valid jobs. |
| delivery-job-coalesce | sdk/jobs/cron.blood:200 | A late in-memory poll emits each due job once using its earliest pending time and advances beyond the poll, preventing duplicate or early firing on repeated or earlier ticks. |
| delivery-job-manual | sdk/jobs/cron.blood:143 | Manual runs require a valid job and a nonempty printable ASCII ID without spaces, preserving that ID and manual trigger independently of scheduling and cursor state. |
| delivery-job-identity | sdk/jobs/cron.blood:133 | Scheduled runs identify the occurrence by job name and UTC due nanoseconds, independent of handler path, retry or restart. |
| delivery-job-dispatch | sdk/jobs/README.md:42 | Dispatch tries at most three times starting at one with unchanged identity, path and trigger, waiting 100 then 200 ms and stopping at first success. |
| delivery-durable-enable | sdk/jobs/durable.blood:17 | Durable schedules validate declarations and the 63-byte name bound before enforcing local opt-in. |
| delivery-durable-schema | sdk/jobs/durable.blood:25 | Repeated schema setup preserves a single cursor per name with minute-aligned due time and durable attempt count from zero to three. |
| delivery-durable-register | sdk/jobs/durable.blood:52 | A new durable cursor starts at the first occurrence strictly after the sampled database registration clock. |
| delivery-durable-restart | sdk/jobs/DURABILITY.md:13 | Repeat registration preserves cursor, failures, backoff and live lease, rejecting changed schedule text under an existing name. |
| delivery-durable-claim | sdk/jobs/durable.blood:70 | A poll can claim only its registered name and schedule, at most the earliest unfinished occurrence, when both due and available and not locked. |
| delivery-durable-lease | sdk/jobs/DURABILITY.md:32 | Each durable claim reserves the occurrence for 90 seconds with a distinct token, including across rollback and replica takeover. |
| delivery-durable-finish | sdk/jobs/durable.blood:103 | Completion or retry changes the cursor only for its matching unlocked name, due time and unexpired current token, at most once. |
| delivery-durable-retry | sdk/jobs/durable.blood:109 | Negative completion of durable attempts one and two releases the lease but preserves the occurrence and delays availability by 5 and 10 seconds respectively. |
| delivery-durable-crash | sdk/jobs/durable.blood:92 | A crash counts against the three-lease handler budget and an expired third claim is retired by a poll without a fourth handler invocation. |
| delivery-durable-recovery | sdk/jobs/DURABILITY.md:31 | Success or terminal failure clears the lease and attempts and advances one occurrence from the scheduled due time, not from wall time, so downtime does not skip dates. |
| delivery-durable-failures | sdk/jobs/durable.blood:114 | Only terminal failure increments the failure count and records the failed due time, exactly once per failed occurrence. |
| delivery-report-replay | examples/storefront/schedule.blood:41 | With the storefront's unique execution ID insert, replay after a committed report and lost completion cannot duplicate or overwrite the report. |
