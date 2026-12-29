# Redis namespaces, typed commands and optimistic writes

`Cache { name: "sessions" }` reads `SENKETSU_CACHE_SESSIONS`. Both `connect()` and `pool(size)` prefix every logical key with `senketsu:sessions:`. Two named caches can share one Redis URL. A raw Redis client must use the physical key, e.g. `senketsu:sessions:orders:1`. Old unprefixed entries are neither read nor deleted; let the cache warm again or migrate explicitly. Prefixes prevent accidental collisions, not unauthorized access. Use Redis ACLs and isolate untrusted workloads.

Inside `provide { std.sys.Host }`, create the pool once and borrow a lease per unit of work:

```blood
let cache = senketsu.Cache { name: "sessions" }
let clients = cache.pool(4)?
defer clients.close()
let lease = clients.acquire()?
defer lease.release()
let added = lease.conn.hset("user:ada", "name", "Ada")?
let views = lease.conn.hincr("user:ada", "views", 1)?
let length = lease.conn.rpush("recent", ["user:ada", "user:grace"])?
let newest = lease.conn.lindex("recent", -1)?
let joined = lease.conn.sadd("active", ["ada", "grace"])?
let score = lease.conn.zincr("leaders", "ada", 1.5)?
let top = lease.conn.zrevrange_withscores("leaders", 0, 9)?
```

## Typed commands

Call the same methods on a direct `CacheConnection` or `lease.conn`. These are Blood methods, not wrappers around a Rust runtime. They follow [Encore 2.0.6's Redis groups](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/storage/redis/commands.rs) without requiring a separate group object. Use Redis 7 for the commands below, including `EXPIRETIME`. The managed storefront's GET/SET-only ACL and proxy are **not** a general Redis endpoint.

| Group | Methods and behavior |
| --- | --- |
| [Keys and strings](cache_keys.blood) | `exists`, `key_type`, `touch`, `rename`, `rename_nx`, `copy_key` (same DB, no overwrite), `del_many`, `unlink`. `mget` returns one optional value per key in input order; `mset` and `mset_nx` take `(key, value)` pairs. `get_del` and `get_ex` read and delete or change expiry in one command. `append`, `strlen`, `getrange` and `setrange` use **bytes**; `getrange` returns `Vec<u8>`. |
| [Expiry and conditions](cache.blood) | `set_options(key, value, expiry, condition)` returns whether Redis wrote the key. Expiry is `.Persist`, `.Keep`, `.Seconds(n)` or `.Milliseconds(n)`; explicit durations must be positive. Condition is `.Always` (default), `.Missing` or `.Present`. `get_ex` takes the same expiry choices. `ttl` and `pttl` return seconds and milliseconds; `expire_time` returns Unix seconds. All three return `-1` for persistent and `-2` for absent keys. `expire`, `pexpire`, `expire_at` (Unix seconds) and `persist` change expiry. A nonpositive relative expiry deletes the key, unlike `set(key, value, 0)` which stores persistently. |
| [Hashes](cache_hashes.blood) | `hset`, `hset_multiple`, `hset_nx`, `hincr`, `hincr_float`, `hdel`, `hget`, `hmget`, `hgetall`, `hexists`, `hlen`, `hkeys`, `hvals`, `hrandfield`. `hset` counts **new** fields; `hmget` preserves missing fields and duplicates. `hgetall` returns field/value pairs. |
| [Lists](cache_lists.blood) | `lpush`/`rpush` and `_exists` variants take slices. `lpop`/`rpop` return optional strings; `_count` variants require a positive count and return lists. `lmove(source, destination, .Right, .Left)` moves an item atomically. Also `llen`, `lindex`, `lpos`, `lrange`, `lset`, `ltrim`, `lrem`, `linsert_before` and `linsert_after`. Ranges are inclusive; negative indices count from the tail. |
| [Sets](cache_sets.blood) | `sadd`, `srem`, `smove`, `scard`, `smembers`, `sismember`, `smismember`, `spop`, `srandmember`, `srandmember_multiple`, `sdiff`, `sinter`, `sunion` and their `store` variants. Do not rely on set order. |
| [Sorted sets](cache_sorted_sets.blood) | `zadd(key, member, score)`; `zadd_multiple` takes `(score, member)` pairs. `zincr`, `zscore`, `zrank`, `zrevrank`, `zcard`, `zcount`, `zrandmember`, `zrange`, `zrevrange`, `zrangebyscore` (inclusive numeric bounds), `zrem`, `zrembyscore`, `zremrangebyrank`, `zinterstore`, `zunionstore`. Range `_withscores` variants, `zpopmin` and `zpopmax` return `redis.ScoredMember` values with `member` and `score`. |
| [Bitmaps and HyperLogLog](cache_bits.blood) | `getbit`, `setbit` (returns previous bit), `bitpos`, `bitcount`, `bitcount_range` (byte indices), `bit_and`, `bit_or`, `bit_xor`, `bit_not`. `pfadd`, `pfcount` and `pfmerge` use Redis's **approximate** cardinality estimator. |
| [GEO](cache_geo.blood) | `geo_add`, `geo_pos` (longitude, latitude), `geo_hash`, `geo_dist`, `geo_radius`, `geo_radius_by_member`. Radius queries use read-only `GEOSEARCH`, nearest first, with an explicit positive result count. Units: `.Meters`, `.Kilometers`, `.Miles`, `.Feet`. |
| [Streams](cache_streams.blood) | `xadd(key, "*", [("field", "value")])` returns the generated ID; pass an explicit stream ID instead of `"*"` or a fourth argument `.Some(maxlen)` for exact trimming. `xrange` and `xrevrange` take Redis ID bounds and an optional `.Some(count)`. Replies preserve field order and duplicate field names. Also `xlen`, `xdel`, `xtrim`, `xinfo_stream` and [consumer groups](#stream-consumer-groups). |

Keys, fields, members and values use UTF-8 strings unless noted. A missing single value is `.None`, not `""`. Do not read arbitrary bitmap data or byte edits as UTF-8. Empty key/value slices for variadic commands fail with `InvalidCommand`; stored values of the wrong Redis type normally fail with `WrongType` (`MGET` returns `.None` for non-string keys per Redis). Invalid numeric contents and integer overflow fail with `Server`. Use bounded ranges and trusted sizes for offsets, result counts and writes; the SDK does not paginate whole-collection reads.

`incr` and `decr` use signed `i64`; `incr_float` uses `f64`. Each counter operation is one atomic Redis command, preserves an existing TTL and does **not** create one. Two successive method calls are not a transaction. To combine an increment and expiry without interleaving, use `transaction` or queue both inside `watch`.

## Optimistic writes

```blood
let visits = lease.conn.watch(["visits:ada"]) { mut read, mut tx =>
    let previous = read.get_json<u64>("visits:ada")? ?? 0
    let next = previous + 1
    tx.set_json("visits:ada", next, 300)
    next
}?
```

`watch` pins one connection. List **all** keys the decision depends on. The `CacheRead` argument reads immediately: `get`, `get_json<T>`, `mget`, `exists`, `ttl`, `pttl`, `hget`, `hgetall`, `llen`, `lrange`, `sismember`, `smembers`, `zscore`, `zrange_withscores`. The `CacheTransaction` argument queues `set`, `set_json`, `incr`, `expire`, `pexpire`, `persist`, `del`, `hset` and `hincr` locally. `lpush`, `rpush`, `sadd`, `srem`, `zadd` and `command` also queue locally and require `?` for validation errors.

The callback's typed result is returned only after successful `EXEC`. A watched-key conflict reruns the callback with a fresh queue; **64 conflicting attempts** fail with `CacheError.Aborted`. Keep irreversible side effects outside the callback. Callback failures discard the queue and clear the watch. Server and transport failures are not retried; an interrupted `EXEC` may already have committed. Failed cleanup retires the connection.

`command`, `pipeline_exec`, `pipeline`, `transaction` and `tx.command` accept separate arguments for [allowlisted commands](cache_commands.blood) with known key positions. Scripts, global key discovery, administration, blocking operations and session changes are refused. A transaction rejects an invalid batch before execution. Redis does **not** roll back other commands for an execution-time error: `transaction` exposes each result; `watch` reports the first such error without replaying.

## Pipelines

Use `pipeline_exec` for the [Encore Rust execution contract](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/storage/redis/mod.rs#L633-L699) on a direct connection or a lease. On success it returns `Vec<redis.Value>` in input order (empty input sends nothing). For a typed tuple, convert the ordered values explicitly with methods such as `into_i64()` and `into_str()`. It sends one batch without `MULTI` or `EXEC`; other clients may interleave. Handle `CachePipelineError` separately from `CacheError`:

| Outcome | What reached Redis |
| --- | --- |
| `.Rejected { index, error }` | Nothing. The first locally refused command (e.g. `BLPOP` or malformed `MSET`) rejects **every** slot. Indices start at zero. |
| `.Server(errors)` | The batch ran. All replies have been drained; `errors` contains every failed `(index, CacheError)` in order, not successful values. A `WRONGTYPE` or a server-side arity error does not stop a later write. The connection is ready to reuse. |
| `.Transport(error)` | A closed connection sends nothing. If communication breaks mid-batch, writes may have landed. Retire the failed connection; do not blindly replay the batch. |

For example, if `visits` holds a string, `pipeline_exec([["HGET", "visits", "name"], ["SET", "seen", "yes"]])` fails with `.Server([(0, .WrongType)])` **and still sets `seen`**. As elsewhere in this SDK, errors carry no server text or values. The older `pipeline` returns `[.Err(.WrongType), .Ok(.SimpleString("OK"))]` for the same input. Use it only if you also want valid neighbors sent around **local** errors: `[["BLPOP", "jobs", "1"], ["SET", "seen", "yes"]]` returns `[.Err(.InvalidCommand), .Ok(.SimpleString("OK"))]` there, but `pipeline_exec` rejects slot zero and sends neither command.

## Redis Pub/Sub

[Redis channels](https://encore.dev/docs/rs/runtime/storage-redis-pubsub) deliver to **current subscribers only**. A publication with zero recipients is successful and is not retained. For retries, replay or durable work, use [broker topics](../broker/README.md) instead.

The runner sets `SENKETSU_REDIS_APP` from the validated app plan. Outside `bin/senketsu run` or `test`, set it to the application name on every producer and consumer. Missing or malformed names disable channel operations, never ordinary key access. With `SENKETSU_REDIS_APP=shop` and `SENKETSU_CACHE_SESSIONS=redis://127.0.0.1:6379/0`, the physical channel for `room:1` is `senketsu:channel:shop:0:senketsu:sessions:room:1`. Redis channels ignore `SELECT`, so this includes the logical DB number too. Fixture connections use their private test ID and cache name. Names are always logical inputs; `*` can match only inside that scope. Use separate Redis deployments or channel ACLs for separate trust boundaries. Configure Redis 7 ACL channel rules (`&pattern`) in addition to command grants; the managed storefront's GET/SET-only proxy is not a channel provider.

Inside `provide { std.sys.Host, std.tasks.PoolTasks }`:

```blood
let cache = senketsu.Cache { name: "sessions" }
let channels = cache.pubsub()?
let reader = channels.read()
let rooms = reader.psubscribe(["room:*", "notice:?"])?
defer rooms.close()
let listeners = channels.publish("room:1", 42i64)?
if rooms.next() is .Some(message) {
    let visits = message.decode<i64>()?
}
```

- `channels` offers `publish`, `subscribe` and `psubscribe`. `read()` and `read_primary()` return a copyable-by-cloning `CacheSubscriptions` handle with **only** `subscribe` and `psubscribe`. Ordinary calls borrow either handle. An optional `SENKETSU_CACHE__READ_SESSIONS` URL selects a reader for `read()`; absent means primary. It must use the same numbered DB and satisfy the same security profile. A configured invalid endpoint is not ignored. `read_primary()` stays on the primary. No automatic replica discovery or failover.
- For repeated writes use `conn.publish(channel, value)` on a direct connection or pooled lease; the group convenience method opens a short-lived connection. `conn.subscriptions()?`, `pool.subscriptions()` and the `CacheRead` inside WATCH (`read.subscriptions()?`) bind listeners to the same primary scope. Each subscription opens a separate socket, never consuming or repurposing a lease. Exact `subscribe(["room:1", "room:2"])` and Redis glob `psubscribe` take nonempty slices. All unique names must be acknowledged before return. Multiple distinct matching patterns can each contribute a delivery to the `u64` count.
- `next()` waits for the next message, including across idle periods longer than the request timeout. Call it in a scoped task to receive concurrently. Cancel the waiting task or use `with_timeout` for a bounded wait; interruption ends the subscription. `cancel()` stops a handle between waits. EOF, malformed or foreign data and cancellation close the socket and leave `next()` returning `.None`; resubscribe explicitly. Always `defer sub.close()` after opening: Blood requires the linear handle to be consumed, including on early returns. The connect and acknowledgment deadlines still apply. RESP2 arrays and RESP3 pushes use Blood's bounded Redis decoder.
- `message.channel` is the actual logical channel, `message.pattern` the matched logical glob or `.None`. Their UTF-8 display forms replace malformed sequences; `channel_bytes` and `pattern_bytes` preserve exact names. The `payload` is always the original `Vec<u8>`. `decode<T>()` supports text, binary, integers, floats, `bool` (`1` or `0`), optional values, `redis.Value` and `CacheJson<T>`. `decode_json<T>()` decodes a JSON body directly. Conversions are fallible and do not consume the message or the subscription. Implement `CacheArgument` and `CachePayload` for application-specific encodings.

`CacheBatch` queues typed publications alongside allowlisted commands on an existing connection. Nothing is sent until execution. Use `batch.pipeline_exec(mut conn)` for the strict pipeline contract above or `batch.transaction(mut conn)` for ordered transaction results. Drop the unsent batch to discard it. In WATCH, call `tx.publish(channel, value)?` to queue a publication on the current attempt; a conflict does not deliver it. Neither queue can subscribe. Raw `PUBLISH`, subscription commands, administrative and blocking verbs remain refused, including in compatibility pipelines.

```blood
let batch = senketsu.CacheBatch.new()
batch.command(["INCR", "visits"])
batch.publish("room:1", "updated")
let results = batch.transaction(mut lease.conn)?
```

## Cursor scans

Use the [scan group](cache_scan.blood) for [lazy Redis scans](https://encore.dev/docs/rs/primitives/redis#scanning). Keep the group and its owner alive until the last `next()`. The group is a Blood borrow, not another socket. For example, inside `provide { std.sys.Host }`:

```blood
let reader = sessions().read()?
defer reader.close()
let group = reader.scans()
let options = senketsu.ScanOptions.default().pattern("user:*").count(32)
let keys = group.scan<str>(options)
while keys.next() is .Some(item) {
    let logical_key = item?
    std.sys.Stdio.write_out("$logical_key\n")?
}
```

Here `sessions()` is a binding returning `senketsu.Cache { name: "sessions" }`. The [source analyzer](../../codegen/discovery/README.md) grants `read` for `.read()` and `.read_primary()`. Both return a read-only `CacheScanReader` supporting scans and stream reads with a bounded pool (default one slot, override with e.g. `.read(4)`). `.read()` prefers `SENKETSU_CACHE__READ_SESSIONS` if present. It must use the same database number and security profile. A malformed or unavailable reader is an error, not permission to retry elsewhere. `.read_primary()` always targets the primary. Use the latter for read-after-write; replicas may lag.

On a read/write `CachePool`, `pool.scans()` uses the primary pool. Each fetch borrows one lease and releases it **before** yielding. `conn.scans()`, `lease.conn.scans()` and `read.scans()` inside WATCH use the existing connection, including a test fixture's private prefix. The connection serializes wire requests but does not hold a lock while application code handles a result. Queues have no scan methods. The raw APIs still refuse all four verbs; none of these paths permits `KEYS` or unscoped `SCAN`.

| Method on `group` | Item |
| --- | --- |
| `scan<str>(options)` | Logical key, without the cache prefix |
| `hscan<(str, i64), str>("profiles", options)` | Field and value |
| `sscan<Vec<u8>, str>("members", options)` | Member bytes |
| `zscan<(str, f64), str>("leaders", options)` | Member and score; `redis.ScoredMember` also works |

The first type argument selects the result. The second, when required, encodes the aggregate's single key with `CacheArgument`, including `Vec<u8>` for non-UTF-8 keys. The key is prefixed exactly once even if it already looks physical. Use `CachePayload` scalars, pairs of them, `redis.Value`, or an application implementation of `from_payload` or `from_pair`. Use `Vec<u8>` rather than `str` for arbitrary key, member, field or value bytes. Conversions are per item, not per page.

Options are optional. `ScanOptions.default()` has neither a user glob nor a work hint. Clone options with `.clone()` before chaining overrides. Redis applies `MATCH` to logical key names, hash **fields** or members, never to hash values or scores. `COUNT` is a hint, not a page limit; zero is sent as supplied and Redis 7 rejects it. Use modest hints: Redis may still return a whole compact aggregate, and the driver's normal reply limits apply.

`CacheScan<T>.next()` performs no I/O until needed. It skips empty non-final pages and returns `.Some(.Ok(item))`, `.Some(.Err(error))` or `.None`. A conversion error consumes **one** item; call `next()` again to continue. A failed fetch (including malformed replies, wrong type, lost connection or full pool) yields one error, then `.None` permanently. A new scan starts at zero.

Dropping the iterator or calling `cancel()` between calls needs no server cleanup. Inside a native task, cancellation also interrupts a stalled poll and retires that connection. Construct the scan group inside the task; do not pass it across tasks. Explicitly close the reader or release your lease as usual.

Stable matching entries are returned at least once, possibly repeatedly. Entries added or removed during a scan may or may not be returned. There is no snapshot, deduplication, sorting or database-sized client collection. Make repeated work safe. See [Encore's cursor implementation](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/src/storage/redis/commands.rs#L966-L1201) and the [real Redis tests](cache_scan_tests.blood).

## Stream consumer groups

Use a [Redis stream](https://encore.dev/docs/rs/runtime/storage-redis-stream) when the application manages its own delivery cursor and pending entries. This is not a Redis channel or a Senketsu Pub/Sub subscription. In this example the stream and group are new:

```blood
let clients = sessions().pool(1)?
defer clients.close()
let lease = clients.acquire()?
defer lease.release()
lease.conn.xgroup_create_mkstream("orders", "workers", "0")?
let id = lease.conn.xadd("orders", "*", [("order", "42")])?
let waits = clients.blocking()
let deliveries = waits.xread_group_block("workers", "worker-1", ["orders"], [">"], std.time.millis(500), .Some(1))?
```

* Use `xgroup_create` for an existing stream or `xgroup_create_mkstream` to create a missing one. The group starts **after** the supplied ID. `"0"` includes all entries; `"$$"` in a Blood string sends Redis `$` (future entries only). Each stream has its own groups. Duplicate creation is a server error. `xgroup_setid` changes the cursor, not pending ownership. `xgroup_destroy` returns whether the group existed. `xgroup_createconsumer` reports whether the consumer was new.
* `xread(keys, ids, count)` returns immediately, strictly after the corresponding IDs, as `Vec<CacheStreamKey>`. Each `key` is logical, and `ids` holds the stream entries. `xread_group(group, consumer, keys, ids, count)` records delivery, so **requires write access**. Use `">"` for new deliveries or a numeric ID to revisit that consumer's pending history. A deleted or trimmed pending entry has `deleted = true` and no fields. Both reads accept an optional positive per-stream count; no new data yields an empty vector. Match keys to IDs one-for-one.
* `clients.blocking()` is a shareable target for scoped tasks. `xread_block(keys, ids, duration, count)` and `xread_group_block(group, consumer, keys, ids, duration, count)` open a **dedicated socket per call**, never a lease. Timeout returns `.None`; zero waits indefinitely, positive sub-millisecond waits use one millisecond. Cancel the task or use `with_timeout` to end the wait. The socket closes on every exit. A lost reply does not imply the group delivery failed: inspect pending entries first. The read-only handle from `.read()` or `.read_primary()` supports `xread`, `xpending`, `xpending_range`, `xinfo_stream`, length, ranges and `.blocking().xread_block(...)` but not group delivery or mutation.
* `xpending(key, group)` returns the count, optional first and last IDs and `(consumer, count)` pairs. `xpending_range(key, group, "-", "+", limit, consumer, min_idle_ms)` returns IDs, owners, idle milliseconds and delivery counts. The last two filters are optional. Use `"(ID"` for an exclusive start.
* If a consumer disappears, **claim before deleting it**. `xclaim(key, group, new_owner, min_idle_ms, ids)` returns only entries Redis transferred. For a sweep use `xautoclaim(key, group, new_owner, min_idle_ms, "0-0", count)` and continue from `next_stream_id` **even on an empty page** until `"0-0"`. Process `claimed` and account for `deleted_ids` (Redis 7); `invalid_entries` marks skipped nulls from older two-element replies. `xgroup_delconsumer` drops that consumer's remaining pending records and returns their number: they cannot then be claimed.
* After your effect succeeds, `xack(key, group, [id])` returns the number removed from pending. Repeating the ACK returns zero. It doesn't delete the entry or check the current owner. Make effects idempotent and set idle thresholds longer than normal processing time. Redis persistence and eviction settings still determine durability.
* `CacheBatch` and WATCH's `CacheTransaction` accept the [typed stream queue](cache_stream_queue.blood) and validated nonblocking `command` forms. Queued counts and maximum lengths use explicit options, e.g. `batch.xread_group("workers", "a", ["orders"], [">"], .Some(1))?`. Results are raw RESP values with stream names unprefixed. Do not queue a blocking read or try one on a lease.

## Limits and testing

Typed operations prefix **every** source and destination, including logical keys already resembling physical keys. `copy_key` does not accept Redis `DB` options; raw `COPY` remains disabled. The sorted-set stores accept only the exact source count, without trailing options. This is not full Encore parity: no typed blocking pops, scripts, cluster routing, general key-command replica selection or automatic call-site permission tracking.

Run `bin/senketsu test` for disposable Redis and PostgreSQL integration tests. To run only the cache tests after `bin/senketsu setup`, use Blood 0.0.25 and point `SENKETSU_CACHE_TEST_REDIS` at a disposable Redis 7 URL (`redis://127.0.0.1:PORT/0`, optionally `?protocol=2` for RESP2):

```sh
BLOOD_NO_VERDICT_CACHE=1 blood --frozen test --engine native \
  sdk/jobs/cache_tests.blood sdk/jobs/cache_typed_tests.blood sdk/jobs/cache_pubsub_tests.blood sdk/jobs/cache_scan_tests.blood \
  sdk/jobs/cache_stream*tests.blood
```
