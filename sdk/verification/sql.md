# SQL: modeling assumptions and limits

These are SDK contracts, not a proof of PostgreSQL, ClickHouse, the drivers or deployment. Inputs range over finite classes, including boundary sizes and malformed values. Database effects use session facts, lease ownership, staged versus durable writes, lock ownership, history rows and successful, rejected or uncertain replies. Files are trusted, immutable during a run and identified by name and digest; digest equality stands for identical bytes. PostgreSQL scripts must be transaction-safe and competing runners use the same advisory lock. ClickHouse uses one server per history, reserved table names and no proxy retries. Manual recovery requires an operator to verify repairs and quiescence.

Assume truthful server catalogs and protocol replies, stable configuration during a call, and no grant changes within a verification snapshot. Reader probes are point-in-time checks, not protection against later grants or side-effecting functions. The explorer receives an idle connection to a preselected database and trusted local SQL; its read-only mode is not a sandbox. The gateway controls access separately. External migration and runtime identities in docs/release.md:9 are provisioned by deployment, not forced by Database.migrate: the SDK uses the supplied writer binding. Raw writer pools require an explicit provider check. Transport, authentication, SQL execution, OS locking and persistence across real restarts still need integration tests.

The in-memory PostgreSQL peer supplies protocol frames to the SDK and captures outgoing SQL. Reader admission checks exercise the emitted predicates and zero, one or multiple evidence rows, not the server's evaluation of privileges. Typed-query scenarios use a nullable integer projection and shape, type and server faults. Explorer scenarios test one request at a time, with failures injected at transaction boundaries. The ClickHouse HTTP recorder supplies generated replies and timeouts and observes real request bodies, settings, counts and SDK results. The digest provider cannot run inside a pure model step: file selection, aggregate limits, marker acknowledgment and migration control flow are modeled around the production version, script, request, decoding and history functions. No digest algorithm is modeled.

State machines use one pool slot and two borrowers, one reader reuse, two competing PostgreSQL runners, and two migration files with two statements each for ClickHouse. A restart uses persisted marker state, not a fresh empty directory. An uncertain acknowledgment may follow a durable effect. The models check safety, not progress, operator judgment, arbitrary SQL syntax or equivalence of abstract transitions to all implementation paths.

| Rule | Source | Safety contract |
| --- | --- | --- |
| sql-pg-key | sdk/database/database.blood:12 | Only 1–63 byte lowercase ASCII names starting with a letter, ending alphanumeric and otherwise containing letters, digits or underscores produce a SENKETSU_DB_ key with the uppercase name, never the URL. |
| sql-pg-binding | sdk/database/database.blood:26 | Invalid security configuration or a missing or malformed writer URL prevents database use. |
| sql-pg-provider-url | sdk/database/database.blood:35 | External bindings require the exact passwordless postgres URL with a login, 127.0.0.1, port at least 1024, the named database and only sslmode=disable. |
| sql-pg-provider-session | sdk/database/database.blood:54 | External dedicated and reader sessions require exactly one matching TLS backend row with a client DN or, in managed mode, the current user's SCRAM identity. |
| sql-pg-pool-timeouts | sdk/database/README.md:22 | Only local pools without explicit options install statement and lock timeouts of 15 and 5 seconds respectively. |
| sql-reader-binding | sdk/database/reader.blood:22 | Readers require their own double-underscore READ or PRIMARY binding without startup options and never fall back to another binding. |
| sql-reader-separation | sdk/database/reader.blood:28 | A configured writer must be valid and use a different login for the same physical database as the reader. |
| sql-reader-identity | sdk/database/reader.blood:60 | Reader session and effective logins and current database must match the configured identity, and a primary reader must not be in recovery. |
| sql-reader-mode | sdk/database/reader.blood:62 | Both default and current transactions must be read-only on admission, denying ordinary writes with SQLSTATE 25006. |
| sql-reader-role | sdk/database/reader.blood:64 | A reader must be login-capable with no elevated role flags, role memberships, database or schema ownership or CREATE rights on either. |
| sql-reader-grants | sdk/database/reader.blood:71 | Reject ownership and mutating grants on persistent relations and sequences except pg_settings, including MAINTAIN from PostgreSQL 17 and write grants on live columns. |
| sql-reader-probe | sdk/database/reader.blood:112 | URL export must close the probe and return only a redacted configured URL after successful reader verification. |
| sql-reader-recheck | sdk/database/reader.blood:138 | Each checkout, including reuse, rejects invalid or changed security profiles and revalidates the session before handoff, discarding a failed lease. |
| sql-pool-capacity | sdk/database/database.blood:68 | A lazy pool requires positive capacity and cannot lease the same connection twice or exceed the configured live connection limit. |
| sql-pool-return | sdk/database/READERS.md:99 | Returning a lease restores capacity but only healthy idle sessions may be reused, never discarded, closed, failed or transaction-active sessions. |
| sql-transaction-atomicity | sdk/database/reader_tests.blood:185 | Transaction changes become visible together only on commit, not after body failure, rollback or abandonment before commit. |
| sql-transaction-uncertainty | docs/blood.md:24 | A lost commit acknowledgment cannot justify automatically replaying the write or assuming it rolled back. |
| sql-query-bound | sdk/database/reader_query.blood:21 | Typed queries pass parameters separately and wrap the trusted subquery with LIMIT 2 before materializing results. |
| sql-query-cardinality | sdk/database/reader_query.blood:24 | Zero rows yield None for query_opt and NoRows for query_one, exactly one enters decoding and more than one fails TooManyRows before decoding. |
| sql-query-decoding | sdk/database/reader_query.blood:6 | Single-row conversion preserves NULL and typed text-format values by column name and rejects invalid encodings, shape or target type as Decode. |
| sql-query-server-error | sdk/database/reader_query.blood:22 | PostgreSQL failures retain their original error and SQLSTATE instead of appearing as empty or malformed results. |
| sql-pg-migration-files | sdk/database/migrations.blood:8 | Omitted migrations do nothing, and only regular .up.sql files with distinct numeric versions fitting signed bigint run, in numeric order. |
| sql-pg-migration-lock | sdk/database/migrations.blood:40 | A migration runner obtains the transaction advisory lock before consulting history and holds it through transaction completion. |
| sql-pg-migration-drift | sdk/database/migrations.blood:51 | Each resource's ordered history must match a prefix of readable UTF-8 files by filename and server SHA-256 before new scripts run. |
| sql-pg-migration-replay | sdk/database/migrations.blood:66 | A successful run executes and records only the missing suffix once and returns its length, including zero on restart. |
| sql-pg-migration-atomicity | sdk/database/migrations.blood:86 | All pending scripts and history inserts share a transaction so a failed batch leaves neither pending changes nor new records. |
| sql-pg-migration-status | sdk/database/migrations.blood:69 | A script that leaves the runner outside an active transaction cannot receive a migration record. |
| sql-explorer-input | sdk/database/explorer.blood:141 | Invalid JSON requests and bodies over 1 MiB return an error without executing database actions. |
| sql-explorer-actions | sdk/database/explorer.blood:113 | Only tables, structure and rows are available by default, query and insert require allow_sql and unknown actions always fail. |
| sql-explorer-transaction | sdk/database/explorer.blood:116 | Explorer work uses a transaction with a local five-second statement timeout and only insert may request write mode. |
| sql-explorer-cursor | sdk/database/explorer.blood:129 | Custom SQL must run through one read-only cursor and roll back its savepoint before success or abort the transaction on failure. |
| sql-explorer-public | sdk/database/explorer.blood:120 | Browsing lists at most 1000 public tables, reads public rows in physical order and restricts structure to live columns of the named public table. |
| sql-explorer-identifiers | sdk/database/explorer.blood:23 | Interpolated table and column identifiers must be nonempty, at most 63 bytes, free of ASCII controls and double-quoted with embedded quotes doubled. |
| sql-explorer-insert | sdk/database/explorer.blood:63 | A single public-table insert binds one nullable parameter per column up to 1600 columns, or uses DEFAULT VALUES for an empty pair of lists. |
| sql-explorer-page | sdk/database/explorer.blood:48 | Pages reject offsets above 1000000, default to 50 rows, cap at 200 and report the full cursor count even past the last row. |
| sql-explorer-result | sdk/database/explorer.blood:28 | Explorer results preserve columns, UTF-8 text and nulls, never returning a partial page on invalid text. |
| sql-explorer-errors | sdk/database/explorer.blood:146 | Connection and protocol failures expose only generic errors while server failures retain SQLSTATE and message. |
| sql-ch-endpoint | sdk/clickhouse/clickhouse.blood:52 | Only a nonzero port and a valid database name with internal hyphens allowed and senketsu_, senketsu-, encore_ and encore- prefixes reserved may target HTTP on 127.0.0.1. |
| sql-ch-request-bounds | sdk/clickhouse/clickhouse.blood:56 | Reject blank, NUL-containing or over-256-KiB SQL, over 32 parameters, or a value or encoded URL over 8192 bytes before transport. |
| sql-ch-parameters | sdk/clickhouse/clickhouse.blood:63 | Bind NUL-free scalar values outside the SQL body as escaped URL components under unique ASCII identifiers of at most 64 bytes starting with a letter or underscore. |
| sql-ch-mode | sdk/clickhouse/clickhouse.blood:61 | Queries request readonly=2 while writes disable async inserts and require synchronous mutations and alters. |
| sql-ch-budget | sdk/clickhouse/clickhouse.blood:58 | Require completion with a 10-second server limit, 15-second total client timeout, throwing result overflow, at most 4096 rows and 1 MiB response data. |
| sql-ch-no-replay | sdk/clickhouse/README.md:26 | Each accepted operation sends one independent POST and does not automatically retry an uncertain write. |
| sql-ch-response | sdk/clickhouse/clickhouse.blood:80 | Only HTTP 200 with no exception-code header and a nonempty query ID permits response decoding. |
| sql-ch-query-result | sdk/clickhouse/clickhouse.blood:90 | A query must decode typed JSON data with no exception and a matching row count within the limit. |
| sql-ch-exec-result | sdk/clickhouse/clickhouse.blood:99 | An exec response with any body is not success. |
| sql-ch-migration-files | sdk/clickhouse/scripts.blood:55 | Only digits_description.up.sql names participate, numeric overflow and duplicate versions fail and execution order is numeric. |
| sql-ch-migration-input | sdk/clickhouse/scripts.blood:65 | Before acquiring a lock require at most 1024 regular, non-symlink UTF-8 files, each at most 256 KiB, totaling at most 16 MiB, with digests available. |
| sql-ch-migration-split | sdk/clickhouse/scripts.blood:10 | Split only unquoted, uncommented semicolons, require 1–256 nonempty SQL statements and reject NUL, bare dollar syntax, nested blocks and unterminated quotes or blocks. |
| sql-ch-migration-lock | sdk/clickhouse/migrations.blood:79 | Migration and confirmation require exclusive lock-table creation and no losing runner may apply work or drop the winner's lock. |
| sql-ch-migration-uncertainty | sdk/clickhouse/migrations.blood:81 | Unavailable, invalid or oversized migration responses leave the lock for operator review rather than allowing automatic re-entry. |
| sql-ch-migration-sequence | sdk/clickhouse/migrations.blood:33 | History sequence numbers start at one without gaps and alternate dirty then clean, allowing only a final unmatched dirty marker. |
| sql-ch-migration-drift | sdk/clickhouse/migrations.blood:34 | Every history row must match its numeric file position by version, filename and checksum before migration or confirmation. |
| sql-ch-migration-marker | sdk/clickhouse/migrations.blood:24 | A history append is acknowledged only for an empty body and a valid summary reporting exactly one written row. |
| sql-ch-migration-order | sdk/clickhouse/migrations.blood:64 | Each new file requires an acknowledged dirty marker before any statement and all statements succeeding in order before the clean marker. |
| sql-ch-migration-failure | sdk/clickhouse/migrations.blood:66 | Rejection reports the failing version and one-based statement index, preserves earlier effects and stops before later statements or files. |
| sql-ch-migration-replay | sdk/clickhouse/migrations.blood:53 | Omitted migrations are a no-op, clean history skips previously applied files and an outstanding dirty marker blocks normal migration even after restart. |
| sql-ch-migration-confirm | sdk/clickhouse/README.md:38 | Only the matching dirty version with unchanged files allows explicit confirmation, which appends just a clean marker without running any scripts. |
