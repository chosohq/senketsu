# Explicit Blood test scopes

Run `bin/senketsu setup` and `bin/senketsu test`. The runner supplies disposable
PostgreSQL and Redis services; `blood test sdk/testing/` alone skips tests
that need them. Everything below is in the `senketsu` namespace. Use only
trusted tests, local disposable services and synthetic data.

## Data and fixtures

```blood
provide { std.sys.Host } {
    let shop = senketsu.Database { name: "shop", migrations: "migrations" }
    let owner = senketsu.TestScope.create(shop)?
    defer owner.close()?
    owner.load { seed =>
        let cache = seed.cache(senketsu.Cache { name: "cart" })?
        defer cache.close()
        cache.set("item", "seed", 0)?
    }?
    let data = owner.data()?
    provide { std.sys.Env.Fixed(data.environment()) } {
        let db = shop.open()?
        defer db.close()
        let _ = (senketsu.Bucket { name: "cart" }).upload("item", b"seed")?
    }
}
```

- `create` accepts one logical database. It checks the runner's loopback
  `_sdk_test` and `test-redis` settings, creates a random database from
  `template0`, runs the declared migrations and initializes the local broker.
  It does not clone, reset or truncate an existing app database.
- `load` accepts a reusable setup function or closure. It runs once **per
  scope**, not once per suite. A second load or a first load after `data()`
  fails with `LateFixture`; failed setup makes the scope unusable. This is
  deterministic setup, not a cached filesystem or database snapshot.
- `data.open()` returns a real `pg.Conn`. For existing `Database` and `Bucket`
  code, explicitly provide `std.sys.Env.Fixed(data.environment())` in the
  task that uses them. That environment contains only the logical database
  URL and this scope's private temporary bucket root. Do not log it.
- `data.cache(Cache { ... })` provides `get`, `set`, `incr`, `del` and
  `close` using the SDK's Redis connection, prefixing each key by scope and
  cache name. Raw Redis commands are not intercepted.
- Pass `TestData` explicitly to tasks; pass the **same** value for shared
  data or create a separate owner for unrelated background work. Join all
  tasks and close connections/pools before `owner.close()`. It deletes only
  that prefix, drops the generated database and removes the temporary files.
  Do not reuse data handles after close. Test isolation is not a security
  boundary: the disposable database role is privileged.

## Service tests

Use `TestTopic.record(topic)` per test. `publish(value)` and
`publish_with(value, ctx.message_fields())` record typed values without
running consumers. `published()` borrows the publication log in order.

```blood
let topic = senketsu.Topic.new<str>("cart.changed")
let queue = senketsu.TestTopic.record(topic)
let _ = queue.publish("item")
let count = queue.deliver(topic.subscription("receipt")) { mut out, move msg =>
    assert msg.attempt == 1
    assert msg.data == "item"
}?
assert count == 1
```

Each subscription has its own cursor. `deliver` drains serially, including
new publications on `out`, and returns the count. A handler failure stops
the drain; the next call retries that item with the attempt incremented.
No production leases, backoff, DLQ or implicit filtering apply. Nested
delivery is rejected; a drain stops at 10,000 messages.

Inside `provide { http.Client.Stub(.empty()) }`, use
`plan.test_peer(caller, target, path)?` to obtain a real SDK client after
the catalog edge check. The exact stubbed URL responds with 501 naming
the peer and path. A typed `Client.call` sees `CallError.Status(501)`.
See [service tests](events_tests.blood).

## System tests

Provide `SystemTestPeer(move plan, active)` instead of `Gateway` on an isolated test listener. The public gateway rejects internal context headers by design. This fixture router accepts only a test ID from the active scopes and joins the peer's trace. It does not authenticate workloads. Never run it on public traffic; use [authenticated peers](../peers/README.md) for actual services.

1. Start a loopback test peer. `plan.system_peer(caller, target, port)?`
   resolves it with the SDK client. Call `data.attach(mut ctx)?` and wrap the
   call in `data.track() { peer.call<str, str>(mut ctx, "POST", "/cart", item)? }?`.
   `TestData.from_peer(active, req)?` selects only a known active scope;
   missing, malformed or unknown IDs fail. Never accept test metadata on a
   production route. Test IDs do not authenticate callers.
2. Register a `Topic<TestEnvelope>` subscription in each scope before
   publishing `data.envelope(value)` on that scope's database. Run
   `data.worker<T>(sub, stop) { mut db, move value, attempt => ... }` in a
   task. It checks the scope on each envelope and uses the SDK broker's
   retry policy. Return `true` after persisting the effect, `false` to
   retry. Keep effects idempotent. Set the shared atomic boolean `stop`
   and join the task before teardown; inspect worker errors.
3. `data.settled()` waits for **60 ms of observed quiet** with a 30-second
   deadline. `data.settled_with(ms)` changes that deadline, not the quiet
   interval. The first empty snapshot starts the interval. Each incomplete
   poll sleeps 10 ms, and any observed work resets the interval. For example,
   if a delivery appears at 50 ms and the next empty snapshot is at 70 ms,
   the earliest success is at 130 ms.

Each poll counts tracked requests and queued, leased or retrying deliveries
in one PostgreSQL statement. It excludes paused subscriptions, terminal dead
letters and expired rows without a live lease. Pausing doesn't cancel work.
Check persisted effects: settled does not mean successful.

`TestError.Timeout` reports the last `(requests, deliveries)` counts. Even
`(0, 0)` is a timeout if there hasn't been enough quiet. A zero deadline takes
one snapshot and cannot succeed; use a longer deadline to wait for quiet.
The poll checks for a completed quiet interval **before** checking the
deadline. A sleep or database operation can run past it. Query failures
propagate as `pg.Error`, not as empty snapshots.

The [Rust API](https://encore.dev/docs/rs/runtime/testing-system#settled)
describes the wait. The [timing](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/test/system.rs#L45-L59)
and [poll order](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/test/system.rs#L1816-L1851)
come from Encore v2.0.6. Unlike this local zero-deadline probe, the
[Rust SDK](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/system_test/mod.rs#L216-L224)
sends at least 1 ms. Senketsu does not detect failed service starts or
aggregate work across an app-wide shared suite.

There is no automatic application instrumentation, process discovery or
implicit task context. Only explicitly tracked calls and the selected
database's local broker are observed. Detached work and activity entirely
between samples may go unseen. See
[parallel data tests](scope_tests.blood) and the [loopback HTTP, worker
and settlement tests](system_tests.blood).
