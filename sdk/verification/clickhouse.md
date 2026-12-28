# ClickHouse prepared reads and writes

These models call the production request, response, stream and row functions.
The TCP peer runs on Blood's simulated network. It counts requests, splits
replies, injects malformed data or disconnects, and checks for outstanding
sockets. Request partitions cover local targets, limits, reserved and normal
settings, explicit IDs and escaped parameters. Response partitions cover
UInt16 and two-column string frames, zero through three rows, bad projections, early
returns, server errors, and each split point in representative headers,
rows and exception messages. Exhaustion is not over all SQL, byte strings,
interleavings or possible projections. It does not prove the HTTP library,
server or OS. In particular the model checks cancellation settings and
socket release, **not** eventual server cancellation. The disposable
`tests/clickhouse.sh` checks that separately in `system.processes` and
`system.query_log`.

Column type models exercise `ClickHouseType.parse`, `is_nullable` and `display`
on actual Blood values. Domains are the 1 MiB boundary, complete/trailing
names, canonical scalar names and their lowercase spellings, eight wrappers
at depths 1/127/128/129 around `UInt8`, eight
numeric argument sites crossed with signed/unsigned edges and malformed
tokens, escaped and incomplete quoted metadata, scalar and composite aliases,
outer-nullable versus nested-nullable shapes, complete and broken compound
lists, balanced and broken opaque arguments, and canonical display examples.
Exhaustion is over those inputs, not arbitrary metadata, ClickHouse DDL
validity, resource consumption, or RowBinary byte decoding. Widths describe
the SDK wire type fields, not server-side limits on column definitions.

RowBinary models call the production value and varint readers on in-memory byte slices and already parsed types. Inputs include every possible next byte after zero to nine fixed continuation bytes, every most-significant byte with zero lower bytes for native integers, selected wide-integer extrema, decimal precision boundaries with four scale choices and three signed amounts, floating bit classes and timestamp, address and binary fixtures. Tag models vary all one-byte flag, enum and discriminator values plus selected signed Enum16 codes. The composite model varies every prefix of one nested tuple containing a duplicate-key map; limit models use boundary sizes for wire length, combined child slots, label replication and nesting. These partitions do not exhaust all bit combinations, JSON syntax, schemas, transport segmentations or arbitrary streams. A separate two-column model varies the available wire, label and child budgets by one unit and injects partial and malformed second columns. The models do not cover the compiler, allocation overhead or ClickHouse itself.

Row models run the production decoders on finite in-memory rows, not the wire decoder.
Domains include 0–3 columns, named and positional projections, representable and
out-of-range integer boundaries, selected exact texts, fractional seconds either
side of the epoch, aliases, nested arrays, tuple and map records, JSON, UTF-8 and
identifier samples. These are not proofs over all values, time zones, compiler
derives, custom codecs, tuple arities or allocation costs. The infallible `get`
assertion is checked separately with native trap-child tests; lookup proofs use
`try_get` on adverse inputs and compare `get` on accepted inputs.

Parameter models cover all single bytes at top level and inside an array,
selected scalar extrema, clocks, addresses, nulls, map order, nested values,
and request size and depth boundaries. Insert models exercise the production
JSON and identifier writers on records, maps and malformed rows, including
missing versus explicit null, UTF-8 replacement, and size limits. Write models
cross the two consuming builders with the simulated TCP peer, complete,
truncated, contradictory and rejected replies, raw server counters and
per-call settings. They check the exact POST, preflight failures, attempt
count and socket release. They do not prove all possible caller values,
arbitrary serializers, database defaults, server timing, proxy behavior,
commit outcomes or idempotency. The disposable test compares summaries with
the query log and drops two replies **after** ClickHouse confirms the writes.

| Rule | Source | Safety contract |
| --- | --- | --- |
| clickhouse-request | sdk/clickhouse/prepare.blood:152 | Construction is lazy. One fetch sends one independent loopback POST with bound values outside the unchanged SQL; invalid targets, IDs or parameters never reach transport. |
| clickhouse-settings | sdk/clickhouse/prepare.blood:62 | Reject ambiguous or reserved settings; caller settings cannot replace the database, readonly mode, bounded execution, response format, identity or cancellation policy. |
| clickhouse-bounds | sdk/clickhouse/prepare.blood:92 | Enforce request and response limits including 1 MiB, 4096 rows, throwing overflow, at most ten server seconds and fifteen total client seconds. |
| clickhouse-head | sdk/clickhouse/stream.blood:53 | Only status 200, no exception code, matching nonblank query ID and compatible output format permit opening the stream. |
| clickhouse-header | sdk/clickhouse/response.blood:51 | Consume only a complete, valid header with 1–4096 UTF-8 names and parsed types, retaining metadata in wire order. |
| clickhouse-incremental | sdk/clickhouse/response.blood:150 | Yield complete rows before EOF, retaining a split row until complete; no duplicates, skipped rows or partial successes. |
| clickhouse-eof | sdk/clickhouse/stream.blood:78 | EOF is stable, but truncated headers and rows fail; a terminal wire error is reported once. |
| clickhouse-exception | sdk/clickhouse/response.blood:92 | A split tagged exception, or a legacy exception with broken HTTP framing, follows complete rows and is never returned as data. |
| clickhouse-error | sdk/clickhouse/response.blood:3 | Server errors retain name, message and exception code, preferring the header; other errors have no server code. |
| clickhouse-cancel | sdk/clickhouse/stream.blood:23 | Every read requests cancellation on disconnect. Explicit cancellation closes promptly, reports Canceled once and never makes another request. |
| clickhouse-close | sdk/clickhouse/stream.blood:18 | Early return, visitor stop, exhaustion, malformed responses and transport failures release the connection without replay. |
| clickhouse-projection | sdk/clickhouse/stream.blood:94 | A conversion failure consumes exactly the offending row; manual traversal can continue, while a failed collecting call closes immediately. |
| clickhouse-first | sdk/clickhouse/stream.blood:118 | The first-row helper returns None for an empty stream and otherwise decodes just the first row. |
| clickhouse-optional | sdk/clickhouse/stream.blood:125 | Optional reads return none or the sole row, probing for a second raw row without decoding it into the requested type. |
| clickhouse-one | sdk/clickhouse/stream.blood:134 | Exactly-one reads distinguish NoRows and TooManyRows from a sole value and decoding or wire failures. |
| clickhouse-all | sdk/clickhouse/stream.blood:139 | Collection returns every row in order or an error, never a successful prefix. |
| clickhouse-collection | sdk/clickhouse/stream.blood:151 | Each row charges its wire header size plus copied enum and time zone labels against a 16 MiB collection limit. |
| clickhouse-split | sdk/clickhouse/response.blood:150 | A partial second column cannot yield a row. Legacy exception-like bytes inside a string do not defer delivery until EOF. |
| clickhouse-transport | sdk/clickhouse/prepare.blood:52 | Map cancellation, over-limit, malformed and unreachable failures to distinct typed errors without echoing the transport URL. |
| clickhouse-isolation | sdk/clickhouse/prepare.blood:12 | Settings, parameters and query IDs belong only to the prepared call, including when a different preparation is rejected. |
| clickhouse-types-name | sdk/clickhouse/types.blood:11 | A type name is at most 1 MiB and consumes exactly one type apart from ASCII whitespace; bad or trailing input returns Decode. |
| clickhouse-types-scalar | sdk/clickhouse/types.blood:149 | Canonical scalar names select their exact wire variants; a lowercase misspelling is unknown or opaque, never equivalent. |
| clickhouse-types-depth | sdk/clickhouse/types.blood:145 | Count all enclosing typed wrappers, including erased ones, refusing a 129th type before descending. |
| clickhouse-types-number | sdk/clickhouse/types.blood:79 | Numeric arguments require decimal digits with only an optional minus sign and fit both i64 and their destination widths without truncation. |
| clickhouse-types-quotes | sdk/clickhouse/types.blood:41 | Quoted labels, zones and tuple identifiers decode backslashes and doubled delimiters without splitting UTF-8 and reject unfinished strings. |
| clickhouse-types-alias | sdk/clickhouse/types.blood:144 | Resolve wire aliases and transparent wrappers without confusing an unknown bare name with a known type. |
| clickhouse-types-nullable | sdk/clickhouse/types.blood:20 | Only an outer Nullable after wrapper resolution is nullable, never a nullable child of a collection. |
| clickhouse-types-structure | sdk/clickhouse/types.blood:211 | Keep map key/value order, tuple field names and variant discriminator order and reject incomplete or empty argument lists. |
| clickhouse-types-opaque | sdk/clickhouse/types.blood:93 | Ignore parentheses inside quoted arguments, reject unbalanced lists and preserve unsupported names rather than guessing a binary layout. |
| clickhouse-types-display | sdk/clickhouse/types.blood:249 | Canonical display normalizes aliases and spacing, escapes apostrophes in labels and zones, and retains unsupported type spelling. |
| clickhouse-binary-varint | sdk/clickhouse/rowbinary.blood:13 | Canonical unsigned varints consume exactly their encoding. Short input, overflow and redundant high groups never commit the cursor. |
| clickhouse-binary-integer | sdk/clickhouse/rowbinary.blood:99 | Little-endian 8–64 bit signed and unsigned values and signed 64-bit intervals retain the correct width and sign. |
| clickhouse-binary-wide | sdk/clickhouse/rowbinary.blood:107 | Signed and unsigned 128- and 256-bit integers retain their full decimal magnitude and sign, including signed minima. |
| clickhouse-binary-decimal | sdk/clickhouse/rowbinary.blood:114 | Decimal selects the signed 4-, 8-, 16- or 32-byte representation by precision, retains exact scale and rejects invalid precision or scale. |
| clickhouse-binary-float | sdk/clickhouse/rowbinary.blood:111 | Float32 and Float64 preserve wire bits and BFloat16 expands into the high half of Float32 without rounding. |
| clickhouse-binary-bytes | sdk/clickhouse/rowbinary.blood:119 | String consumes its length prefix and FixedString its specified width, preserving embedded NUL, padding and non-UTF-8 octets. |
| clickhouse-binary-json | sdk/clickhouse/rowbinary.blood:124 | JSON preserves the supplied text and rejects malformed UTF-8, malformed JSON or trailing documents. |
| clickhouse-binary-time | sdk/clickhouse/rowbinary.blood:140 | Date, timestamp and duration values keep their respective signs, units, precision and optional time zones. Precision above nine fails. |
| clickhouse-binary-address | sdk/clickhouse/rowbinary.blood:135 | UUID uses two little-endian halves, IPv4 a little-endian word and IPv6 network-order bytes, rendered as canonical text. |
| clickhouse-binary-flags | sdk/clickhouse/rowbinary.blood:32 | Bool and Nullable accept only zero or one. Null omits its payload and bare Nothing consumes its placeholder. |
| clickhouse-binary-enum | sdk/clickhouse/rowbinary.blood:152 | Enum8 and Enum16 require a matching signed code and yield its label, never an invented default. |
| clickhouse-binary-variant | sdk/clickhouse/rowbinary.blood:203 | Variant selects its payload by zero-based wire order or yields null for 255. Unmapped discriminators and selected unsupported types fail decoding. |
| clickhouse-binary-composite | sdk/clickhouse/rowbinary.blood:177 | Nested arrays, tuples and maps preserve order and duplicate keys. No incomplete child can publish a partial value or advance the caller's cursor. |
| clickhouse-binary-limits | sdk/clickhouse/rowbinary.blood:217 | A value is limited to 1 MiB on the wire, 65,536 aggregate child slots (two per map entry), 1 MiB of copied enum and zone labels and 128 levels including the leaf. |
| clickhouse-binary-commit | sdk/clickhouse/rowbinary.blood:217 | When columns share a budget, only successful reads charge wire bytes, child slots and labels. Failed reads leave the budget and cursor available for retry. |
| clickhouse-row-metadata | sdk/clickhouse/row.blood:8 | Keep column names, server types, parsed types and raw values in order through borrowed and consuming access; reject mismatched metadata counts. |
| clickhouse-row-lookup | sdk/clickhouse/row.blood:33 | Resolve the first exact name or zero-based index; distinguish missing positions and names from typed decoding errors. |
| clickhouse-row-targets | sdk/clickhouse/row.blood:60 | A raw stream handoff preserves the row, and consuming typed decode agrees with borrowed deserialization on success and failure. |
| clickhouse-row-fields | sdk/clickhouse/row_containers.blood:52 | Match reordered and renamed fields or aliases without accepting an absent required field or duplicate assignment. |
| clickhouse-row-shape | sdk/clickhouse/row_containers.blood:95 | Read tuples positionally at exact width, scalars from one column and named maps by key. |
| clickhouse-row-integer | sdk/clickhouse/row_scalars.blood:88 | Narrow integer values only inside the target's signed or unsigned range. |
| clickhouse-row-exact | sdk/clickhouse/row_scalars.blood:118 | Keep decimal scale and wide text, allow fractional floats and reject fractional or overflowing whole-number conversions. |
| clickhouse-row-numeric | sdk/clickhouse/row_scalars.blood:61 | Accept Bool and integer zero or one as booleans, not arbitrary numbers; preserve finite floats and reject finite overflow on narrowing. |
| clickhouse-row-binary | sdk/clickhouse/row_scalars.blood:9 | Return exact bytes including NUL and reject malformed UTF-8 as text. |
| clickhouse-row-nullable | sdk/clickhouse/row.blood:136 | Nullable elements preserve absence and array order; a required element cannot take NULL. |
| clickhouse-row-containers | sdk/clickhouse/row_containers.blood:3 | Read tuple records by position and map records by key, including integer-key maps; reject shape and key mismatches. |
| clickhouse-row-date | sdk/clickhouse/row_time.blood:15 | Calendar dates and epoch-day values round-trip, including before 1970; reject days outside the calendar domain. |
| clickhouse-row-utc | sdk/clickhouse/row_time.blood:28 | Derive UTC text, epoch seconds and fractions independently of the column zone; reject invalid scale or unrepresentable timestamps. |
| clickhouse-row-duration | sdk/clickhouse/row_time.blood:55 | Duration ticks retain sign and scale, truncate whole seconds toward zero and refuse invalid precision. |
| clickhouse-row-enum | sdk/clickhouse/row_derive.blood:34 | Resolve enum labels and renamed variants, refusing unknown names or malformed payloads. |
| clickhouse-row-json | sdk/clickhouse/row_json.blood:41 | Keep JSON text, parse nested fields for typed targets, and refuse malformed, trailing or excessively nested typed documents. |
| clickhouse-row-identifiers | sdk/clickhouse/row_scalars.blood:37 | Read typed UUID and IP literals without changing their text; reject malformed identifiers and wrong address families. |
| clickhouse-param-scalar | sdk/clickhouse/param.blood:8 | Preserve signed, unsigned, floating, boolean and identifier representations and reject malformed explicit numeric text. |
| clickhouse-param-calendar | sdk/clickhouse/param.blood:136 | Bind dates as calendar text and timestamps as signed fixed-point epoch seconds without zone conversion or unsigned wraparound. |
| clickhouse-param-escape | sdk/clickhouse/param_text.blood:3 | Encode each byte once under the correct top-level or nested Escaped rules; retain non-UTF-8 bytes. |
| clickhouse-param-null | sdk/clickhouse/param.blood:162 | Distinguish an absent option or explicit NULL from a provided value and from literal backslash-N, including inside a composite. |
| clickhouse-param-array | sdk/clickhouse/param.blood:48 | Byte vectors and slices bind as String; wider integers, explicit arrays, nested vectors and parameter vectors keep their array shape. |
| clickhouse-param-composite | sdk/clickhouse/param_text.blood:46 | Bind maps and tuples with isolated quoted members and exact decimal scale; invalid members fail the entire conversion. |
| clickhouse-param-limits | sdk/clickhouse/param_text.blood:90 | Reject parameter depth over 128 or escaped output over 8192 bytes. |
| clickhouse-param-wire | sdk/clickhouse/prepare.blood:18 | Keep typed and legacy parameters separate from SQL and URL controls; refuse duplicates across both, invalid names, excess count or an oversized encoded request. |
| clickhouse-insert-table | sdk/clickhouse/insert.blood:30 | Quote database and table separately at the first dot, escaping backticks and backslashes and rejecting empty or invalid components. |
| clickhouse-insert-shape | sdk/clickhouse/insert.blood:38 | Require a complete JSON object with distinct decoded field names per row and a nonempty column union per nonempty batch. |
| clickhouse-insert-defaults | sdk/clickhouse/insert.blood:55 | Quote the first-seen union once and keep omitted fields, explicit null and provided values distinct in the newline-delimited body. |
| clickhouse-insert-text | sdk/clickhouse/insert_value.blood:10 | Insert dates, precise timestamps and UUIDs as text; explicit byte fields use UTF-8 replacement, unlike raw binary parameters. |
| clickhouse-insert-json | sdk/clickhouse/insert_value.blood:73 | Emit typed fields as one JSON value; preserve wide numbers, decimal strings, tuples and maps, and never append partial output on failure. |
| clickhouse-insert-limits | sdk/clickhouse/insert.blood:56 | Refuse over 65,536 rows, over 16 MiB of body including line endings, or oversized SQL before sending any batch. |
| clickhouse-write-settings | sdk/clickhouse/prepare.blood:127 | Send synchronous defaults once, wait for explicitly asynchronous inserts, protect execution limits and keep insert format settings local. |
| clickhouse-write-summary | sdk/clickhouse/exec.blood:44 | Require three unique, exact u64 server counters, accepting strings or integers and ignoring unrelated fields. |
| clickhouse-write-lazy | sdk/clickhouse/exec.blood:31 | Discarded builders, invalid calls and empty batches do not connect; an empty insert yields a default result. |
| clickhouse-write-post | sdk/clickhouse/exec.blood:88 | Execute one independent POST with unchanged SQL and escaped typed parameters or a separately quoted JSONEachRow query and data body. |
| clickhouse-write-id | sdk/clickhouse/exec.blood:64 | Accept a single generated or matching supplied nonblank server ID and unambiguous summary and tag headers. |
| clickhouse-write-errors | sdk/clickhouse/exec.blood:67 | Reject HTTP failures, exception headers, tagged or legacy late errors and unexpected insert data; statements discard result rows. |
| clickhouse-write-once | sdk/clickhouse/exec.blood:91 | Close the socket on every exit without replay after a redirect, disconnect, truncated response, oversized body or malformed receipt. |
