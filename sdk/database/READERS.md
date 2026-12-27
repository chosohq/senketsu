# PostgreSQL readers

`Database.open()` and `Database.pool(n)` still use the writer binding. A reader
never falls back to a writer or to another reader. Configure each handle you use:

| `Database { name: "books" }` | URL variable | Target |
| --- | --- | --- |
| `db.read()` | `SENKETSU_DB__READ_BOOKS` | Primary or replica |
| `db.read_primary()` | `SENKETSU_DB__PRIMARY_BOOKS` | Primary only; a server in recovery is rejected |
| `db` | `SENKETSU_DB_BOOKS` | Existing writer |

The double underscore reserves the reader namespace. `reader.env_key()?` gives
the key. A read-only process needs no writer binding. If both are present, use
different logins and the same physical database name. Supply your own endpoints;
the SDK does not create replicas, choose a host or handle failover.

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
