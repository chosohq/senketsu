# PostgreSQL pub/sub

Use a `pg.Conn` with a consistent, trusted `search_path` on PostgreSQL 12+. Broker operations need `std.sys.Net` and `std.sys.Poll` and fail with `pg.Error`. Run setup once at startup; both calls are idempotent.

```blood
@derive(std.Json)
pub struct OrderPlaced { pub order_id: i64 }
```

```blood
senketsu.broker_schema(mut db)?
let orders = senketsu.Topic.new<OrderPlaced>("orders.placed")
let invoices = orders.subscription("issue-invoice")
invoices.register(mut db)?
```

Register all subscriptions **before publishing**. Each matching subscription gets an independent delivery with the same message ID. There is no history for later subscribers; a publish with no subscribers fails. Names start with a lowercase ASCII letter, end with a letter or digit and allow lowercase letters, digits and hyphens (also periods for topics), up to 63 bytes.

Run `broker_schema` and **re-register every subscription** when upgrading, before starting publishers or workers. Registration takes a per-topic transaction lock at `READ COMMITTED` (the PostgreSQL default). It writes the filter and delivery policy. Use the same policy on all workers: a mismatched claim fails rather than consuming an attempt. Existing topics are JSON with default acknowledgement behavior. Old queued rows retain their payload and have no new expiry applied retroactively. Use a new topic name to change wire format or acknowledgement mode; do not mix old and new workers.

## Wire formats

| Constructor | `msg.data` | `msg.raw_data` |
| --- | --- | --- |
| `senketsu.Topic.new<T>("events")` | `T: std.Json` | Original JSON bytes, including quotes and escapes for strings |
| `senketsu.Topic.raw("packets")` | `Vec<u8>` | Exact bytes, including empty payloads, NUL and invalid UTF-8 |
| `senketsu.Topic.utf8("packets")` | `str` | Unquoted UTF-8 bytes |
| `senketsu.Topic.protobuf<T>("events")` | `T: senketsu.Protobuf` | One unframed binary Protobuf message |

`raw` and `utf8` are views of the **same** raw encoding. An invalid UTF-8 payload retries and eventually dead-letters on a text subscription, without affecting a byte subscriber. JSON, raw and Protobuf registrations cannot share a topic. Matching wire formats do not prove that two types or schemas are compatible. Raw and Protobuf bytes use a PostgreSQL `bytea` parameter, not a JSON byte array or base64 string.

### Protobuf

Add `Dep { name: "proto", source: .Blood }` to the caller's package. For [generated messages](../grpc/README.md#generate) in that package, put the adapter **outside** the generated directory. For example, using the [Book fixture](../../codegen/grpc/fixtures/protos/books.proto):

```blood
impl senketsu.Protobuf for catalog.v1.Book {
    fn write_proto(value: catalog.v1.Book, mut writer: proto.Writer) {
        value.write(mut writer)
    }
    fn read_proto(mut reader: proto.Reader, data: [u8]) -> catalog.v1.Book fails { proto.Error } {
        catalog.v1.Book.merge_reader(catalog.v1.Book {}, mut reader, data)?
    }
}
```

Use `senketsu.Topic.protobuf<catalog.v1.Book>("books")` for both publisher and subscriber. No gRPC frame, length prefix or schema ID is added. The broker decodes the encoded bytes before publishing, including during batch validation. The reader must consume the whole message. Empty bytes are valid for an all-default message. The reader caps both message and unknown-field bytes at 8 MiB, with Blood's default depth (100) and field count (1,048,576 per message). A decode failure at claim follows normal retry and dead-letter handling with reason `invalid-payload`.

The generated codec keeps unknown fields. `msg.raw_data` always holds the original input, even if re-encoding would change field order. A hand-written adapter must use the supplied reader and decide how to handle unknown fields. The broker does not check schema compatibility, generate types or change the cloud bridge.

## Publish with an application write

`publish` and `publish_ordered` use the supplied connection without committing. Put the application write and the publish in the same `db.tx` so both roll back together:

```blood
let id = db.tx { mut tx =>
    let event = save_order(mut tx)?
    orders.publish_ordered(mut tx, event, "${event.order_id}")?
}?
```

Use `orders.publish(mut db, event)?` for unordered delivery. A nonempty ordering key (up to 512 bytes) serializes publishers for that topic and key until commit. Each subscription processes its key in order, even during retries, while other keys can progress. A returned ID is not a handler result. A separate publish failure cannot undo an already committed application write.

### Filters and context

`sub.register_filtered(mut db, filter)?` sets a `Map<str, str>` equality filter. A message must contain **all** the filter entries. Other attributes are allowed; an empty filter matches everything. `register_expression` replaces that map with a checked expression. `register` clears either filter. Changes affect new publishes and [explicit release](#releasing-a-message), not ordinary claims. Registration does not rewrite the backlog. A topic with subscribers but no matches still returns a message ID. Missing context on legacy deliveries reads as empty context.

```blood
let meta = ctx.message()
meta.attributes.insert("currency", "GBP")
let id = orders.publish(mut db, event, meta)?
```

`ctx.message()` captures the current W3C trace parent and only fields declared with `pubsub: true`. It does not include the fields in traces. On receipt, pass `msg.meta.traceparent` to `RequestInfo.parent` and call `field.from_message(mut ctx, msg.meta)?` only for explicitly accepted fields. Treat these as data, not authorization. Attributes and field maps are separately capped at 64 entries, 1,024 bytes per value and 8,192 value bytes total. Attribute names use the SDK field-name rules. Metadata lives in the database and on the message, so never put secrets there.

### Checked attribute expressions

```blood
sub.register_expression(mut db,
    r#"attrs.region in ["eu-west", "eu-north"] && !attrs.kind.startsWith("test-")"#)?
```

Only `meta.attributes` is visible, never fields, trace IDs or the message body. The local broker supports this **subset**, not general CEL:

- `attrs.kind == "live"` and `attrs.kind != "draft"` (also with operands reversed), `attrs.kind in ["live", "test"]` and `attrs.kind.startsWith("test-")`. Lists must be nonempty. Comparisons are case-sensitive; prefixes are literal, not wildcard patterns.
- `has(attrs.kind)` or `"kind" in attrs` tests presence. A missing key acts like `""` in value tests: `attrs.kind != "draft"` also matches a missing `kind`. Use `has(attrs.kind) && attrs.kind != "draft"` to require it. An explicitly empty value is present.
- `!`, `&&`, `||` in descending precedence, and parentheses. Negate a condition, not a value: use `!(attrs.a == "v")`, never `!attrs.a == "v"`. No body access, numbers, regular expressions, arithmetic, arbitrary calls or attribute-to-attribute comparisons.
- Use `attrs["event-type"]` for hyphens. Keys use 1–63 lowercase ASCII letters, digits or hyphens, starting with a letter and ending with a letter or digit; `senketsu-` is reserved. Use single or double quotes for string literals, 1–1,024 UTF-8 bytes each. No escapes, double quotes, backslashes or control characters inside strings.

Blood checks the complete expression **before** registration: at most 4,096 bytes, 16 nested `!`/parentheses, 64 predicates and 64 comparison values including list entries. Invalid input returns `pg.Error.Config` without installing or clearing a filter. The compiler builds a bounded PostgreSQL JSON path from fixed operators and validated keys; comparison values are separate variables. The same statement checks bindings, evaluates the filters and enqueues the matches. Unknown filter formats fail the publish rather than sending unfiltered. Keep registration writes restricted: filter data is stored in `senketsu_subscriptions`, not encrypted. This does not translate filters to cloud providers or check their limits.

### Batch outcomes

`orders.publish_batch(mut db, items)?` accepts up to 1,000 `Publication<T>` values, each with `data`, optional `ordering_key` and optional `meta`. Empty input sends nothing. The broker validates ordering keys, contexts and encoded payloads before the first publish. An explicitly empty key is invalid. Local limits are **8 MiB per encoded payload** (including single publishes) and **32 MiB of encoded payloads per batch**.

Results preserve input order, one `Result<i64, pg.Error>` per item. After an ordered failure, remaining entries for that key receive a skipped-item configuration error. Other keys and unordered items can continue in autocommit mode. This sequential helper is neither a single round trip nor an implicit transaction. For atomicity, use `db.tx` and propagate any item failure. Otherwise inspect each result before retrying; an earlier success may already be durable.

## Worker loop

Poll on a worker connection in autocommit mode. `save_order` and `issue_invoice` are application functions. Make handlers idempotent: a crash after the effect but before acknowledgement can redeliver the same `msg.id`.

```blood
let status = invoices.deliver(mut db) { mut conn, msg =>
    issue_invoice(mut conn, msg.id, msg.data)?
}?
```

`deliver` handles at most one message. It returns `.Idle` (pause before polling again), `.Acked` or `.Stale`. A handler failure schedules a retry and propagates the original failure. If the worker disconnects, the lease expires on the database clock.

### Concurrency per instance

```blood
fn invoices() -> senketsu.Subscription<OrderPlaced> {
    orders().subscription("issue-invoice").max_concurrency(4)
}
```

Omit `max_concurrency` for **100** on the PostgreSQL broker. The [guide](https://encore.dev/docs/rs/primitives/pubsub#subscription-options) calls omission provider-specific; this is the [Rust SDK](https://encore.dev/docs/rs/runtime/pubsub#subscriptionmax_concurrency) and [v2.0.6 pull runtime](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/pubsub/mod.rs#L195-L228) default, not a promise about cloud push. Use one integer literal from 1 through 2,147,483,647. Zero is an error (`ENC0008`), not unlimited. For dynamic bindings set `sub.policy.max_concurrency = .Some(4)` before registration and polling. Replacing the entire policy also replaces that option.

Each Blood process (runtime root) has a separate limit per database queue, shared across connections and separately constructed bindings. Drive polls concurrently on dedicated connections; a limit is a ceiling, not a request to start threads or open that many connections. A full `claim` returns `.None`; `deliver` and `deliver_renewing` return `.Idle` without starting a handler. No background queue, attempt or retry timer is created for the refused work. A live manual claim also occupies a place. Acknowledgement, retry, rollback or abandonment through expiry frees it. A nonempty ordering key still runs one head at a time across workers.

Use `READ COMMITTED` and a stable, direct or session-pooled connection, **not** transaction pooling. A nonblocking transaction lock reserves a slot; a fresh snapshot checks for an existing lease before assigning it. Only occupied positions are probed before the first free one. Managed callbacks hold a session advisory lock on their receipt until they return, even after lease expiry. This prevents early resolution and overlapping recovery while the session survives, but **does not renew the lease**. Complete handler transactions before returning. Cancellation observed before a poll skips it; cancellation during a callback waits for return, releases the guard and attempts retry instead of acknowledging success. Bound I/O and discard failed connections. Session loss releases the guard, not the lease; a detached or disconnected handler's effects cannot be stopped by PostgreSQL. Keep effects idempotent.

Drain old workers before upgrading or changing policy. Run `broker_schema`, re-register and reapply [worker grants](../../deploy/isolated/grants.sql) including `UPDATE (lease_slot)` before starting the new workers. The invoker-rights helpers require normal advisory-lock and `pg_locks` access. No subscription-update, pause or replay authority is needed to consume. The instance seed and hashed slot keys are for scheduling, not authentication. A collision can reduce concurrency.

For manual control, `invoices.claim(mut db)?` returns an optional `Delivery<OrderPlaced>` with `id`, `data`, `raw_data`, `meta`, `published_ms` (Unix milliseconds), `attempt` (from 1) and `ordering_key` (empty if unordered). Call `msg.ack(mut db)?` or `msg.retry(mut db, "upstream-busy")?`. By default both return `false` for a stale or already resolved lease. Starting before expiry is not enough: the database checks the matching lease again after acquiring the row lock, including for a new confirmed acknowledgement. Pass only a non-sensitive reason code using the subscription naming rules; invalid codes become `handler-error`.

Set `policy` **before** registering. Defaults are a **30-second lease**, **100 attempts**, **seven days of retention** and exponential backoff from **10 seconds** to **10 minutes**. `max_attempts` includes the first delivery and must be 1–100. `lease_ms` is 1–86,400,000; backoff satisfies `0 ≤ retry_ms ≤ max_retry_ms ≤ 86,400,000`. `retention_ms` is 1–2,678,400,000 (31 days).

```blood
invoices.policy = .{ lease_ms: 15_000, max_attempts: 5, retry_ms: 500, max_retry_ms: 30_000 }
```

Retention starts at publication. Claims skip expired waiting messages and clean up to 64 at a time; this is not a timed deletion service. Expiry does not revoke a live lease or purge a dead letter. After the last failure or lease expiry, the key advances. `invoices.dead_letters(mut db, 50)?` lists newest-first metadata (up to 1,000 entries, no payloads).

### Long-running handlers

`claim` and `deliver` do not run background work. `msg.extend(mut db)?` renews a live lease from the database clock, preserving retry delay and any final-attempt deadline. It returns `false` if it cannot advance the deadline, including after another attempt takes over. Renewals cannot extend a claim past one hour from its start or the original deadline, whichever is later.

For automatic renewal use `deliver_renewing` with `std.tasks.PoolTasks` and a second, dedicated autocommit connection to the **same database and schema**. Keep the heartbeat for the lifetime of the polling loop. The callback returns `Result<(), pg.Error>`; `try` captures a fallible handler's result.

```blood
let heartbeat = senketsu.BrokerHeartbeat.new(move renewal_db)
defer heartbeat.close()
let status = invoices.deliver_renewing(mut db, heartbeat) { mut conn, msg =>
    try issue_invoice(mut conn, msg.id, msg.data)
}?
```

The renewal task waits about a third of the lease between updates and stops when the handler finishes or a renewal fails. Extensions skip locked rows; do not hold a lock on the delivery while handling it. Allow for scheduling and network delays, and bound connection and lock waits. If the worker is suspended past the database deadline, the heartbeat cannot revive the lease. The handler can still complete its effects, but `deliver_renewing` returns `.Stale` on a successful handler with a lost lease, or propagates the original handler error on failure.

### Confirmed acknowledgements

`senketsu.Topic.new<OrderPlaced>("orders.confirmed").exactly_once()` opts the entire topic into [reduced redelivery](../../docs/encore-rs.md#pubsub). Use the returned binding on publishers and subscribers. **This is not exactly-once processing or publish deduplication.** Two successful publishes of the same event produce different IDs. If a handler commits an effect but its acknowledgement never commits, the same message may run again. Make business effects idempotent.

On this local backend the broker deletes a delivery and stores its accepted lease token atomically. If the response is lost, retry `ack` with the same delivery on a fresh connection: it returns `true` for that accepted token for 24 hours, never for an earlier attempt. Confirmations contain no body or context. Confirmed acknowledgement calls prune up to 64 expired receipts; a negative result after expiry is not proof that the original acknowledgement failed. This mode needs `SELECT`, `INSERT`, `UPDATE` (for row locks) and `DELETE` on `senketsu_confirmed_acks` in addition to normal worker permissions. The sample's restricted role uses the default mode.

## Local inspection

After `broker_schema`, call `senketsu.broker_inspection_schema(mut db)?` **only on a disposable development database**. It installs a persistent PostgreSQL trigger, not a process-local feature. Never reuse this database for production. The trigger records structural delivery changes in the same transaction and prunes to roughly the last 1,000 event IDs across subscriptions. Rollbacks can leave sequence gaps; locked rows can survive until the next write. Time passing alone doesn't fire a trigger: use live queue and dead-letter views to check lease deadlines.

`sub.set_paused(mut db, true)?` persists the pause in the subscription registration. Re-registering preserves it. Resume with `false`. Pausing doesn't cancel existing leases or extend retention. Scope the `UPDATE` grant accordingly; the isolated deployment roles cannot administer subscriptions. See the [local queue commands](../../docs/inspect.md#pubsub).

### Releasing a message

`invoices.release(mut db, id)?` returns a `senketsu.ReleaseOutcome` for **one** delivery. The operation checks the stored attributes against the current registration in the same statement as the row change. It never publishes a new copy or changes another subscription.

| Outcome | Effect |
| --- | --- |
| `.Woken` | End a retry delay without changing position or extending retention. This includes backoff after a lease expires. |
| `.Requeued` | Return a dead letter at the tail of its key, behind existing work, with fresh retention. |
| `.Discarded` | The current filter excludes the message. Delete that delivery, without making it claimable or recording an acknowledgement. |
| `.Ineligible` | No change: no matching binding or held delivery, including a live lease, expired nonterminal message or retry already due. |

Both successful returns to the queue reset the attempt count and clear stale lease and failure state, preserving the ID, key, payload, context and publication time. Neither resumes a paused subscription. An unrecognized filter format or indeterminate match fails without changing the row. The older `invoices.replay(mut db, id)?` is **dead-letter only** and returns `true` only for `.Requeued`; `false` can now mean a filter discard, not just ineligibility. Use `release` to distinguish the results. Neither operation rechecks a later filter edit on ordinary claim.

Use a queue administrator connection, not a split worker. Release and replay lock the binding `FOR SHARE` (PostgreSQL requires `UPDATE` privilege on at least one subscription column), lock the delivery, and serialize dead-letter tail insertion with same-key publishers. They need delivery `SELECT`, `UPDATE`, `DELETE` and broker sequence usage. The caller's transaction, if any, owns locks and the decision until commit or rollback. Keep it short.

## Tests

Set `SENKETSU_TEST_DATABASE_URL` to a disposable PostgreSQL URL with schema creation rights and run `BLOOD_NO_VERDICT_CACHE=1 blood --frozen test sdk/broker`. Without that variable, integration cases report as skipped.

To reproduce the independent wire vector in [protobuf_tests.blood](protobuf_tests.blood) from the repository root, use `protoc` as in the [gRPC setup](../grpc/README.md#setup-and-verification):

```sh
printf '%s\n' 'title: "É\000" id: 150 tags: "" tags: "b"' |
  protoc -I codegen/grpc/fixtures/protos -I codegen/grpc/fixtures/shared \
    --encode=catalog.v1.Book books.proto | od -An -tu1
```
