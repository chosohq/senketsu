# ClickHouse binding and writes

These are exhaustive checks over **finite input partitions** of the actual
Blood encoders, builders, role selection, request and receipt functions. Each
rule has both normal and adverse witnesses. For codecs, a negative instant,
an escaped octet or a nullable element can be an adverse *successful* case.
The simulated TCP peer counts opens, captures the POST and feeds either one byte
or one complete response per read. Both builders see all 14 reply classes.
The model checks that sockets close, not that the server rolls anything back.

Rows cover each combination of omitted, null and present in three maps,
valid and malformed encoded objects, and the actual size boundaries ±1.
The access model crosses all eight user subsets with three requested levels;
the role model also checks all three request modes. Counter models substitute
15 numeric and nonnumeric forms in each counter separately. These are not
proofs over arbitrary SQL, types, application codecs, HTTP segmentations,
concurrent execution, memory consumption, persistence or authorization by a
particular server. [The separate application](../cmd/chcheck/events.blood)
exercises the real role grants, stored data, late failures and `system.query_log`.

| Rule | Source | Safety contract |
| --- | --- | --- |
| chwrites-scalar | sdk/clickhouse/value_encoding.blood:30 | Preserve scalar representations and reject malformed or overflowing explicit integers and decimals. |
| chwrites-octets | sdk/clickhouse/value_encoding.blood:48 | Escape all 256 possible bytes in top-level and quoted array positions without Unicode conversion. |
| chwrites-time | sdk/clickhouse/bind.blood:135 | Format signed fractional seconds without negating the minimum integer; UTC and naive equivalents floor to microseconds. Reject invalid duration precision. |
| chwrites-composite | sdk/clickhouse/bind.blood:20 | Distinguish bytes from arrays, null from literal backslash-N and nested NULL, quote keys, tuples and temporal elements. |
| chwrites-depth | sdk/clickhouse/value_encoding.blood:67 | Stop at 128 enclosing collections in both encoders without appending a partial JSON field. |
| chwrites-field | sdk/clickhouse/value_encoding.blood:105 | Encode JSON fields with lossless wide numbers, quoted decimals and nonfinite floats, nanosecond UTC timestamps in nested containers and replacement for invalid UTF-8; reject invalid raw values. |
| chwrites-identifier | sdk/clickhouse/insert.blood:31 | Split a qualified table only on its first dot, quote identifiers and reject missing parts or NUL. |
| chwrites-shape | sdk/clickhouse/insert.blood:39 | Require one object per row, checking decoded column keys for empty names, NUL and duplicates. |
| chwrites-union | sdk/clickhouse/insert.blood:46 | Emit one quoted column union without filling omitted keys; preserve explicit null and reject the empty union. |
| chwrites-row-limit | sdk/clickhouse/insert.blood:57 | Accept through 65,536 rows inclusive and refuse one more before sending. |
| chwrites-byte-limit | sdk/clickhouse/insert.blood:65 | Count JSONEachRow terminators against the 16 MiB inclusive batch limit. |
| chwrites-identity | sdk/clickhouse/database.blood:27 | Pick the requested or first higher configured user, or fail unavailable; use headers instead of URL credentials and retain read-only mode on fallback. |
| chwrites-role | sdk/clickhouse/prepare.blood:88 | Enforce the configured role and read restriction across reads, statements and batches, or reject invalid identity configuration. |
| chwrites-options | sdk/clickhouse/prepare.blood:127 | Reserve routing, identity, format and safety controls, require synchronous acknowledgement, pass ordinary and unknown settings to the server. |
| chwrites-defaults | sdk/clickhouse/prepare.blood:146 | Apply timestamp, tuple and omitted-key settings exactly once, honoring explicit choices but refusing duplicate settings. |
| chwrites-url | sdk/clickhouse/prepare.blood:158 | Count the whole URL including percent-encoded parameters against the 8,192-byte limit. |
| chwrites-counts | sdk/clickhouse/prepare.blood:29 | Admit through 32 parameters and 32 settings independently; refuse one more. |
| chwrites-counters | sdk/clickhouse/statement.blood:32 | Preserve integer and string counters through the full unsigned 64-bit range and reject invalid values without rounding. |
| chwrites-headers | sdk/clickhouse/statement.blood:41 | Require one matching nonblank ID and one complete unambiguous summary, including detection of escaped duplicate keys. |
| chwrites-lazy | sdk/clickhouse/insert.blood:89 | Unexecuted and rejected builders open no sockets. Empty batches return a default receipt before validation or transport. |
| chwrites-statement | sdk/clickhouse/statement.blood:26 | One POST carries unmodified SQL and separate parameters. Discard output only after checking the complete response; never retry on failure. |
| chwrites-batch | sdk/clickhouse/insert.blood:92 | One POST separates quoted SQL from JSONEachRow. Reject unexpected bodies, error headers, late exceptions and interrupted responses without replay. |
