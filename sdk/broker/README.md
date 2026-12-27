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

`raw` and `utf8` are views of the **same** raw encoding. An invalid UTF-8 payload retries and eventually dead-letters on a text subscription, without affecting a byte subscriber. JSON and raw registrations cannot share a topic. Matching wire formats do not prove that two JSON types are compatible. Raw bytes use a PostgreSQL `bytea` parameter, not a JSON byte array or base64 string. The local broker does not generate Protobuf types, interpret schemas or change the cloud bridge.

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

`sub.register_filtered(mut db, filter)?` sets a `Map<str, str>` equality filter. A message must contain **all** the filter entries. Other attributes are allowed; an empty filter matches everything. `register` clears the filter. Changes affect new publishes only. A topic with subscribers but no matches still returns a message ID. Missing context on legacy deliveries reads as empty context.

```blood
let meta = ctx.message()
meta.attributes.insert("currency", "GBP")
let id = orders.publish(mut db, event, meta)?
```

`ctx.message()` captures the current W3C trace parent and only fields declared with `pubsub: true`. It does not include the fields in traces. On receipt, pass `msg.meta.traceparent` to `RequestInfo.parent` and call `field.from_message(mut ctx, msg.meta)?` only for explicitly accepted fields. Treat these as data, not authorization. Attributes and field maps are separately capped at 64 entries, 1,024 bytes per value and 8,192 value bytes total. Attribute names use the SDK field-name rules. Metadata lives in the database and on the message, so never put secrets there.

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

`deliver` handles at most one message. It returns `.Idle` (pause before polling again), `.Acked` or `.Stale`. A handler failure schedules a retry and propagates the original failure. If the worker disconnects, the lease expires on the database clock. The caller controls polling and concurrency; there is no automatic worker pool or CEL filter engine.

For manual control, `invoices.claim(mut db)?` returns an optional `Delivery<OrderPlaced>` with `id`, `data`, `raw_data`, `meta`, `published_ms` (Unix milliseconds), `attempt` (from 1) and `ordering_key` (empty if unordered). Call `msg.ack(mut db)?` or `msg.retry(mut db, "upstream-busy")?`. By default both return `false` for a stale or already resolved lease. Pass only a non-sensitive reason code using the subscription naming rules; invalid codes become `handler-error`.

Set `policy` **before** registering. Defaults are a **30-second lease**, **100 attempts**, **seven days of retention** and exponential backoff from **10 seconds** to **10 minutes**. `max_attempts` includes the first delivery and must be 1–100. `lease_ms` is 1–86,400,000; backoff satisfies `0 ≤ retry_ms ≤ max_retry_ms ≤ 86,400,000`. `retention_ms` is 1–2,678,400,000 (31 days).

```blood
invoices.policy = .{ lease_ms: 15_000, max_attempts: 5, retry_ms: 500, max_retry_ms: 30_000 }
```

Retention starts at publication. Claims skip expired waiting messages and clean up to 64 at a time; this is not a timed deletion service. Expiry does not revoke a live lease or purge a dead letter. After the last failure or lease expiry, the key advances. `invoices.dead_letters(mut db, 50)?` lists newest-first metadata (up to 1,000 entries, no payloads). `invoices.replay(mut db, id)?` returns `true` only when it requeues a dead letter, preserving the ID and original publication time and appending it to its key with fresh attempts and retention.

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

The renewal task waits about a third of the lease between updates and stops when the handler finishes or a renewal fails. Use bounded connection timeouts and allow for scheduling and network delays. A lost lease cannot cancel a handler or undo its effects; the final acknowledgement remains fenced.

### Confirmed acknowledgements

`senketsu.Topic.new<OrderPlaced>("orders.confirmed").exactly_once()` opts the entire topic into [reduced redelivery](../../docs/encore-rs.md#pubsub). Use the returned binding on publishers and subscribers. **This is not exactly-once processing or publish deduplication.** Two successful publishes of the same event produce different IDs. If a handler commits an effect but its acknowledgement never commits, the same message may run again. Make business effects idempotent.

On this local backend the broker deletes a delivery and stores its accepted lease token atomically. If the response is lost, retry `ack` with the same delivery on a fresh connection: it returns `true` for that accepted token for 24 hours, never for an earlier attempt. Confirmations contain no body or context. Confirmed acknowledgement calls prune up to 64 expired receipts; a negative result after expiry is not proof that the original acknowledgement failed. This mode needs `SELECT`, `INSERT`, `UPDATE` (for row locks) and `DELETE` on `senketsu_confirmed_acks` in addition to normal worker permissions. The sample's restricted role uses the default mode.

## Tests

Set `SENKETSU_TEST_DATABASE_URL` to a disposable PostgreSQL URL with schema creation rights and run `BLOOD_NO_VERDICT_CACHE=1 blood --frozen test sdk/broker`. Without that variable, integration cases report as skipped.
