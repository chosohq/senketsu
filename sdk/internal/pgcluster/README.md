# Local PostgreSQL owner

`pgcluster` is a private Linux x86-64 workspace package, not an SDK resource or a configuration format. A trusted local daemon supplies a checked plan. It must authenticate callers, resolve declarations and application identity, validate migration roots against the declaring directory, and intersect service uses with any additional restrictions **before** asking for credentials. Supply the same stable app ID across checkouts that share infrastructure. Namespace alone is never an identity.

## Lease protocol

1. Skip apps with no databases. Set `Plan.root` to the canonical checkout, `app` to the stable app identity, `space` to the infrastructure namespace and `session` to its live owner ID. Set `generation` to the checked revision for attachable Runs. `Database.migrations` is either empty or a normalized workspace-relative path. `Database.owner` is descriptive, not a grant. Use one `Demand` per authorized service/database/endpoint (`Write`, `Read`, `Primary`).
2. `pgcluster.prepare(plan)` returns a linear `Lease` only after provisioning and migrations succeed. Keep it in the owner. `lease.bindings(service)` returns just that service's logical names, endpoint selectors and redacted URLs. Never serialize them into the graph, a log or a state record. Expose only the permitted value to the authorized child. The caller owns logical-to-environment projection. Database names retain hyphens; the plan rejects a simultaneous underscore spelling that would project to the same key.
3. `lease.health()` checks the current server and authenticates its endpoints. For replacement, prepare a new lease, install the new bindings, drain old consumers and call `old.stop()`. Explicitly consume leases on failure paths too. On a health failure, replace stale endpoints; a port can change on restart.
4. **Run/Check:** independent session IDs share the app/namespace Run data but not logins or pins. Check can be first. Stopping Check or losing its caller does not undo committed writes. **Attached Exec:** only an active Run owner may call `lease.attach(session, generation)`. The returned pin retains the same credentials without running migrations. Stop it after the attached child drains. Never resolve an attachment by namespace or call `prepare` to attach.
5. **Test:** set `testing: true`. Keep the base lease for shared work. Each isolated case calls `prepare` again with the same plan. Store the returned lease under the authenticated session and case ID in the Test controller. Unknown or expired cases must not fall back to base. On case end, drain and consume that case's lease; other cases continue to work. The cluster package does not route headers or determine test lifetimes.

## Drivers and storage

The default is the [v2.0.6 PostgreSQL component](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/components.toml), not a system database, a user-supplied URL or a message broker. The first native start fetches the pinned Linux amd64 archive, verifies its length and SHA-256 and installs it atomically. `ENCORE_POSTGRES_ROOT` may name an existing, trusted copy of that build. PostGIS migrations also select its pinned extension component. Native uses `initdb --pagestore --data-checksums`, `pg_ctl` and authenticated loopback. Private Run data and Test caches live under the XDG data and cache homes respectively, in `senketsu/postgres`. Incompatible Run data is preserved, not reset or upgraded automatically. The first use of another native Run namespace forks existing default storage with `pg_branch`. Test uses migrated templates and `STRATEGY = SNAPSHOT`.

`Plan.driver = .Docker` explicitly selects local Docker and `encoredotdev/postgres:18`. It uses a private loopback port, a separately mounted owner key, a persistent named Run volume, and tmpfs with `FILE_COPY` for Test. It never requests a privileged helper or mounts host devices. Docker never silently substitutes for native. The last explicit lease stops the server and retains Run data. Released Test clones and ephemeral logins are reclaimed; a killed holder's OS pin is released and the next owner reconciles its abandoned claims.

## Permissions and migrations

Trust migrations as local administrator code. They run as the cluster owner to allow extensions. The database admin owns application objects, the writer inherits the reader role, and writers can insert, update, delete and use generated IDs but not modify the migration journal. The login roles include a cluster and claim discriminator. They are not the stable shared-password logins of the reference. Only explicitly authorized writers inherit `encore_services`. No service receives the owner, admin or all-services identity.

Dedicated readers have read-only defaults, direct SELECT, zero memberships, no schema creation and no sequence increments. This is intentional: the SDK checks `pg_auth_members` and rejects even the upstream `db_*_reader` membership. Turning off a read-only session default does not add write privileges. Untrusted migrations, the developer's own OS account, Docker administrators and objects deliberately granted unusual authority by a migration are not sandboxed by this package.

Use the Rust declaration's sequential migration layout (`1_create.up.sql`, optional `1_create.down.sql`). A file runs as a PostgreSQL simple-query batch. An interrupted or failed batch leaves `public.schema_migrations` dirty; an explicit commit in a migration can survive later failure. Never retry or clear a dirty version automatically. Inspect the schema and `pgcluster.inspect(plan, database)` first. Then use `pgcluster.migrate(plan, database, expected, .Set(last_good))` to assert the reviewed state and `.Up(0)` to apply all pending migrations. `.Down(0)` reverts all; positive step counts bound up/down, and `.To(version)` selects a target. A mismatched expected version fails. Do not mix this tracker with the legacy SDK's `senketsu_internal` tracker.

## Live checks

Run in the checkout as a non-root user with Blood 0.0.25 after the standard package setup:

```text
blood --frozen test -k 'pgcluster.' --all-reaching
blood --frozen run --dev pgclustercheck.main
blood --frozen run --dev pgclustercheck.main -- postgis
blood --frozen run --dev pgclustercheck.main -- docker
```

The native driver uses fresh private homes. The Docker check cleans only its own randomly scoped containers and volumes. These exercise the physical owner and real SDK `Database` reader/writer probes, not the installed launcher. This boundary does not serve an operator SQL proxy, configure hosted or external databases, expose a shell, provide a deployment migrator, or manage other resource types. See the [finite model boundaries](../../verification/pgcluster.md).
