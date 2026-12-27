# Blood handles for the provider bridge

Use logical resource names from the application catalog. The bridge resolves
them to physical resources, holds the provider identity, and handles remote
TLS and signing. The Blood SDK never takes a cloud endpoint or credentials.
These handles do not provision infrastructure, switch the existing
[local storage](../storage/README.md) or [PostgreSQL broker](../broker/README.md)
implementations, or fall back to them if the bridge is down.

## Wiring

Each operation `needs { http.Client } fails { senketsu.CloudError }`. At the
program root, use the Blood 0.0.25 `http` dependency and a dedicated single-hop
client. This example expects an existing `reports` binding:

```blood
provide {
    std.sys.Host, http.LiteralLookup,
    http.ClientFetch(http.ClientFetchConfig { allow_http: true, allow_private_ips: true }),
} {
    let reports = senketsu.CloudBucket { name: "reports" }
    reports.put("daily/42", b"ready", true)?
    let bytes = reports.get("daily/42")?
    let page = reports.list("daily/")?
}
```

The SDK posts JSON only to `http://127.0.0.1:9410/v1/{kind}/{name}/{action}`.
`http.Client.Host` blocks private addresses and plain HTTP by default. Scope
the more permissive `ClientFetch` above **only** to bridge calls. Do not add
redirect, retry, authentication or request/response logging middleware. The
SDK rejects redirects and does not retry. The 30-second total deadline and
per-operation response limits apply even to an unsuccessful request.

The loopback hop is **plaintext**. Run only trusted processes in the same
network namespace as the bridge; never expose port 9410. The
`X-Senketsu-Provider: 1` header is a protocol marker, not authentication.
Keep bindings least-privileged and don't let users choose resource names.
Base64 is a wire encoding, not protection.

## Operations and limits

Names are case-sensitive, at most 63 ASCII bytes. Buckets, subscriptions and
topics start with a lowercase letter, end with a lowercase letter or digit,
and allow lowercase letters, digits and internal hyphens. Topics also allow
internal periods. A secret name matches `[A-Za-z_][A-Za-z0-9_]{0,62}`.

- `bucket.put(key, bytes, if_absent)` accepts up to **4 MiB**. Omit the last
  argument for overwrite, or pass `true` for create-only (`.Exists` on
  conflict). `get(key)` returns a `Vec<u8>` with the same limit;
  `delete(key)` removes the object. No ranges, versions, metadata or streaming.
- `bucket.list(prefix, cursor, limit)` returns a `CloudPage` with `items`
  (`key`, `size` in bytes) and `cursor`. Defaults: `""`, `""`, `100`.
  Pass the opaque cursor with the same prefix until it is empty. Limits are
  1–1,000 entries per call and 16 KiB per cursor. Keys are nonempty relative
  UTF-8 paths up to 1,024 bytes, without control characters, backslashes, or
  empty, `.` or `..` segments. A prefix may be empty or end with `/`.
- `senketsu.CloudSecret { name: "ReportsKey" }` reads a binding by name,
  not by the local environment's service or scope. `get()` returns UTF-8
  as `std.Redacted<str>`; `get_bytes()` returns `std.Redacted<Vec<u8>>`.
  Limit: **64 KiB**. Expose the value only at the point of use. Redaction
  protects display, not copies in process memory.

For a type `Order` deriving `std.Json`, publish to a topic and poll a
separately bound subscription. `process_order` below is application code
that returns `true` only after committing an idempotent effect:

```blood
let orders = senketsu.CloudTopic<Order> { name: "orders.created" }
let published_id = orders.publish(order)?
let work = senketsu.CloudSubscription<Order> { name: "issue-receipt" }
if work.pull()? is .Some(msg) {
    if process_order(msg.id, msg.data) { msg.ack()? } else { msg.retry()? }
}
```

`publish` returns a provider ID (`str`); serialized JSON is limited to
**256 KiB** before base64. `pull()` requests one message without long polling.
`.None` means no delivery (HTTP 404); back off before polling again. A
`CloudMessage<T>` keeps the original subscription and opaque receipt private.
Call `ack()` or `retry()` once per delivery. A malformed payload fails without
acknowledgment; configure provider-side redelivery and dead-letter handling.
Expect duplicates. There is no cross-resource transaction, ordered delivery
guarantee, or implicit retry of an ambiguous write.

For trace continuity across workers, `topic.publish_with_context(event, ctx.message())?` wraps the payload in a JSON object with `senketsu_context` and `data`. The **entire envelope** must fit 256 KiB. Deploy consumers using `sub.pull(true)?` first: they accept either the new envelope or a plain legacy payload without the reserved `senketsu_context` field. Plain `publish`/`pull` do not opt in. The returned `msg.meta` has the same [field and attribute contract](../broker/README.md#filters-and-context) as the local broker. Attributes inside this envelope do not configure provider-side subscription filters.

## Failures and tests

HTTP 200 must contain the bridge JSON envelope. Statuses 400, 403, 404, 409
and 503 become `.Invalid`, `.Forbidden`, `.NotFound`, `.Exists` and
`.Unavailable` respectively, except for `pull()` above. Transport failures
also return `.Unavailable`. Other statuses and malformed envelopes return
`.BadResponse`. Local validation may return `.InvalidName`, `.Invalid`,
`.TooLarge` or `.InvalidEncoding`. Errors contain no response body, receipt
or provider diagnostics.

Run `BLOOD_NO_VERDICT_CACHE=1 blood --frozen test --engine native sdk/cloud/`
after `blood pkg fetch`. The tests use `http.Client.Stub` only; no bridge,
cloud credentials or network access are required for the tests.
