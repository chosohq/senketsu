# Redis namespaces and optimistic writes

`Cache { name: "sessions" }` reads `SENKETSU_CACHE_SESSIONS`. Both `connect()` and `pool(size)` prefix every logical key with `senketsu:sessions:`. Two named caches can share one Redis URL. A raw Redis client must use the physical key, e.g. `senketsu:sessions:orders:1`. Old unprefixed entries are neither read nor deleted; let the cache warm again or migrate explicitly. Prefixes prevent accidental collisions, not unauthorized access. Use Redis ACLs and isolate untrusted workloads.

Inside `provide { std.sys.Host }`, create the pool once and borrow a lease per operation:

```blood
let cache = senketsu.Cache { name: "sessions" }
let clients = cache.pool(4)?
defer clients.close()
let lease = clients.acquire()?
defer lease.release()
let visits = lease.conn.watch(["visits:ada"]) { mut read, mut tx =>
    let previous = read.get_json<u64>("visits:ada")? ?? 0
    let next = previous + 1
    tx.set_json("visits:ada", next, 300)
    next
}?
```

`watch` pins one connection. List **all** keys the decision depends on. `read.get`, `read.get_json<T>` and `read.ttl` read immediately. `tx.set`, `set_json`, `incr`, `expire`, `del` and `command` queue locally. The callback's typed result is returned only after successful `EXEC`. A watched-key conflict reruns the callback with a fresh queue; **64 conflicting attempts** fail with `CacheError.Aborted`. Keep irreversible side effects outside the callback. Callback failures discard the queue and clear the watch. Server and transport failures are not retried; an interrupted `EXEC` may already have committed. Failed cleanup retires the connection.

`command`, `pipeline`, `transaction` and `tx.command` accept separate arguments for [allowlisted commands](cache_commands.blood) with known key positions. Scripts, global key discovery, administration, blocking operations and session changes are refused. A pipeline returns an ordered `Result` per slot, including `InvalidCommand` for local refusals, and still sends valid neighbors. A transaction rejects an invalid batch before execution. Redis does **not** roll back other commands for an execution-time error: `transaction` exposes each result; `watch` reports the first such error without replaying.

Run `bin/senketsu test` for disposable Redis and PostgreSQL integration tests.
