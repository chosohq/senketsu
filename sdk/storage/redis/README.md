# Redis scripts

Declare a trusted script with `senketsu.storage.redis.Script.new(source)` or `Script.read_only(source)`. `source` is the exact Lua source supplied by the application. Pass every key through `key`: the SDK prefixes those arguments only. **It does not rewrite script text, keys assembled by Lua, or ARGV.** Never evaluate client-provided code or rely on a prefix as an authorization boundary.

```blood
let paid = ledger.script(transfer).key("account:ada").key("account:bob").arg(60i64).invoke<bool>()?
```

On a pool, a direct connection or `lease.conn`, name the invocation so that the target stays borrowed:

```blood
let call = conn.script(transfer)
call.key("account:ada")
call.key("account:bob")
call.arg(60i64)
let paid = call.invoke<bool>()?
```

`ledger` is a declared `senketsu.Cache`. Read handles from `read()` and `read_primary()` and the reading side of `watch` accept only `Script.read_only`. Each `key` and `arg` appends to its respective list. Collections flatten, except byte vectors which preserve a single binary value. The SDK's `ToRedisArgs` and `FromRedisValue` traits allow application conversions. Use `Option<T>` for nil. The server executes one command; this is not rollback of changes made before an error.

A call sends the hash first and retries once with source only on a `NOSCRIPT` reply. The SDK never retries a lost reply. A new call is a new execution. The server enforces read-only scripts. Errors include server text; do not expose diagnostics directly in a public response.

For `senketsu.CacheBatch` (pipeline or transaction) and the queue in a `watch` callback, use `release.prepare().key(job).arg(token).queue(mut tx)`. The bound queue gets a source call, not a speculative hash lookup. The existing batch result and error types retain the position of the reply. A rejected batch sends nothing.

## Local replay

Use a dedicated disposable Redis 7 loopback instance, with no other workloads. The server cases **flush that instance’s script cache**. Set `SENKETSU_REDIS_REFERENCE` to an external checkout of [Encore 31b2a0f](https://github.com/encoredev/encore/tree/31b2a0f537f8e9f6ff5349627692371ae14608b8), and `SENKETSU_REDIS_TEST_PORT` to the listener's unprivileged port. The native tests check the hashes of the original Rust fixture sources before extracting test inputs. Run `blood --frozen test --show-output sdk/storage/redis` and `blood --frozen test --show-output examples/hello/redis_script_tests.blood`. Repeat against the unmodified `encore-miniredis-server` with features `tls,lua,persistence` on its printed port.
