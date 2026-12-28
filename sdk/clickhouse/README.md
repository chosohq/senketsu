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

`query<T>` keeps its buffered `std.Json` result and `ClickHouseError`. For incremental reads and exact cardinality use [`prepare`](#streaming-reads). Both read paths send `readonly=2`; omit `FORMAT`. The original `exec` still expects a statement without a result set, for example `db.exec("INSERT INTO events SELECT 3, {label:String}", [("label", "third")])?`. Use [`prepare_exec` or `insert`](#statements-and-batches) for typed statements and server summaries. `readonly` is not a substitute for server permissions. There is no persistent session, transaction, automatic retry or server provisioning.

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

An optional `query_id` must be nonblank, without CR, LF or NUL. Omit it to let the server choose. `setting` accepts up to 32 distinct lowercase setting names; unknown settings go to ClickHouse. Connection, identity, session, HTTP/format, read-only and safety settings are reserved. `max_execution_time` may tighten the limit to 1–10 whole seconds. The existing SQL, URL, parameter, time, row and response ceilings still apply, **including** across chunks. A result header may have up to 4,096 columns. The decoder allows 128 type/value levels, 65,536 nested child slots per row, and 1 MiB per row of copied enum/zone labels. `fetch_all` additionally caps the sum of per-row header bytes and copied labels at 16 MiB. Use a narrower projection or a streaming consumer for wide results.

### Rows and errors

- Use `ClickHouseRow` for runtime inspection. `columns()` pairs each name and original `type_name` with its parsed `ClickHouseType`. `values()` borrows ordered `ClickHouseValue`s; `into_values()` consumes the row. `try_get<T>(.Index(0))` or `.Name("id")` checks a zero-based index or the first exact name. Missing columns are `InvalidArgument`, incompatible targets are `Decode`. `get` asserts on either error; do not use it for an untrusted schema. `row.deserialize<Hit>()?` uses the same conversion as a typed fetch.
- Derived structs and maps match column names. Attributes support `rename` and `alias`. Tuples (1–16 elements) require exact positional arity. Scalars need one column. `ClickHouseJson<T>` adapts existing `std.Json` records via its `value` field. `ClickHouseDecode` is the native codec trait; unlike Rust's sealed `FromRow`, a Blood application may implement its own conversion.
- Integers are range checked. Wide integers retain exact text and support `std.bigint.BigInt`; use `str` or `std.json.Number` for exact decimals. Strings are bytes on the wire: `Vec<u8>` preserves binary, `str` requires UTF-8. Use `Option<T>`, `Vec<T>`, tuples or positional records, and maps for corresponding column values. Enum labels can map to derived unit variants. UUIDs and addresses support text and native targets. Dates support `std.time.Date`; timestamps decode to UTC `std.time.Timestamp`, RFC 3339 `str`, whole Unix seconds or fractional seconds. JSON columns retain their text and support typed records and `std.json.Value`; typed decomposition is limited to depth 64 and 65,536 nodes. Cast `Dynamic` columns and finalize aggregate states before reading.
- Handle `ClickHouseFetchError` explicitly. `Server { code, name, message }` exposes the ClickHouse exception, including a late exception after streamed rows. `code()` is `None` for client errors such as `Unavailable`, `Decode`, `InvalidArgument`, `TooLarge`, and `Canceled`. A server message can contain SQL or data; map it to a safe application error rather than returning or logging it verbatim.

## Typed parameters

`prepare` and `prepare_exec` both accept `.param(name, value)`. Use trusted SQL with `{name:Type}` placeholders. The SDK sends the unchanged SQL and separately URL-encoded `param_` values in ClickHouse's Escaped format. ClickHouse does the conversion: an in-range `i64` can bind to `UInt8`, or a string to `Decimal`, `IPv4` or `DateTime`. Names must be unique ASCII identifiers up to 64 bytes, including the optional initial string pairs on `prepare`. A bad binding fails at fetch or execution before sending anything.

| Blood input | Parameter representation |
| --- | --- |
| Signed/unsigned integers, `f32`, `f64`, `bool` | Number or `true`/`false`. Use `std.bigint.BigInt` or explicit `ClickHouseValue.Int128` / `.UInt128` decimal text for wide integers. |
| `str`, `Vec<u8>`, `[u8]` | NUL-free text or arbitrary String bytes. Use `AS name` when selecting a binary literal: without an alias ClickHouse can copy non-UTF-8 data into the column name. |
| `std.Uuid`, `std.sys.IpAddr`, `Ipv4Addr`, `Ipv6Addr` | Hyphenated UUID or canonical address. |
| `std.time.Date`, `Timestamp`, `DateTime` | Calendar date or epoch seconds with six fractional digits. Naive civil time is UTC. For other precision, pass an explicit `.DateTime64`. |
| `Option<T>`, `ClickHouseParam.null()` | The contained value or SQL NULL. Use `Nullable(T)` for NULL. The string `"\\N"` is not NULL. |
| Other `Vec<T>`, `Map`, `std.OrderedMap`, `std.BTreeMap` | Array or map literals. For `Array(UInt8)` use `Vec<u16>` or `.Array`; `Vec<u8>` always means bytes. `ClickHouseParam.array` accepts slices of `ClickHouseArrayElement` (not `u8`). |
| `ClickHouseValue`, `ClickHouseParam` | Explicit values including `.Decimal("12.30")`, `.Tuple`, nested arrays and maps. `ClickHouseParam.new(value)?` converts once; `.value()` borrows the representation. `.to_param_text()?` returns encoded bytes before URL encoding. |

`ClickHouseBind` supplies these conversions. Nesting is limited to 128 levels and escaped parameter data to 8192 bytes per value; the complete URL must still fit 8192 bytes. Use batches for larger volumes.

## Statements and batches

```blood
@derive(std.Json)
priv struct Visit {
    id: u64,
    at: senketsu.ClickHouseField,
    @std.Json(omit_empty: true)
    note: Option<str>,
}

priv fn record(db: senketsu.ClickHouse, when: std.time.Timestamp, payload: Vec<u8>)
    -> senketsu.ClickHouseExecResult
    needs { std.sys.Net, std.sys.Poll, std.sys.Clock } fails { senketsu.ClickHouseFetchError } {
    let visits = [Visit { id: 7, at: senketsu.ClickHouseField.new(when)?, note: .None }]
    let _ = db.insert("visits", visits).setting("max_threads", "1").execute()?
    db.prepare_exec("INSERT INTO attachments (id, data) VALUES ({id:UInt64}, {data:String})")
        .param("id", 7u64).param("data", payload).execute()?
}
```

Builders perform no I/O until `.execute()?` consumes them. `prepare_exec` discards returned rows, including explicit result formats within the response limits. `insert(table, rows)` borrows a slice of `std.Json` records or maps and sends one `JSONEachRow` batch. Pass `table` or `db.table` without SQL quoting. Table and column names are quoted separately; the first dot separates database and table. An empty slice returns the all-zero summary with an empty ID and sends nothing. Non-object rows, duplicate keys within a row, empty identifier components or a batch with no columns are `InvalidArgument`. Batches accept up to 65,536 rows and 16 MiB including line endings; the encoded column list must fit the URL budget.

The column list is the first-seen union across rows. Missing keys and `@std.Json(omit_empty: true)` fields use the column default. Ordinary `Option.None` writes JSON null, which remains NULL for nullable columns and uses the default for non-nullable ones. `ClickHouseField.new` adapts a date, timestamp, UUID or explicit value to JSON. Regular `Vec<u8>` JSON fields are numeric arrays; a `ClickHouseField` constructed from bytes instead uses text, **replacing invalid UTF-8**. For lossless binary use `prepare_exec` with a String parameter, as above. `ClickHouseValue.write_json(mut text)?` appends one insert value.

Both builders accept per-call `query_id` and `setting`. Writes default to synchronous inserts, `mutations_sync=1` and `alter_sync=1`. An explicit `async_insert=1` still waits for the server's acknowledgement. The result contains the server's `query_id` and `u64` `rows_read`, `rows_written`, `bytes_written` (uncompressed, **not** HTTP payload length). Preserve `X-ClickHouse-Query-Id` and `X-ClickHouse-Summary` through proxies. Missing, ambiguous or malformed receipts are errors, not invented zero counts. `SET` and temporary tables do not carry over. A lost reply or decode failure may follow a committed write: reconcile with the server before retrying. A query ID does not provide deduplication.

The [Rust API](https://encore.dev/docs/rs/runtime/storage-clickhouse) uses awaiting a builder; Blood uses explicit execution and the same loopback target for direct and helper calls. This API does not configure server roles or credentials.

## Verification

After `bin/senketsu setup`, normal Blood tests need no ClickHouse. Run `bash tests/clickhouse.sh` with local Docker and Python 3 to exercise a disposable, digest-pinned ClickHouse server on a random loopback port. It checks typed and raw projections, cardinalities, server errors, request isolation, progress in `system.processes` and single execution or cancellation in `system.query_log`. It compares statement and batch summaries against the query log and reads back defaults, nullable fields and binary data. A loopback fault peer withholds a split row and interrupts reads. A Blood network layer intercepts real server acknowledgements **after** committed writes to check recovery without replay. The migration tests verify parameter binding, limits, lock exclusion, numeric order, no replay, drift, rejected dirty writes and partially applied DDL. They restart the container, check that dirty state blocks progress, repair the fixture and check the final history independently. The harness never takes a user database URL and removes its container, volumes and network on exit. See the [proof inventory](../verification/clickhouse.md) for finite model boundaries.
