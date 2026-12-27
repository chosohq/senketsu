# ClickHouse over loopback

Use an existing, isolated ClickHouse database. `ClickHouse` posts to `127.0.0.1` only (default port `8123`); it accepts no URL, password or certificate. For a remote database, supply a trusted local proxy that handles authentication, TLS, authorization and network isolation. Use separate migration and runtime identities. Preserve ClickHouse response headers, disable proxy retries and redirects, and do not log query strings (they include bound values).

```blood
@derive(std.Json)
priv struct Event {
    id: u64,
    label: str,
}

priv fn events() -> Vec<Event> fails { senketsu.ClickHouseError } {
    provide { std.sys.Host, senketsu.OpenSsl, http.LiteralLookup,
        http.ClientFetch(http.ClientFetchConfig { allow_http: true, allow_private_ips: true }) } {
        let db = senketsu.ClickHouse { name: "analytics", migrations: "./migrations" }
        let _ = db.migrate()?
        db.query<Event>("SELECT id, label FROM events WHERE id = {id:UInt64}", [("id", "2")])?
    }
}
```

Run migrations once before serving, not per request. For example, `002_create.up.sql` could contain `CREATE TABLE events (id UInt64, label String) ENGINE = MergeTree ORDER BY id;` and `10_seed.up.sql` could contain `INSERT INTO events VALUES (2, 'first');`.

`query<T>` keeps its buffered `std.Json` result and `ClickHouseError`. For incremental reads and exact cardinality use [`prepare`](#streaming-reads). Both read paths send `readonly=2`; omit `FORMAT`. `exec` expects a statement without a result set, for example `db.exec("INSERT INTO events SELECT 3, {label:String}", [("label", "third")])?`. Use trusted SQL and server-bound scalar parameters, never interpolated user input. `readonly` is not a substitute for server permissions. There is no persistent session, transaction, automatic retry or server provisioning.

One call uses one HTTP POST: at most 256 KiB SQL, 32 parameters, an 8192-byte URL, 4096 result rows and 1 MiB of response data. The server execution setting is 10 seconds; the client timeout is 15 seconds. A failed request is **not** proof that a write did not run.

## Migration and recovery

`migrate()` returns the number of new files applied. An omitted directory disables migration. Paths are relative to the process working directory unless absolute. Use a trusted, immutable directory of regular UTF-8 files named `<digits>_<description>.up.sql`. Versions sort numerically; leading zeros are allowed, duplicates are not. Nonmatching and down files do not run. Allow up to 1024 files, 256 KiB and 256 statements per file, 16 MiB total. Separate statements with semicolons. The splitter understands quoted strings and identifiers, line comments and non-nested block comments; do not use heredocs or inline `FORMAT` payloads.

Use one server and one database per history. Reserve `schema_migrations` and `senketsu_migration_lock` for this runner. It acquires an exclusive table name, checks every recorded sequence, file name and OpenSSL SHA-256 checksum, then appends a dirty row **before** executing each new file. Statements run separately with `mutations_sync=1`, `alter_sync=1` and synchronous inserts. Only after all succeed does it append a clean row. Never replace, reorder or remove applied files; append higher versions.

If migration stops:

1. Stop other runners. Inspect `SELECT * FROM schema_migrations ORDER BY seq`, the original files and the actual schema and data. `Statement` reports a version and one-based statement index. Earlier statements can persist. Restore missing or edited files.
2. A crash or uncertain response may leave the lock table. Only after verifying that no runner or outstanding query is active and that this is the reserved empty lock table, an administrator can release it with `DROP TABLE senketsu_migration_lock SYNC`. Do not delete migration history to unlock a deployment.
3. If the last row is dirty, manually complete and verify the intended changes. Then explicitly call `db.confirm_migration(11)?` for the affected version. It requires the same dirty version and unchanged files, and **only appends a clean marker**. It does not verify your repair, execute SQL from the file, undo changes or apply later versions. Call `migrate()` separately to continue.

## Streaming reads

`prepare` creates an owned read request. Nothing connects until a fetch runs. Each fetch opens **one** independent HTTP POST to the configured loopback port. The SDK uses Blood's pull-based `http.HttpStream`, not the buffering `http.ClientFetch` layer. It requests `RowBinaryWithNamesAndTypes`, parses the column header and then pulls bounded chunks as needed. `std.sys.Host` supplies the required network, poll and clock effects.

```blood
@derive(senketsu.ClickHouseDecode)
priv struct Hit {
    id: u64,
    @senketsu.ClickHouseDecode(rename: "kind")
    label: str,
    score: Option<i32>,
}

priv fn hits(db: senketsu.ClickHouse, kind: str) -> Vec<Hit>
    needs { std.sys.Net, std.sys.Poll, std.sys.Clock } fails { senketsu.ClickHouseFetchError } {
    db.prepare("SELECT kind, id, score FROM hits WHERE kind = {k:String} ORDER BY id")
        .param("k", kind).setting("max_threads", "1").fetch_all<Hit>()?
}

priv fn first_id(db: senketsu.ClickHouse, id: str) -> Option<u64>
    needs { std.sys.Net, std.sys.Poll, std.sys.Clock } fails { senketsu.ClickHouseFetchError } {
    let rows = db.prepare("SELECT id, kind FROM hits ORDER BY id").query_id(id).fetch<senketsu.ClickHouseRow>()?
    defer rows.close()
    let .Some(first) = rows.next()? else { return .None }
    .Some(first.try_get<u64>(.Name("id"))?)
}
```

| Method on a prepared read | Result |
| --- | --- |
| `fetch<T>()` | Linear `ClickHouseStream<T>` with borrowed `columns()` and `query_id()` available before the first row. |
| `fetch_first<T>()` | `Option<T>`; stops after the first row without checking the tail. This is a Senketsu convenience. |
| `fetch_optional<T>()` | `Option<T>`; returns `TooManyRows` for a second row. |
| `fetch_one<T>()` | `T`; returns `NoRows` for zero, `TooManyRows` for more than one. |
| `fetch_all<T>()` | `Vec<T>` in response order. An error discards the partial result. |

Use `defer rows.close()` immediately after acquiring a stream. Blood checks that the linear handle is consumed on every structured exit. `next()?` yields `Some(row)` or stable `None` at EOF. A conversion failure consumes that row only; if handled locally you can continue. Wire, server and transport errors end the stream and release the connection. For a scoped scan, `rows.for_each { row => ...; true }?` consumes the handle itself: return `false` to stop, and do not also defer `close`. Single-result helpers project the first row and check the second on the wire, so an incompatible *second* projection cannot mask `TooManyRows`.

Closing an unfinished read disconnects its own socket. The server receives `readonly=2` and `cancel_http_readonly_queries_on_client_close=1`; no second request or shared cancellation ID is needed. `rows.cancel()` aborts without consuming the handle; the next `next()` reports `Canceled` once. Still close the handle. A proxy must stream without buffering, preserve `X-ClickHouse-*` headers and propagate disconnects immediately. A completed query cannot be undone. **No write cancellation is implied.**

`param` uses the same NUL-free string bindings as `query`; the SQL placeholder determines the server type. An optional `query_id` must be nonblank, without CR, LF or NUL. Omit it to let the server choose. `setting` accepts up to 32 distinct lowercase setting names; unknown settings go to ClickHouse. Connection, identity, session, HTTP/format, read-only and safety settings are reserved. `max_execution_time` may tighten the limit to 1–10 whole seconds. The existing SQL, URL, parameter, time, row and response ceilings still apply, **including** across chunks. A result header may have up to 4,096 columns. The decoder allows 128 type/value levels, 65,536 nested child slots per row, and 1 MiB per row of copied enum/zone labels. `fetch_all` additionally caps the sum of per-row header bytes and copied labels at 16 MiB. Use a narrower projection or a streaming consumer for wide results.

### Rows and errors

- Use `ClickHouseRow` for runtime inspection. `columns()` pairs each name and original `type_name` with its parsed `ClickHouseType`. `values()` borrows ordered `ClickHouseValue`s; `into_values()` consumes the row. `try_get<T>(.Index(0))` or `.Name("id")` checks a zero-based index or the first exact name. Missing columns are `InvalidArgument`, incompatible targets are `Decode`. `get` asserts on either error; do not use it for an untrusted schema. `row.deserialize<Hit>()?` uses the same conversion as a typed fetch.
- Derived structs and maps match column names. Attributes support `rename` and `alias`. Tuples (1–16 elements) require exact positional arity. Scalars need one column. `ClickHouseJson<T>` adapts existing `std.Json` records via its `value` field. `ClickHouseDecode` is the native codec trait; unlike Rust's sealed `FromRow`, a Blood application may implement its own conversion.
- Integers are range checked. Wide integers retain exact text and support `std.bigint.BigInt`; use `str` or `std.json.Number` for exact decimals. Strings are bytes on the wire: `Vec<u8>` preserves binary, `str` requires UTF-8. Use `Option<T>`, `Vec<T>`, tuples or positional records, and maps for corresponding column values. Enum labels can map to derived unit variants. UUIDs and addresses support text and native targets. Dates support `std.time.Date`; timestamps decode to UTC `std.time.Timestamp`, RFC 3339 `str`, whole Unix seconds or fractional seconds. JSON columns retain their text and support typed records and `std.json.Value`; typed decomposition is limited to depth 64 and 65,536 nodes. Cast `Dynamic` columns and finalize aggregate states before reading.
- Handle `ClickHouseFetchError` explicitly. `Server { code, name, message }` exposes the ClickHouse exception, including a late exception after streamed rows. `code()` is `None` for client errors such as `Unavailable`, `Decode`, `InvalidArgument`, `TooLarge`, and `Canceled`. A server message can contain SQL or data; map it to a safe application error rather than returning or logging it verbatim.

## Verification

After `bin/senketsu setup`, normal Blood tests need no ClickHouse. Run `bash tests/clickhouse.sh` with local Docker and Python 3 to exercise a disposable, digest-pinned ClickHouse server on a random loopback port. It checks typed and raw projections, cardinalities, server errors, request isolation, progress in `system.processes` and single execution or cancellation in `system.query_log`. A separate loopback fault peer withholds a split row, interrupts responses and checks subsequent recovery. The migration tests verify parameter binding, limits, lock exclusion, numeric order, no replay, drift, rejected dirty writes and partially applied DDL. They restart the container, check that dirty state blocks progress, repair the fixture and check the final history independently. The harness never takes a user database URL and removes its container, volumes and network on exit. See the [proof inventory](../verification/clickhouse.md) for finite model boundaries.
