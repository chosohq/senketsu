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

`migrations` is relative to the process working directory unless absolute. Omit it to skip migrations. Name files `2_create_orders.up.sql`, `10_index_orders.up.sql`, etc. Numeric versions must be unique; zero padding is allowed. Down files are ignored. Scripts must be UTF-8, trusted and transaction-safe; omit transaction control and commands such as `CREATE INDEX CONCURRENTLY`.

`migrate()` returns the number applied. It serializes runners using a PostgreSQL transaction advisory lock, verifies the file names and SHA-256 digests in `senketsu_internal.migrations`, then applies pending scripts as one transaction. PostgreSQL computes the checksum over the script's UTF-8 bytes. Restore modified or missing files and append a higher version. The migration role needs schema creation rights.

## Development explorer

`senketsu.explore(mut conn, body, allow_sql)` expects an idle connection to the database already selected and validated by the HTTP handler. Use a separate, least-privileged connection for trusted local development only. It returns JSON with `columns`, `rows`, `total` and `error`. Set `allow_sql` to `false` for public table browsing and structure only. Enabling it also allows parameterized single-row inserts and one read-only cursor query per request. Read-only SQL is **not** an isolation boundary for functions and session effects.

Pages default to 50 rows and cap at 200, with a maximum offset of 1,000,000. Requests cap at 1 MiB; statements time out after five seconds. To run the live integration tests, point `SENKETSU_DB_SDK_TEST` at a **disposable** database and run `BLOOD_NO_VERDICT_CACHE=1 blood test`.
