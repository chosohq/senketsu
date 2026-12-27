# Redis and UTC jobs

Both declarations use names matching `[a-z][a-z0-9-]*`. The snippets below run inside a Blood `provide { std.sys.Host }` scope. Handle `senketsu.CacheError` and `senketsu.JobError` at the call site.

## Redis

Set `SENKETSU_CACHE_USER_SESSIONS` to a `redis://` or `rediss://` URL for `user-sessions`. Physical keys have the `senketsu:user-sessions:` prefix. See [namespaces and optimistic transactions](REDIS.md) before upgrading; unprefixed entries are not migrated. Blood's TLS implementation is pre-alpha and unaudited.

```blood
let cache = senketsu.Cache { name: "user-sessions" }
let clients = cache.pool(4)?
defer clients.close()
let lease = clients.acquire()?
defer lease.release()
let visits = lease.conn.incr("visits:ada", 1)?
let fresh = lease.conn.set_nx("lock:refresh", "worker-1", 30)?
lease.conn.set_json<Vec<i64>>("recent", [visits], 300)?
let recent = lease.conn.get_json<Vec<i64>>("recent")?
```

Create the pool once. It opens sockets on demand, reuses healthy connections and fails immediately with `PoolFull` at capacity. `clients.stats()` exposes occupancy and reuse counts. For a single reusable connection use `let conn = cache.connect()?` and `defer conn.close()`. Read and write timeouts default to 5 seconds. Reconnect after `is_closed()`; writes are never automatically retried.

- `set`, `set_nx` (only if absent), `set_xx` (only if present) and `set_json` take a TTL in seconds; `0` stores without expiry. Conditions and expiry use one atomic `SET`.
- `get` and `get_json<T: std.Json>` return `.None` on a miss. Malformed JSON fails with `InvalidJson`. `ttl` returns seconds, `-1` for persistent or `-2` for absent. `expire` changes expiry and `del` removes a key.
- `command(["HGET", "profile", "name"])` returns a `redis.Value`. For [one non-atomic batch](REDIS.md#pipelines), use `pipeline_exec([["INCR", "a"], ["GET", "b"]])` for whole-batch preflight and one `CachePipelineError` on failure. The existing `pipeline` sends valid neighbors of refused commands and returns per-slot `Result`s. `transaction` preflights the same input and uses `MULTI`/`EXEC`. Queue errors discard the transaction; execution errors do not roll back other Redis commands.

To run the integration tests against a disposable Redis instance, set `SENKETSU_CACHE_TEST_REDIS` to its URL and run `BLOOD_NO_VERDICT_CACHE=1 blood test sdk/jobs` from the workspace root.

## Jobs

For missed-run recovery and competing replicas, use [PostgreSQL-backed durable jobs](DURABILITY.md). The in-memory runner below does not persist its cursor across restarts.

```blood
let job = senketsu.Job { name: "refresh", path: "/internal/refresh", schedule: "1h30m" }
let runner = senketsu.JobRunner.start([job.clone()], false, std.sys.Clock.wall().ns)?
```

Use a positive interval of hours and minutes dividing 24 hours evenly (`45m`, `6h`, `1h30m`) or five UTC cron fields (`0 9-17 * * MON-FRI`). Intervals start at midnight UTC. Cron supports lists, ranges, steps, named months and weekdays, and Sunday `0`. `job.validate()` checks the declaration. `job.next_due(after_ns)?` returns the next UTC Unix nanosecond timestamp strictly after `after_ns`.

Keep the runner alive. Its second argument is `local`: `true` schedules only jobs with `run_in_local: true`. On each poll, call `runner.take_due(std.sys.Clock.wall().ns)` and deliver each `JobRun` with `run.dispatch() { request => deliver(request) }`. Supply a `deliver` function returning `true` on success. A late poll coalesces missed occurrences into one run per job. The runner is in memory; it does not coordinate replicas or persist downtime.

`job.manual("operator-run-42")?` produces a run even when local scheduling is off. Give each manual run a distinct nonempty, printable ASCII ID without spaces; reuse it to replay. Dispatch tries up to three times, waiting 100 then 200 ms. All attempts keep the same `execution_id`, `path` and `trigger` (`scheduled` or `manual`); `attempt` starts at 1. Deduplicate work by execution ID.
