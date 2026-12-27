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

Register all subscriptions **before publishing**. Each gets an independent delivery with the same message ID. There is no history for later subscribers; a publish with no subscribers fails. Names start with a lowercase ASCII letter and allow lowercase letters, digits and hyphens (also periods for topics), up to 63 bytes.

## Publish with an application write

`publish` and `publish_ordered` use the supplied connection without committing. Put the application write and the publish in the same `db.tx` so both roll back together:

```blood
let id = db.tx { mut tx =>
    let event = save_order(mut tx)?
    orders.publish_ordered(mut tx, event, "${event.order_id}")?
}?
```

Use `orders.publish(mut db, event)?` for unordered delivery. A nonempty ordering key (up to 512 bytes) serializes publishers for that topic and key until commit. Each subscription processes its key in order, even during retries, while other keys can progress.

### Filters and context

`sub.register_filtered(mut db, filter)?` sets a `Map<str, str>` equality filter. A message must contain **all** the filter entries. Other attributes are allowed; an empty filter matches everything. `register` clears the filter. Changes affect new publishes only. A topic with subscribers but no matches still returns a message ID. Run `broker_schema` before upgrading the runtime; this adds nullable context to old deliveries, which read as empty context.

```blood
let meta = ctx.message()
meta.attributes.insert("currency", "GBP")
let id = orders.publish(mut db, event, meta)?
```

`ctx.message()` captures the current W3C trace parent and only fields declared with `pubsub: true`. It does not include the fields in traces. On receipt, pass `msg.meta.traceparent` to `RequestInfo.parent` and call `field.from_message(mut ctx, msg.meta)?` only for explicitly accepted fields. Treat these as data, not authorization. Attributes and field maps are separately capped at 64 entries, 1,024 bytes per value and 8,192 value bytes total. Attribute names use the SDK field-name rules. Metadata lives in the database and on the message, so never put secrets there.

### Batch outcomes

`orders.publish_batch(mut db, items)?` accepts up to 1,000 `Publication<T>` values, each with `data`, optional `ordering_key` and optional `meta`. All ordering keys and contexts are checked before the first publish. An explicitly empty key is invalid. Results preserve input order, one `Result<i64, pg.Error>` per publish. This convenience method executes sequentially; it is neither a single round trip nor an implicit transaction. For atomicity, use `db.tx` and propagate any item failure. Otherwise inspect each result before retrying; an earlier success may already be durable.

## Worker loop

Poll on a worker connection in autocommit mode. `save_order` and `issue_invoice` are application functions. Make handlers idempotent: a crash after the effect but before acknowledgement can redeliver the same `msg.id`.

```blood
let status = invoices.deliver(mut db) { mut conn, msg =>
    issue_invoice(mut conn, msg.id, msg.data)?
}?
```

`deliver` handles at most one message. It returns `.Idle` (pause before polling again), `.Acked` or `.Stale`. A handler failure schedules a retry and propagates the original failure. If the worker disconnects, the lease expires on the database clock.

For manual control, `invoices.claim(mut db)?` returns an optional `Delivery<OrderPlaced>` with `id`, `data`, `attempt` (from 1) and `ordering_key` (empty if unordered). Call `msg.ack(mut db)?` or `msg.retry(mut db, "upstream-busy")?`. Both return `false` for a stale or already resolved lease. Pass only a non-sensitive reason code using the subscription naming rules; invalid codes become `handler-error`.

Defaults are a **30-second lease**, **100 attempts** and exponential backoff from **10 seconds** to **10 minutes**. Configure the same policy on every worker, for example:

```blood
invoices.policy = .{ lease_ms: 15_000, max_attempts: 5, retry_ms: 500, max_retry_ms: 30_000 }
```

After the last failure or lease expiry, the key advances. `invoices.dead_letters(mut db, 50)?` lists newest-first metadata (up to 1,000 entries, no payloads). `invoices.replay(mut db, id)?` returns `true` only when it requeues a dead letter, preserving the ID and appending it to its key with a fresh attempt budget.

## Tests

Set `SENKETSU_TEST_DATABASE_URL` to a disposable PostgreSQL URL with schema creation rights and run `blood test -k broker`. Without that variable, integration cases report as skipped.
