# Explicit Blood test scopes

Run `bin/senketsu setup` and `bin/senketsu test`. The runner supplies disposable
PostgreSQL and Redis services; `blood test sdk/testing/` alone skips tests
that need them. Everything below is in the `senketsu` namespace. Use only
trusted tests, local disposable services and synthetic data.

## Named fixtures

Use [a fixture suite](fixtures.md) for reusable, named snapshots. The first
loader runs setup on real local stores. Other tests, including other binaries
in that run, receive independent copies. Use module defaults, override the
default or start empty. `bash tests/fixtures.sh` exercises all four stores,
concurrent loaders, interruption, invalidation and cleanup on disposable
infrastructure.

## Single-owner setup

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

### Application sessions

Use a `SystemSession` when tests run alongside each other and background
work. The session has **one** request registry and local broker, even with
isolated test data. Use `std.sys.Host` and `std.tasks.PoolTasks`, real
disposable services and trusted loopback listeners only.

```blood
let hub = TestScope.create(shop)?
defer hub.close()?
let first = TestScope.create(shop)?
defer first.close()?
let session = hub.system(plan)?
let current = session.begin(.Some(first.data()?))?
let background = session.background()
```

* Load any per-owner fixtures before creating the session or reading data.
  `begin` requires a different private owner for each isolated test. For a
  shared suite use `hub.system(plan, .Shared)?` and `session.begin()?`
  without a private owner. Tests still have distinct IDs. The worker loop,
  untagged calls and tests in shared mode use the hub's SQL, cache and bucket
  data. Prepare the full active set **before** passing the session to tasks.
* Register each subscription on `hub.data()?.open()?` before publishing.
  Provide `SystemTestApp(session, .Gateway("edge"))` on the test gateway
  listener (public catalog routes) and
  `SystemTestApp(session, .Service("billing"))` on a service listener
  (that service's routes). These test adapters register the request before
  dispatch, including method and path without query parameters, and remove
  it on exit. They do **not** authenticate callers or replace a production
  `Gateway`.
* Send `current.call<str, str>(peer, "POST", "/cart", item)?` through a
  loopback `plan.system_peer(...)` client. The listener supplies the ID to
  `Application.handle` in `ctx`; use `session.current(ctx)?` to select the
  test and `.data()` to open stores. Forward the same `ctx` to downstream
  peer calls. If a service drops that context, the downstream call uses
  shared data, outside isolated waits. Malformed, unknown or duplicate
  IDs fail rather than selecting another store.
* `current.publish(topic, item, ctx.message())?` binds the ID and publishes
  to the session broker. Use `background.publish(...)` for work not
  associated with any test. Run each declared subscriber in a task:

```blood
session.worker(sub, stop, { => start_billing(background.data()) }) { current, msg =>
    charge(current.data(), msg.data, msg.attempt)
}?
```

`start_billing` is the service's startup function returning
`Result<(), ServiceStartError>`; give failures a short, non-sensitive
`summary`. A successful start enables automatic delivery. The example
handler returns `true` after persisting an idempotent effect, `false` to
retry. The broker tracks the active delivery; don't also count it as a
request. Restart the worker after correcting startup or configuration
failures. Starts supersede prior problems; a late failure from an old
generation cannot replace a newer result.

`current.settled()?` waits up to 30 seconds. Change the deadline with
`current.settled_with(SettleOptions.new().timeout(std.time.seconds(5)))?`.
The [SDK conversion](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/system_test/mod.rs#L216-L233)
truncates to whole milliseconds, at least one even for zero. A raw session
zero instead means the default. The outer reply timer allows ten extra
seconds for transport; it never extends the polling deadline. A failed
database read or absent reply is a `pg.Error`, never an empty snapshot.

Each snapshot combines in-flight service and gateway requests with queued,
active and retrying deliveries. An isolated test waits for its ID only;
shared tests wait for **all** session activity, including untagged work.
The [daemon rules](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/test/system.rs#L1659-L1851)
require 60 ms of observed quiet, polling every 10 ms. Pause excludes the
whole subscription, including leases; resume restores outstanding work.
Terminal and expired work is excluded unless a live lease still holds an
otherwise expired delivery.

`NotSettled` reports `requests`, `deliveries`, `pending` lines and a reason:

* `Deadline`: the latest work, or insufficient quiet even with both counts zero.
* `Stuck`: for two continuous seconds **only** deliveries to services with
  a current startup failure were outstanding. A starting or running
  subscriber, an active lease on that channel (even another test's), or
  any selected request prevents that diagnosis. Ordinary backlog or a
  stopped worker without a startup problem is not stuck.
* `Closed`: `session.shutdown()` ended the session before settlement.

A completed quiet window wins on the same poll as expiry. A timeout does
not cancel requests or drain deliveries. After recovery, wait again and
assert persisted effects. Untracked tasks after a response, work entirely
between polls and tasks that bypass the session adapters are not observed.
Signal stop or shut down, stop the listeners, join tasks and close connections
before closing owners. See [session tests](session_tests.blood) and
[concurrent HTTP, Redis and broker tests](session_http_tests.blood).

### Single-database compatibility API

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
come from Encore v2.0.6. The legacy `TestData` probe keeps its single-sample
zero deadline; use the application session for SDK-style duration conversion,
startup diagnostics and app-wide settlement.

There is no process discovery or implicit task context. In this
compatibility API, only explicitly tracked calls and the selected
database's local broker are observed. Detached work and activity entirely
between samples may go unseen. See
[parallel data tests](scope_tests.blood) and the [loopback HTTP, worker
and settlement tests](system_tests.blood).
