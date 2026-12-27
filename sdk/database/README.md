# PostgreSQL

Set `SENKETSU_DB_ORDERS` to a PostgreSQL URL for an existing database. Resource names use lowercase ASCII letters, digits and underscores, start with a letter, end with a letter or digit, and have at most 63 bytes. `db.env_key()?` returns the environment key, never its value.

See [readers](READERS.md) for separate read-only identities, primary-only reads and [opt-in replica failover](READERS.md#replica-routing). Writer bindings never participate in reader failover.

Inside `provide { std.sys.Host }`, migrate before serving traffic, then share one bounded pool across handlers:

```blood
let db = senketsu.Database { name: "orders", migrations: "./migrations" }
let applied = db.migrate()?
let pool = db.pool(8)?
defer pool.close()
provide { sql.pg.Pooled(pool) } {
    let changed = sql.exec("UPDATE orders SET status = $1 WHERE id = $2", [sql.text("paid"), sql.int(7)])?
    let status = sql.scalar<str>("SELECT status FROM orders WHERE id = $1", [sql.int(7)])?
}
```

Use `sql.query_one<T>` or `sql.query_as<T>` with `@derive(sql.Row)` for records. For a dedicated `pg.Conn`, use `let conn = db.open()?` and `defer conn.close()`. Use `conn.tx`, `conn.listen` and `conn.notify` directly. For a short transaction on the pool, use `let lease = pool.acquire()?`, `defer pool.release(move lease)` and `lease.conn.tx`. Do not return a listening connection to the pool. The Blood dependencies are `pg`, `sql` and `sql.pg`; Blood 0.0.25's TLS and SCRAM implementations are pre-alpha, not for production.

Local pooled connections use a 15-second PostgreSQL statement timeout and a 5-second lock timeout unless the supplied URL sets `options`. These are server-side limits, not network deadlines. Dedicated connections and migrations do not inherit these pool defaults. The [external profile](../../deploy/secure/README.md) sets the timeouts on the runtime role, requires a loopback PgBouncer URL with no password and checks for a TLS client identity on dedicated connections. For a raw pool call `senketsu.verify_database_provider(mut lease.conn)?` when checking readiness.

## Migrations

`migrations` is relative to the process working directory unless absolute. Omit it to skip migrations. Use trusted UTF-8 scripts, for example `2_create_orders.up.sql` and `10_index_orders.up.sql`. Numeric versions must be unique and fit a nonnegative PostgreSQL `bigint`; zero padding is allowed. Both runners return the number applied, verify recorded versions, names and server-computed SHA-256 digests in `senketsu_internal.migrations`, and refuse an outstanding dirty marker for that resource. Restore modified or missing applied files and append a higher version. The migration role needs schema creation rights.

**Default: `db.migrate()?`** takes a transaction advisory lock and applies all pending scripts and history rows in one transaction. A failed batch rolls back and can be retried without repair. Down files are ignored. Keep scripts transaction-safe: omit transaction control and commands such as `CREATE INDEX CONCURRENTLY`.

### Opt-in per-file migrations

Use `let applied = db.migrate_per_file()?` **instead of** `migrate()` for the sequential PostgreSQL failure behavior in [Encore's Rust guide](https://encore.dev/docs/rs/primitives/databases#migrations). A session advisory lock on the same key covers the entire run. Use a dedicated connection or session pooling with session reset on disconnect, never transaction pooling. Use PostgreSQL's default `READ COMMITTED` isolation so waiting transactions see the previous runner's updates. Keep files fixed during a run. Scripts must not manipulate the lock or Senketsu's internal tables. Upgrade every runner before opting in: older binaries do not check dirty markers.

All three writers (atomic, per-file and repair) use [nonblocking advisory probes](https://www.postgresql.org/docs/17/functions-admin.html#FUNCTIONS-ADVISORY-LOCKS). A blocking `SELECT pg_advisory_lock(...)` can hold the old snapshot that the lock owner's [`CREATE INDEX CONCURRENTLY`](https://www.postgresql.org/docs/17/sql-createindex.html#SQL-CREATEINDEX-CONCURRENTLY) needs to finish. On a busy reply, Senketsu ends the empty probe transaction before waiting and checks again on an idle connection. Upgrade **all contenders** before running concurrent indexes. A busy reply is not an error: no failed query or migration is retried. The key and lock lifetimes are unchanged, but admission isn't FIFO.

After the first busy reply the SDK reads the shortest nonzero `lock_timeout`, `statement_timeout` or `transaction_timeout` (where supported) from `pg_catalog.pg_settings`. It applies that budget from the first probe using a monotonic clock. Expiry reports a Senketsu lock-wait error with the corresponding PostgreSQL code (`55P03`, `57014` or `25P04`). With all three disabled, admission can wait indefinitely. These limits do not establish a network deadline.

For each pending version, Senketsu commits an attempt in `senketsu_internal.dirty_migrations`, sends the file as **one** simple-query batch, then commits the clean history insert and marker removal together. If 2 succeeds but the second statement of 10 fails, 2 stays applied and 10 stays dirty. PostgreSQL rolls back the implicit batch, **not** effects already committed by a script. A standalone `CREATE INDEX CONCURRENTLY` can run; combining it with another statement in an implicit transaction cannot. Don't leave a transaction open, roll it back or prepare it: these outcomes do not count as success.

1. Stop competing runners and inspect `db.dirty_migration()?` (`Option<DirtyMigration>`). A marker may also mean a batch committed but publication failed. Check the actual schema and data, not just the error. Never automatically retry or clear on startup.
2. Restore the database to the last clean version, undoing any committed or partial effects yourself. Keep the reviewed marker, correct the failed SQL **under the same filename**, and leave the applied prefix untouched.
3. Call `db.repair_migration(reviewed)?` with that `DirtyMigration`. This only removes the matching attempt, checking resource, version, filename, original digest, attempt ID and applied history under lock. A fresh failure, even with identical SQL, requires a new review. Then call `db.migrate_per_file()?` separately to retry.

This is an **up-only** SDK mode, not an importer for `public.schema_migrations` or a CLI implementation of down, target or arbitrary force. It accepts regular `<digits>_<description>.up.sql` files, ignores unrelated names and never executes `.down.sql`. Duplicate directions fail; a version with only a down file stops the run at that version, before marking it. The [v2.0.6 parser](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/migrations.rs#L225-L247) also recognizes other extensions. Unlike Encore's version-only tracker, Senketsu rejects edits and backfills in the clean prefix.

Stable sources: [CLI file pairing](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/infra/postgres/setup.rs#L693-L755), [dirty protocol](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_migrate/src/migrate.rs#L185-L228), [PostgreSQL backend](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_migrate/src/database/postgres.rs#L144-L181) and [recovery test](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_migrate/tests/postgres.rs#L156-L189). Run `bash tests/postgres-migrations.sh` after `bin/senketsu setup` for the disposable PostgreSQL restart, recovery and contention fixture.

## Development explorer

`senketsu.explore(mut conn, body, allow_sql)` expects an idle connection to the database already selected and validated by the HTTP handler. Use a separate, least-privileged connection for trusted local development only. It returns JSON with `columns`, `rows`, `total` and `error`. Set `allow_sql` to `false` for public table browsing and structure only. Enabling it also allows parameterized single-row inserts and one read-only cursor query per request. Read-only SQL is **not** an isolation boundary for functions and session effects.

Pages default to 50 rows and cap at 200, with a maximum offset of 1,000,000. Requests cap at 1 MiB; statements time out after five seconds. To run the live integration tests, point `SENKETSU_DB_SDK_TEST` at a **disposable** database and run `BLOOD_NO_VERDICT_CACHE=1 blood test`.
