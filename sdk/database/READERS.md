# PostgreSQL readers

`Database.open()` and `Database.pool(n)` still use the writer binding. A reader
never falls back to a writer. By default it uses only its own URL:

| `Database { name: "books" }` | URL variable | Target |
| --- | --- | --- |
| `db.read()` | `SENKETSU_DB__READ_BOOKS` | Primary or replica |
| `db.read_primary()` | `SENKETSU_DB__PRIMARY_BOOKS` | Primary only; a server in recovery is rejected |
| `db` | `SENKETSU_DB_BOOKS` | Existing writer |

The double underscore reserves the reader namespace. `reader.env_key()?` gives
the key. A read-only process needs no writer binding. If both are present, use
different logins and the same physical database name. Supply your own endpoints.
To opt in to ordered failover, use [replica routing](#replica-routing).

## Server setup

Give the reader its own login. For example, in a new PostgreSQL 17 database
`books`, after creating the table as a separate owner:

```sql
CREATE ROLE books_reader LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
ALTER ROLE books_reader IN DATABASE books SET default_transaction_read_only = on;
GRANT CONNECT ON DATABASE books TO books_reader;
GRANT USAGE ON SCHEMA public TO books_reader;
GRANT SELECT ON public.books TO books_reader;
```

Provision authentication separately. Do not put credentials in SQL files or
logs. Grant SELECT only on required objects, including after migrations. Do not
grant roles, ownership, schema creation or write privileges to this login. Check
grants to `PUBLIC` too. Reader URLs cannot set startup `options`.

In the [external profile](../../deploy/secure/README.md), configure a dedicated
reader provider with the reader identity, session pooling, role-level timeouts
and a passwordless URL such as
`postgres://books_reader@127.0.0.1:6433/books?sslmode=disable`. The same
provider verification as on writer connections applies. Do not route this to a
writer provider or expose its loopback listener. Blood's local TLS and SCRAM
are pre-alpha, not a production authentication boundary.

## Querying

Define a row with `@derive(sql.Row)` and use bound `pg.Param` values. In a host
scope, for a type `Book` with `id: i64`, `title: str` and `note: Option<str>`:

```blood
let db = senketsu.Database { name: "books" }
let readers = db.read().pool(8)?
defer readers.close()
let lease = readers.acquire()?
defer readers.release(move lease)
let book = senketsu.query_opt<Book>(mut lease.conn,
    r"SELECT id, title, note FROM public.books WHERE id = $1",
    [pg.Param.text("7")])?
```

`senketsu.query_one<T>` and `senketsu.query_opt<T>` also work on a dedicated
`pg.Conn` or inside `conn.tx`. Pass one trusted SELECT or other subquery
without a trailing semicolon. The SDK executes it under an outer `LIMIT 2`;
this bounds rows returned, not server work or individual field sizes.

| Rows | `query_one` | `query_opt` |
| --- | --- | --- |
| 0 | `QueryError.NoRows` | `.None` |
| 1 | `T` | `.Some(T)` |
| 2 or more | `QueryError.TooManyRows` | `QueryError.TooManyRows` |

Columns map by name. Use `Option` for nulls. Booleans, integers, floats and
`bytea` decode to the corresponding SQL values; other types use PostgreSQL text
output. A mismatched row fails with `QueryError.Decode`. PostgreSQL errors
remain available under `QueryError.Postgres`, including the server SQLSTATE.
Use the [existing driver APIs](README.md) for DML, scripts and full result sets.

## What is checked

`reader.open()?` opens a dedicated connection; close it with `defer conn.close()`.
`reader.connection_string()?` **connects and checks first**, closes the probe,
and returns the configured URL as `std.Redacted<str>`. Call `.expose()` only
when passing it to a trusted driver. This is not a continuously verified lease.

`reader.pool(n)?` is lazy. The SDK checks each session on open and each pool
checkout, including reuse. The check queries PostgreSQL for the database,
session and effective login, current and default read-only settings, role flags,
memberships and database, schema, persistent relation, column and sequence
privileges. It ignores PostgreSQL's built-in writable `pg_settings` view for
session settings. A failed checkout discards the connection. Local pooled
sessions use the writer pool's 15-second statement and 5-second lock limits.

Ordinary writes fail with `25006`. The read-only default alone is **not**
authorization: users can change session settings. PostgreSQL ACLs must deny
writes even then. Review executable functions (especially `SECURITY DEFINER`),
extensions, temporary objects and external side effects separately. Session
checks cannot prevent later grant changes or protect an untrusted SQL console.
Use `readers.discard(move lease)` rather than release after session-specific
changes such as `LISTEN`.

`conn.tx` commits on success and rolls back on failure. Closing a connection
with an uncommitted transaction abandons it. Returning a non-idle lease closes
the connection instead of reusing it. `bin/senketsu test` checks these contracts
against disposable PostgreSQL 17, including an unprivileged login, a fresh
connection using the exported URL and a write retry after disabling the default.

## Replica routing

`with_replicas()` reads the handle's binding above plus
`SENKETSU_DB__REPLICAS_BOOKS`, a JSON array of **one to three** additional
reader URLs (16 KiB total). The variable alone changes nothing. For example,
with three separate loopback providers using session pooling:

```sh
export SENKETSU_DB__READ_BOOKS='postgres://books_reader@127.0.0.1:6432/books?sslmode=disable'
export SENKETSU_DB__PRIMARY_BOOKS="$SENKETSU_DB__READ_BOOKS"
export SENKETSU_DB__REPLICAS_BOOKS='["postgres://books_reader@127.0.0.1:6433/books?sslmode=disable","postgres://books_reader@127.0.0.1:6434/books?sslmode=disable"]'
```

```blood
provide { std.sys.Host, std.tasks.PoolTasks } {
    let db = senketsu.Database.named("books")
    let readers = db.read().with_replicas()?.pool(8)?
    defer readers.close()
    let lease = readers.acquire()?
    defer lease.release()
    let book = senketsu.query_opt<Book>(mut lease.conn,
        r"SELECT id, title, note FROM public.books WHERE id = $1",
        [pg.Param.text("7")])?
}
```

- `read().with_replicas()?` tries the list in order, requiring a server in
  recovery for each list entry. If none qualifies it tries `__READ` under its
  ordinary primary-or-replica contract. Reads can lag writes.
- `read_primary().with_replicas()?` tries `__PRIMARY` first, then the list in
  order. Every connection must be **out** of recovery. A promoted standby
  can qualify; a standby still replaying WAL cannot.
- `.open()?` pins a dedicated connection. `.connection_string()?` returns a
  redacted copy of the selected URL after a probe, not a routed driver.
  An external driver must set its own deadlines and verify its own session.
- `.pool(n)?` consumes the route and creates one lazy pool capped at `n` across
  all nodes. A full pool fails immediately with `sql.Error.Busy`. The pool
  rechecks a warm connection first and replaces expired sessions on checkout
  after 30 seconds. `lease.release()` returns only idle sessions;
  `lease.discard()` closes a session after changes such as `LISTEN`.

The SDK validates the entire list before dialing. Each URL carries its own
credentials; the SDK never copies a password to another endpoint. Use distinct
host/port pairs, the same reader login, physical database, password presence and
`sslmode` as the handle, and no startup `options`. Use IPv4 literals to avoid
unbounded DNS resolution. Set `sslmode=require` or, on `127.0.0.1` only,
`sslmode=disable`. The external profile still requires passwordless loopback
providers and verifies the upstream TLS authentication mode. Construct a new
route after changing configuration or rotating credentials. Security profile
or authentication mode changes invalidate the existing route.

An acquisition makes at most one connection attempt per configured endpoint.
Each has a one-second driver startup budget (overrides `connect_timeout`) and
a separate one-second cooperative deadline for the provider, reader and
recovery checks. Scheduling and cancellation can add latency. Unavailable
connections, shutdown, connection exhaustion, probe timeouts and the wrong
recovery state can advance to the next endpoint. Authentication, TLS,
identity and grant failures stop the acquisition. These errors omit URLs and
server diagnostics. **No application SQL is retried.** A query or transaction
failure after checkout stays with its caller.

Operators must provision replication and trusted endpoints, monitor lag,
fence the old primary and promote or reconfigure nodes. A database name, login
and recovery check cannot prove cluster lineage or detect split brain. This is
not discovery, load balancing, automatic promotion or a cloud failover service.
`bash tests/replicas.sh` runs the database tests with disposable PostgreSQL 17
containers, a streaming standby, a connection outage and manual promotion.
