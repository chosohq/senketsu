# Named test fixtures

The [scenario suite](../testing/fixtures_tests.blood), [system fixture](../testing/fixture_system_tests.blood)
and [two independent executables](../../tests/fixtures.sh) exercise disposable stores. Legacy `TestScope.load`
remains covered separately by [cache](cache.md).

The decision proofs call the production declaration, lookup, selection, source fingerprint, ownership,
cache and copy helpers. Inputs partition explicit and module names, two nesting levels, full and
crate-relative paths, two choices plus empty, used and unused, source/migration edits, server replies,
Redis touches, and current and archived object names. The finite lifecycle protocol explores two
loaders, one named slot, partial and committed states, retry, independent writes and cleanup. It abstracts
the setup's effects as completed, unsettled or failed, each store as a separate bit, and persistence as
an atomic manifest publication behind a per-name lock. It assumes private trusted local files,
fresh generated IDs, reliable locks and atomic renames, a stable input tree per run and joined setup
tasks. These are not proofs of PostgreSQL, Redis, ClickHouse, filesystem integrity, scheduling,
application code or the Rust/Blood compilers. No liveness or unbounded-client claim.

| Rule | Source | Obligation |
| --- | --- | --- |
| fixtures-declaration | sdk/testing/fixtures.blood:46 | Preserve exact manual names and qualified declaration names; reject empty components, invalid identifiers and repeated ancestor names. |
| fixtures-parent | sdk/testing/fixtures.blood:40 | Extensions append exactly one setup to the root-first chain without changing ancestors or inheriting their module designation. |
| fixtures-module | sdk/testing/fixtures.blood:104 | Select the innermost default by complete module segments, with or without the crate; reject ambiguous declarations and exclude non-defaults. |
| fixtures-manual | sdk/testing/fixtures.blood:138 | A missing manual selection in a module with a default cannot grant data or freeze the choice; explicit selection or opt-out permits recovery. |
| fixtures-choice | sdk/testing/fixtures.blood:131 | Before use allow a new choice; after first use only the same name or same empty choice succeeds, preserving data on conflicts. |
| fixtures-inputs | sdk/testing/fixture_run.blood:91 | Identical inputs retain the cache key, but source bytes, migration bytes, file names, resource layout and system mode contribute to it. |
| fixtures-cache | sdk/testing/fixture_snapshots.blood:23 | Match the exact name and inputs and restrict every Redis-using snapshot to its building run, including read-only access. |
| fixtures-owned | sdk/testing/fixture_run.blood:38 | Admit only generated-format instance identifiers for store names and cleanup, never arbitrary SQL or path text. |
| fixtures-files | sdk/testing/fixture_stores.blood:129 | Copy only current and archived local bucket objects, not locks or setup settings; independent bytes survive a sibling write. |
| fixtures-redis | sdk/testing/fixture_stores.blood:158 | Validate the source prefix, skip its bookkeeping key and map each payload into the new owner without changing its cache name or key suffix. |
| fixtures-bindings | sdk/testing/fixture_clickhouse.blood:9 | Require one disposable ClickHouse target on an unprivileged loopback port, matching the pinned container hostname before use. |
| fixtures-marks | sdk/testing/fixture_stores.blood:25 | Require the exact owner marker on a ClickHouse database before template reuse or cleanup; absence or a server error cannot authorize either. |
| fixtures-analytics | sdk/testing/fixture_clickhouse.blood:26 | A ClickHouse backup or restore requires the requested session and one matching terminal success, not a failed, malformed or missing status. |
| fixtures-single-builder | sdk/testing/fixture_snapshots.blood:101 | Only one setup owns a name at a time; concurrent successful consumers share the same published generation. |
| fixtures-commit | sdk/testing/fixture_snapshots.blood:96 | Do not expose an incomplete snapshot when any step or store save fails. |
| fixtures-settlement | sdk/testing/fixture_snapshots.blood:80 | In system mode require completed application settlement before freezing or publishing the setup. |
| fixtures-recovery | sdk/testing/fixture_snapshots.blood:108 | Failed setup rejects its existing waiters, leaves no usable partial result and allows a subsequent fresh attempt. |
| fixtures-copies | sdk/testing/fixture_stores.blood:184 | Each test receives independent copies of the selected resources; writes to one never alter the template or sibling. |
| fixtures-topics | sdk/testing/fixture_stores.blood:99 | Strip the local broker and tracking state before saving a database; copies inherit application data but not publications. |
| fixtures-lifetime | sdk/testing/fixture_run.blood:186 | Closing fences new consumers; an active test prevents cleanup and a later sweep can reclaim abandoned instances. |
