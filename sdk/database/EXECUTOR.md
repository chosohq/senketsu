# PostgreSQL queries

Start from the same `senketsu.Database` declaration or `.named` reference as
for [migrations](README.md). `db.executor(n)` is a lazy bounded writer pool.
`db.read().executor(n)` and `db.read_primary().executor(n)` use the
[reader bindings and admission checks](READERS.md), never the writer URL.
Construct a pool once and share it by borrowing. New types and errors live
in `senketsu.storage.postgres`.

```blood
let db = senketsu.Database.named("books").executor(4)?
defer db.close()
let rows = db.query_raw(r"UPDATE books SET available = $1::bool RETURNING id",
    [pg.Param.text("false")])?
defer rows.close()
while rows.next()? is .Some(row) {
    let id = row.try_get<i64>("id")?
    std.sys.Stdio.write_out("$id\n")?
}
let count = rows.rows_affected()
```

Run in `provide { std.sys.Host }` or request the `Connect` bundle and any
other services your code uses. Dependencies: `senketsu`, `pg`, and `sql`
for row projections. Keep the `defer` immediately after opening a linear
handle: Blood requires explicit cleanup even on an early error.

## Query and transaction boundaries

`Executor<DatabaseRef>`, `Executor<Connection>` and `Executor<Transaction>`
share the query methods. A helper can accept `Executor<T>` to work with all
three. The pool cannot prepare statements. Acquire a session for local
state; `conn.transaction()` uses that same session exclusively until the
transaction ends. `db.transaction()` takes one session from the pool.

```blood
let conn = db.acquire()?
defer conn.close()
let by_id = conn.prepare(r"SELECT title FROM books WHERE id=$1")?
let tx = conn.transaction(.{ isolation: .Some(.Serializable) })?
{
    errdefer tx.close()
    let row = tx.query_one(by_id, [pg.Param.text("7")])?
    let title = row.try_get_at<str>(0)?
    std.sys.Stdio.write_out("$title\n")?
}
tx.commit()?
```

`commit()` and `rollback()` consume the transaction. `close()` also rolls
back an unfinished transaction. Use `defer tx.close()` for an always-rollback
scope. An aborted transaction cannot be committed. `TransactionOptions`
preserves isolation, optional read-only mode and deferrability. Requesting
read-write on a reader is a caller error.

- `query` collects; `query_opt` and `query_one` distinguish zero and excess
  rows. Pass a single trusted statement and separate `pg.Param` values.
  These methods support DML; the older raw `senketsu.query_opt<T>` continues
  to wrap a SELECT under `LIMIT 2`.
- `query_raw` and `query_typed_raw` return a `RowStream`. Call `next()` or
  `for_each` (return `false` to stop). Column metadata is available before
  reading. Decode by name, position, or `row.decode<T>()` for
  `@derive(sql.Row)`; NULL requires an optional field. Results use PostgreSQL
  text format and the existing Blood `sql.Val` conversions.
- `query_typed` collects. The typed methods require a nonzero OID for each
  `pg.Param.ext(oid, binary, bytes)`. Use `query_typed_iter(sql)` with a
  closure returning `Option<pg.Param>` for a source without a known length.
  These bind in one extended-query exchange, not a separate prepare trip.
- `prepare` infers types and `prepare_typed` accepts OIDs. A statement and
  its clones expose `params()` and `columns()`. Only the acquiring connection
  and its transactions can use the statement. PostgreSQL retains it until
  the session resets. Never pass a prepared statement to the pool.
- `execute` and `execute_raw` drain without collecting, returning the last
  unsigned count in `CommandComplete` (zero if absent). This includes the
  result count for `SELECT` in the
  [pinned driver](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore-postgres/tokio-postgres/src/query.rs#L272-L319),
  despite the SDK comment saying zero.
- `simple_query` returns text-format `pg.QueryResult` batches;
  `batch_execute` discards rows. Multiple trusted statements are allowed
  here only. Never interpolate untrusted values. Use raw `pg.Conn` for COPY.

## Completion, errors and recovery

A stream reads backend frames incrementally. Even after the last data row,
`rows_affected()` is `None` until a successful end of the response. It stays
absent on error, interruption or cancellation. Server buffering still matters:
PostgreSQL can materialize `RETURNING` internally before sending the first
row. This client does not reconstruct, paginate or replay the statement.

The stream owns one slot until exhaustion, failure or cleanup. A full pool
refuses immediately. `cancel()` sends a separate PostgreSQL cancellation
request and discards the connection. `close()` does the same best-effort if
unread. An abandoned stream invalidates its pinned session; acquire again.
Cancellation cannot undo an already committed change. Put related writes
in a transaction and commit only after exhausting the stream. Clean idle
leases run `DISCARD ALL` before reuse. Open transactions, lost readiness
and failed resets retire the connection.

`Error.Database` carries `DatabaseError` with typed `code`, raw `sql_state`,
severity, primary message and boxed optional diagnostics. Unknown server
states are `ErrorCode.Other`, not `Error.Other`. Caller mistakes, including
incompatible prepared parameter OIDs, are `Error.Other`; cardinality uses
`NoRows` and `TooManyRows`. `error.database_error()` also adapts the legacy
`senketsu.QueryError`. `ErrorCode.all()` lists the 14 categories. Optional
details and even server messages may contain application data; do not
forward them to public callers.

In a managed service the launcher must supply a checked per-process
projection of the app's database uses. A URL alone grants nothing. The
executor rechecks service, instance, worker and exact read or write use;
an available mounted workload can only narrow access. This is not a
replacement for PostgreSQL authorization or a new user configuration file.
Native service discovery, Test-scoped routing and cluster provisioning
are separate launcher responsibilities. The legacy source scanner does
not recognize a direct writer `executor` call.

Use dedicated trusted endpoints. TLS and SCRAM use the pinned Blood codecs;
the [external profile](../../deploy/secure/README.md) still requires a
checked loopback provider. For live tests, set `SENKETSU_DB_SDK_TEST` to a
disposable PostgreSQL 17 database with a role that can create temporary
roles and run the contention tests, then run
`blood --frozen test -k 'postgres executor'`.
