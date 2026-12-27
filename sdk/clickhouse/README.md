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

`query<T>` sends `readonly=2` and decodes the JSON result into `Vec<T>`; omit `FORMAT`. `exec` expects a statement without a result set, for example `db.exec("INSERT INTO events SELECT 3, {label:String}", [("label", "third")])?`. Use trusted SQL and server-bound scalar parameters, never interpolated user input. `readonly` is not a substitute for server permissions. There is no persistent session, transaction, automatic retry, server provisioning or streaming API.

One call uses one HTTP POST: at most 256 KiB SQL, 32 parameters, an 8192-byte URL, 4096 result rows and 1 MiB of response data. The server execution setting is 10 seconds; the client timeout is 15 seconds. A failed request is **not** proof that a write did not run.

## Migration and recovery

`migrate()` returns the number of new files applied. An omitted directory disables migration. Paths are relative to the process working directory unless absolute. Use a trusted, immutable directory of regular UTF-8 files named `<digits>_<description>.up.sql`. Versions sort numerically; leading zeros are allowed, duplicates are not. Nonmatching and down files do not run. Allow up to 1024 files, 256 KiB and 256 statements per file, 16 MiB total. Separate statements with semicolons. The splitter understands quoted strings and identifiers, line comments and non-nested block comments; do not use heredocs or inline `FORMAT` payloads.

Use one server and one database per history. Reserve `schema_migrations` and `senketsu_migration_lock` for this runner. It acquires an exclusive table name, checks every recorded sequence, file name and OpenSSL SHA-256 checksum, then appends a dirty row **before** executing each new file. Statements run separately with `mutations_sync=1`, `alter_sync=1` and synchronous inserts. Only after all succeed does it append a clean row. Never replace, reorder or remove applied files; append higher versions.

If migration stops:

1. Stop other runners. Inspect `SELECT * FROM schema_migrations ORDER BY seq`, the original files and the actual schema and data. `Statement` reports a version and one-based statement index. Earlier statements can persist. Restore missing or edited files.
2. A crash or uncertain response may leave the lock table. Only after verifying that no runner or outstanding query is active and that this is the reserved empty lock table, an administrator can release it with `DROP TABLE senketsu_migration_lock SYNC`. Do not delete migration history to unlock a deployment.
3. If the last row is dirty, manually complete and verify the intended changes. Then explicitly call `db.confirm_migration(11)?` for the affected version. It requires the same dirty version and unchanged files, and **only appends a clean marker**. It does not verify your repair, execute SQL from the file, undo changes or apply later versions. Call `migrate()` separately to continue.

## Verification

After `bin/senketsu setup`, normal Blood tests need no ClickHouse. Run `bash tests/clickhouse.sh` with local Docker to exercise a disposable, digest-pinned ClickHouse server on a random loopback port. The test verifies parameter binding, limits, lock exclusion, numeric order, no replay, drift, rejected dirty writes and partially applied DDL. It restarts the container, checks that dirty state blocks progress, repairs the fixture and checks the final history independently. It never takes a user database URL and removes its container, volumes and network on exit.
