# Named test fixtures

A suite owns one local test run. A `Fixture` describes an ordered chain of
names; the `FixtureSetup` layer supplies the application code for those names.
The first loader runs the setup, not every test. The name is the identity,
including across test binaries. Give unrelated setups different names.

Run `bin/senketsu setup` and `bash tests/fixtures.sh`. The latter creates
disposable PostgreSQL 17, Redis 7 and ClickHouse 25.8 servers on loopback,
exercises the [SDK scenarios](fixtures_tests.blood), and runs the compiled
[owner](../../examples/fixtures/main.blood) and [peer](../../examples/fixtures/peer/main.blood)
concurrently. It kills an owner mid-build, rejects a stale join, retries a
failed setup, restarts unchanged and edits a source file. It checks both
build counts and that the stores are empty after the final purge.

## Declare setup and select a starting state

```blood
priv layer Teams: senketsu.FixtureSetup needs { senketsu.FixtureHost } {
    fn seed(name: str, data: senketsu.TestData, _app: Option<senketsu.FixtureApp>)
        fails { senketsu.FixtureError } {
        let db = data.open() ?? fail .Postgres
        defer db.close()
        if name == "team" {
            let _ = db.simple_query("INSERT INTO users VALUES ('Ada'), ('Grace')") ?? fail .Postgres
            provide { std.sys.Env.Fixed(data.environment()) } {
                let bucket = senketsu.Bucket { name: "uploads" }
                let _ = bucket.upload("roster", b"Ada,Grace") ?? fail senketsu.FixtureError.Setup
            }
        } else if name == "shop::billing::MORE" {
            let _ = db.simple_query("INSERT INTO users VALUES ('Linus')") ?? fail .Postgres
        } else { fail .InvalidDeclaration }
    }
}
```

Use ordinary `pub` or `priv` Blood functions for reusable declarations and
setup helpers. The layer can call helpers or perform setup inline. Handle
errors as `FixtureError`; a failed build never becomes the current snapshot.
Provide the layer at the root, alongside the normal host, task and HTTP layers:

```blood
provide { std.sys.Host, std.tasks.PoolTasks, senketsu.OpenSsl, http.LiteralLookup,
    http.ClientFetch(http.ClientFetchConfig { allow_http: true, allow_private_ips: true }), Teams } {
    let cache = std.r#test.TempDir.new()?
    defer cache.close()?
    let team = senketsu.Fixture.new("team")
    let more = senketsu.Fixture.declare("shop::billing", "MORE", .Some(team.clone()), true)?
    let config = senketsu.FixtureConfig {
        directory: cache.path(),
        databases: [senketsu.Database { name: "shop", migrations: "migrations" }],
        modules: senketsu.FixtureModule.new([more])?,
    }
    let suite = senketsu.FixtureSuite.start(config)?
    defer suite.close(false)?
    let run = suite.run()
    let current = run.test("shop::billing::reports")?
    defer current.close()?
    let data = current.data()?
    let db = data.open()?
    defer db.close()
    assert db.query("SELECT * FROM users", [], 0, .None)?.rows.len() == 3
}
```

* `Fixture.new("team")` names a standalone fixture. `Fixture.extending(team,
  "larger")` runs `larger` against a copy of `team`. `Fixture.declare` joins
  a module path and identifier with `::`; `more.name()` is
  `shop::billing::MORE`. The optional parent defaults to none. The final
  flag registers a default in the supplied `FixtureModule` registry. Repeated
  ancestor names or two defaults for one module are invalid.
* `run.test(module)` automatically loads the closest enclosing default by
  complete path segments. Use `.Named(team)` or `.Empty` as the second
  argument to override it or opt out. A third argument `false` selects
  harness-style paths without the crate. Use a registry per crate.
* `run.test(module, .Manual)` does not auto-load. Where a default exists,
  `current.data()` returns `MissingChoice` until `current.load(team)?` or
  `current.without_fixture()?`. Else no choice means fresh stores. Before
  `data()` the choice may change. This first grant of store access freezes
  it, including if provisioning fails. Repeating the same choice is harmless;
  changing it returns `LateChoice`. A failed setup leaves the old choice
  intact. Fix the cause and retry.
* Blood 0.0.25 does not supply Rust's test attribute macros, linker registry
  or an implicit current-test scope. The explicit module path, registry,
  shareable `FixtureSetup` service, typed errors and linear owners are the
  native equivalents. Pass `TestData` into child tasks; close all clients
  and join the tasks before closing the owner. Don't retain setup handles.
  The older [single-owner API](README.md#single-owner-setup) still runs
  setup once **per scope**, not once per name.

## Stores and system tests

* Start with at least one logical PostgreSQL database. `data.open()` opens
  the first. In `provide { std.sys.Env.Fixed(data.environment()) }`, all
  declared `Database.open()` calls and local bucket operations use the
  private bindings. Fresh stores get their migrations, empty buckets and
  broker tables. Frozen PostgreSQL databases disallow connections; each
  consumer gets new physical databases, not a transaction rollback. Current
  and archived bucket bytes and timestamps are copied. Broker publications,
  subscription registrations, in-flight work, settings and secrets aren't
  copied. Supply ordinary test settings separately; never print the bindings.
* Use `data.cache(Cache { name: "cart" })` for each logical Redis store.
  The scoped connection supports the normal keyed operations. Redis `COPY`
  retains the type and expiration; the clock keeps running. Live Redis
  channels are private to each test and aren't snapshotted. Raw clients and
  arbitrary application files outside these bindings are not intercepted.
* For analytics supply `analytics: [ClickHouse { name: "stats", port,
  migrations: "..." }]` and use `data.clickhouse("stats")?`. The disposable
  runner binds `SENKETSU_CLICKHOUSE_TEST=PORT:CONTAINER_HOST:fixtures`.
  Each copy uses ClickHouse's native `BACKUP DATABASE` and `RESTORE ... AS`
  in a private, short-lived HTTP session. Provision enough memory for a
  backup; unsupported engines, transport errors or a failed restore fail the
  load rather than substituting a migrated but unseeded database.
* With `system: .Some(plan)` the layer receives `FixtureApp` with the
  isolated current system test and its session. Register subscriptions on
  `app.session.background().data()`, and run the service adapters and
  workers for the duration of setup. Join them after delivery. The framework
  requires successful [settlement](README.md#application-sessions) before
  freezing. See the [gateway, HTTP service and retrying subscriber](fixture_system_tests.blood).
  Background data stays with the setup session, not the per-test copy.

## Run ownership and cache validity

Use trusted synthetic test data and the runner's disposable loopback settings
only. Use a dedicated, existing private directory (absolute canonical path,
mode `0700`) on a local filesystem with working locks and atomic rename.
Keep the same directory, guarded server bindings and source roots for reuse;
`FixtureRun.join(config, run.token())` joins an active owner from another
binary. The suite token is an identity, not an authentication boundary.
Each test holds a read lock. An early `suite.close()` returns `Busy`, fences
new tests and leaves cleanup to the next owner rather than deleting live data.
Do not delete the directory until cleanup finishes.

`sources` defaults to the current tree. Use common absolute app source roots
for binaries working in different directories. Include **all** build inputs,
keep them stable during a run and keep generated files elsewhere. The hash
covers sorted file paths and contents, migrations, logical store layout and
the system plan, excluding the cache and `.git`, `.senketsu`, `node_modules`,
`.nuxt` and `.output` subdirectories. Nested symlinks are rejected. This
does not fingerprint external services or environment values.

`suite.close()` retains non-Redis snapshots only. A later owner checks
source identity, the published manifest, marked databases and bucket digest.
`suite.close(false)` purges them too. Losing the disposable cluster or
directory loses reuse: `bin/senketsu test` deliberately creates fresh servers
for each invocation. The fixture check runs multiple suites against the
same disposable cluster. Opening a scoped Redis connection, **even just to
read**, makes the fixture run-local. A child inheriting that data is also
run-local. This follows the [testing guide](https://encore.dev/docs/rs/develop/testing#fixtures)
and [namespace tracking](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/test/mod.rs#L2327-L2371),
which is more conservative than “modify” in the [API reference](https://encore.dev/docs/rs/runtime/testing#fixture).

Each build and test has a fresh private directory, database names and Redis
prefix. A published name points to a complete saved state only after setup
and all saves succeed. Waiters observe a failed generation rather than
consuming partial writes. A new attempt can rebuild. If a process exits
abruptly, OS locks release; the next suite sweeps unpublished instances and
retries failed cleanup. This isn't a distributed transaction. If a server
dies between database creation and ownership marking, destroy that disposable
server rather than assuming an unmarked database is safe to drop.
