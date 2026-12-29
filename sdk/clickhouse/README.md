# ClickHouse over loopback

Use an existing, isolated ClickHouse database. `ClickHouse` posts to `127.0.0.1` only (default port `8123`); it accepts no URL, password or certificate. To select server users for individual requests see [access handles](#access-handles). For a remote database, supply a trusted local proxy that handles TLS, authentication, authorization and network isolation. Use separate migration and runtime identities. Preserve ClickHouse response headers, disable proxy retries and redirects, and do not log query strings or headers.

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

`param` accepts [typed parameters](#typed-parameters); the SQL placeholder determines the server type. An optional `query_id` must be nonblank, without surrounding whitespace, CR, LF or NUL. Omit it to let the server choose. `setting` accepts up to 32 distinct lowercase setting names; unknown settings go to ClickHouse. Connection, identity, session, HTTP/format, read-only and safety settings are reserved. `max_execution_time` may tighten the limit to 1–10 whole seconds. The existing SQL, URL, parameter, time, row and response ceilings still apply, **including** across chunks. A result header may have up to 4,096 columns. The decoder allows 128 type/value levels, 65,536 nested child slots per row, and 1 MiB per row of copied enum/zone labels. `fetch_all` additionally caps the sum of per-row header bytes and copied labels at 16 MiB. Use a narrower projection or a streaming consumer for wide results.

### Rows and errors

- Use `ClickHouseRow` for runtime inspection. `columns()` pairs each name and original `type_name` with its parsed `ClickHouseType`. `values()` borrows ordered `ClickHouseValue`s; `into_values()` consumes the row. `try_get<T>(.Index(0))` or `.Name("id")` checks a zero-based index or the first exact name. Missing columns are `InvalidArgument`, incompatible targets are `Decode`. `get` asserts on either error; do not use it for an untrusted schema. `row.deserialize<Hit>()?` uses the same conversion as a typed fetch.
- Derived structs and maps match column names. Attributes support `rename` and `alias`. Tuples (1–16 elements) require exact positional arity. Scalars need one column. `ClickHouseJson<T>` adapts existing `std.Json` records via its `value` field. `ClickHouseDecode` is the native codec trait; unlike Rust's sealed `FromRow`, a Blood application may implement its own conversion.
- Integers are range checked. Wide integers retain exact text and support `std.bigint.BigInt`; use `str` or `std.json.Number` for exact decimals. Strings are bytes on the wire: `Vec<u8>` preserves binary, `str` requires UTF-8. Use `Option<T>`, `Vec<T>`, tuples or positional records, and maps for corresponding column values. Enum labels can map to derived unit variants. UUIDs and addresses support text and native targets. Dates support `std.time.Date`; timestamps decode to UTC `std.time.Timestamp`, RFC 3339 `str`, whole Unix seconds or fractional seconds. JSON columns retain their text and support typed records and `std.json.Value`; typed decomposition is limited to depth 64 and 65,536 nodes. Cast `Dynamic` columns and finalize aggregate states before reading.
- Handle `ClickHouseFetchError` explicitly. `Server { code, name, message }` exposes the ClickHouse exception, including a late exception after streamed rows. `code()` is `None` for client errors such as `Unavailable`, `Decode`, `InvalidArgument`, `TooLarge`, and `Canceled`. A server message can contain SQL or data; map it to a safe application error rather than returning or logging it verbatim.

## Access handles

`senketsu.storage.clickhouse.Database` wraps the same `senketsu.ClickHouse` endpoint used by existing apps. Configure `reader`, `writer` and `administrator` with `User { name, password }` for the users available to **this** process. A trusted local proxy may supply authentication instead. Never distribute a privileged configuration to a caller that should only see a `DatabaseRef`. Keep the server's default account restricted; an SDK handle cannot enforce isolation if callers can use another client.

```blood
priv fn reports(endpoint: senketsu.ClickHouse, reader: senketsu.storage.clickhouse.User)
    -> senketsu.storage.clickhouse.DatabaseRef {
    let db = senketsu.storage.clickhouse.Database { endpoint: endpoint.clone(), reader: .Some(reader.clone()) }
    db.read()
}
```

`Database.query(sql)`, `exec(sql)` and `insert(table, rows)` start lazy builders with **write** access. A `DatabaseRef` from `read()`, `write()` or `admin()` has the same three methods and a fixed level. Use `read()` for `SELECT`/`SHOW`, `write()` for reads and mutations and `admin()` for DDL. The server enforces actual grants. If a user is missing, the next higher configured user is used, or the call fails `Unavailable` before transport. Read handles still enforce `readonly=2`, including on fallback. **A writer falling back to an administrator can issue DDL.** Configure a distinct writer if that must fail.

`role`, if configured on the database, selects that service role for every request. Both the role and the read guard take precedence over caller settings. Users and keys travel in `X-ClickHouse-User` and `X-ClickHouse-Key` headers, not SQL or the URL. This is plain HTTP on loopback, not a remote secret transport. Migrations and the older buffered `ClickHouse.query<T>` and `ClickHouse.exec` still use their original endpoint and `http.Client`; they do not inherit these handles. No users are provisioned and no grants are inferred by this SDK.

## Typed parameters

Both `ClickHouse.prepare(sql)` and `ClickHouse.prepare_exec(sql)` support `.param(name, value)`. So do `Database` and `DatabaseRef` query and statement builders. The SDK sends Escaped bytes under `param_<name>` in the URL, never interpolated SQL. Names must be unique ASCII identifiers up to 64 bytes. Keep SQL and settings trusted. The older vector of string pairs still accepts NUL-free values.

| Input | Parameter form |
| --- | --- |
| Native signed and unsigned integers, floats and `bool` | Numeric text, `nan`, `inf`, `-inf`, `true` or `false` |
| `str`, `Vec<u8>`, `[u8]` | String bytes, including NUL and non-UTF-8. Alias binary selections to keep the result's column name UTF-8. |
| `std.Uuid`, `std.sys.IpAddr` and its variants | Hyphenated UUID, dotted IPv4 or compressed IPv6 |
| `std.time.Date`, `Timestamp`, `DateTime` | Calendar date or Unix seconds with six fractional digits, naive time interpreted as UTC. Sub-microseconds round down even before 1970. |
| `Option<T>` or `senketsu.storage.clickhouse.Param.null()` | The contained value, or `\N` for a nullable placeholder. Literal `\N` text is escaped. |
| Other vectors, `Map`, `std.OrderedMap`, `std.BTreeMap` | ClickHouse arrays and maps. For `Array(UInt8)` use `Vec<u16>` or an explicit `.Array`, not raw bytes. |
| `std.bigint.BigInt` and `senketsu.ClickHouseValue` | Exact wide integers, decimals, tuples, tagged times and the other explicit wire types. Use `.Int128` or `.UInt128` with decimal digits for 128-bit limits. |

`senketsu.storage.clickhouse.Param.new(value)?` makes a reusable owned parameter. `value()` borrows the underlying `ClickHouseValue`; `to_param_text()?` returns the Escaped bytes. `Param.array(slice)?` requires `Bind + ArrayElement` and excludes `u8`. The server parses each value as its declared type, so compatible text also works for `Decimal`, `DateTime` and IP types.

## Statements and batches

```blood
@derive(std.Json)
priv struct Hit {
    id: u64,
    label: str,
    at: senketsu.storage.clickhouse.Field,
    @std.Json(omit_empty: true) note: Option<str>,
}

priv fn record(db: senketsu.storage.clickhouse.DatabaseRef, hits: [Hit], id: u64, payload: [u8])
    -> senketsu.storage.clickhouse.ExecResult needs { std.sys.Net, std.sys.Poll, std.sys.Clock }
    fails { senketsu.ClickHouseFetchError } {
    let _ = db.insert("hits", hits).setting("async_insert", "1").execute()?
    db.exec("INSERT INTO attachments VALUES ({id:UInt64}, {data:String})")
        .param("id", id).param("data", payload).execute()?
}
```

Use `std.sys.Host` for these effects. On an existing `ClickHouse` endpoint use `prepare_exec` instead of the legacy immediate `exec`; `insert` takes the same borrowed slice. Each write builder is consumed by `execute()` and does nothing if discarded. Configure `query_id` and `setting` on the builder. One call sends one POST, drains the bounded reply and returns `ExecResult { query_id, rows_read, rows_written, bytes_written }` with the server's uncompressed byte count. Statements discard result rows; use a query to read them. Set `mutations_sync=1` if you need to observe an ALTER mutation immediately. `async_insert` is supported with acknowledgement required, not fire-and-forget.

The batch is validated before transport. Supply `std.Json` records or maps with unique column names. The SDK quotes table and column identifiers, splitting `database.table` only at the first dot. The statement in the URL names the union of fields in first-seen order; the body is `JSONEachRow`. An absent key asks for a server default. A present `None` is JSON null, normally NULL for nullable columns and the default for non-nullable columns. The default settings are `date_time_input_format=best_effort`, `input_format_json_named_tuples_as_objects=0` and `input_format_defaults_for_omitted_fields=1`; explicit settings can replace them.

Use `senketsu.storage.clickhouse.Field.new(value)?` for native timestamps, dates, UUIDs, explicit tuples or bytes in a JSON record. Timestamps retain nanoseconds on this path. A plain JSON byte vector is a numeric array; a `Field` of bytes becomes text with invalid UTF-8 replaced by U+FFFD. Use a statement parameter for arbitrary binary data. For non-finite floats use `Field` too: ordinary `std.Json` converts them to null. `ClickHouseValue.write_json(mut out)?` appends one insert value.

Empty batches return a default result without connecting, even with no table. Nonempty batches require at least one column. The bounds are 65,536 rows, 16 MiB including line endings, and the same URL and response limits as reads. No implicit batch splitting or replay. A malformed, missing, duplicate or mismatched receipt is a decoding failure rather than a guessed zero. **After a lost acknowledgement, verify persisted effects before resubmitting.** A query ID identifies an execution, not an idempotency guarantee.

## Verification

After `bin/senketsu setup`, normal Blood tests need no ClickHouse. Run `bash tests/clickhouse.sh` with local Docker and Python 3 to exercise a disposable, digest-pinned ClickHouse server on a random loopback port. It checks typed and raw projections, cardinalities, server errors, request isolation, progress in `system.processes` and single execution or cancellation in `system.query_log`. A separate loopback fault peer withholds a split row, interrupts responses and checks subsequent recovery. The migration tests verify parameter binding, limits, lock exclusion, numeric order, no replay, drift, rejected dirty writes and partially applied DDL. They restart the container, check that dirty state blocks progress, repair the fixture and check the final history independently. The harness never takes a user database URL and removes its container, volumes and network on exit. See the [proof inventory](../verification/clickhouse.md) for finite model boundaries.

Run `blood --frozen run --dev chcheck.main` for the [independent Blood consumer](../cmd/chcheck/events.blood) on a disposable 26.10 server. It verifies real read/write/admin grants, nested bindings, exact batch limits, defaults, negative `Time64`, failed and recovered calls, and summaries against `system.query_log`. It intercepts successful replies on real sockets to verify that uncertain writes are not retried. A finish record can appear after the HTTP acknowledgement; only the audit query and log flush are repeated. Use `blood --frozen run --dev chcheck.main -- --lts` to run against 25.8 without the newer `Time64` case. See the [binding and write models](../verification/chwrites.md).
