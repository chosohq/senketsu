# Inspect a running development app

Start the [storefront](../bin/README.md#local-development) with `bin/senketsu run` using **disposable local resources and synthetic data only**. In another terminal, use the same `PORT` (default `9400`). These commands read snapshots from the live dashboard. They never start an app, provision resources or open a database connection themselves.

```sh
curl -q --noproxy '*' -fsS "http://127.0.0.1:${PORT:-9400}/orders" >/dev/null
bin/senketsu trace list --service orders --status 200 --limit 5
id=$(bin/senketsu trace list --service orders --limit 1 | jq -er '.[0].id')
bin/senketsu trace get "$id" | jq '.segments[].spans[] | {service, kind, duration_us}'
bin/senketsu metrics list
bin/senketsu metrics get senketsu_requests_total
bin/senketsu postgres tables orders
bin/senketsu postgres schema orders orders
bin/senketsu postgres rows orders orders --limit 10 --offset 0
bin/senketsu bucket list invoices --prefix 1 --limit 10
```

Each successful inspection prints one JSON value. Missing IDs, metrics or resources, rejected queries, invalid arguments and failed requests exit nonzero with a diagnostic on stderr. An empty list is successful. `--limit` accepts 1–200 (default 50); `--offset` accepts 0–1,000,000 (default 0). Use `bin/senketsu trace --help` for all forms.

## Trace groups and metrics

- `trace list` returns `[{id, segment_count, segments}]`, newest completed group first. `--service` and `--status` (100–599) must match the **same** segment. Matching keeps the whole group; the limit counts groups, not segments.
- `trace get ID` takes a nonzero 32-digit hexadecimal ID, e.g. the `X-Trace-Id` response header. It returns one group with per-segment spans, including span and parent IDs. Segments are ordered by start time. Span times are relative to their own segment, not one shared clock.
- The local journal retains up to 200 completed segments and 2 MiB, drops individual records over 256 KiB, and resets on restart. Grouping only joins matching IDs in that journal. It cannot recover evicted spans, fetch a peer's history or infer missing links from timestamps.
- `metrics list` returns an array of `{name, value}` with a `labels` object on labelled samples. `metrics get NAME` returns a single unlabelled sample or an array for labelled series. For example, `bin/senketsu metrics get orders_created_total` after placing an order returns one series labelled `source=http`. The local request and error counters include background work; `senketsu_trace_bytes` measures retained journal bytes. [Application metrics](../sdk/metrics/README.md) are process-local. For exact 64-bit integer text, scrape `/dev/metrics` directly rather than relying on jq's numeric precision.

## Pub/Sub

For **publication history, queue filters, topic-wide controls, bulk release, discard, purge, publishing and queue MCP**, see the separate [private operator](pubsub-operator.md). The forms below use only the dashboard and its structural journal.

With the local storefront running, open `/#pubsub` or use:

```sh
bin/senketsu pubsub pause issue-receipt
curl -q --noproxy '*' -fsS --json '{"shopper":"demo","total":6100,"currency":"IDR"}' \
  "http://127.0.0.1:${PORT:-9400}/orders"
bin/senketsu pubsub queue issue-receipt
bin/senketsu pubsub resume issue-receipt
bin/senketsu pubsub history issue-receipt --limit 10
bin/senketsu pubsub failed issue-receipt
```

Every queue command accepts `TOPIC SUBSCRIPTION` or `TOPIC.SUBSCRIPTION`, for example `bin/senketsu pubsub queue order-placed issue-receipt`. Use the full pair when multiple topics have `notify`: `pubsub pause orders.created notify` never pauses `orders.paid.notify`. An ambiguous short name, unknown pair or queue outside the mounted workload's grants is not dispatched. In the dashboard select the row for the intended topic. The inspector callback receives the [same key as the consume grant](../codegen/discovery/README.md#reusing-a-subscription-name); the response reports `topic` and the local `subscription` separately.

- `queue` lists outstanding work in queue position order, not necessarily delivery order. `waiting` includes delayed retries; `active` means the lease is live. `failed` lists dead letters, newest failures first.
- `history` shows recent changes, newest first. `show SUBSCRIPTION ID` includes the current row, if any, before that message's retained transitions. IDs are decimal **strings** so they round-trip through JSON. Entries contain state, attempt, byte count, timestamp and optional trace ID. They omit bodies, attributes, ordering keys and failure reasons. Trace links require the corresponding trace to still be in memory.
- `pause` stops new claims after the change commits, not publishing, expiry, already-started claims or in-flight work. It persists through app restarts. `resume` allows claims again.
- `bin/senketsu pubsub release issue-receipt ID` acts on one delivery in its **current** state. Review the original handler's effects first: a duplicate delivery can repeat them. In the dashboard, confirm **Release** on a delayed retry in Queue or a dead letter in Dead letters. Both paths recheck the current subscription filter. A paused subscription stays paused.
  - `release: "woken"` ends retry backoff **in place**, keeping the retention deadline. `release: "requeued"` puts a dead letter at its key's tail with fresh retention. Both keep the ID, reset attempts to zero and record `released`; the next claim starts at one.
  - `release: "discarded"` means the filter excluded the stored attributes. The broker **removes** this delivery instead of redelivering it. Check `show SUBSCRIPTION ID` for the `discarded` transition. Widening the filter later cannot restore it.
  - Missing, waiting (including retries already due), in-flight and expired nonterminal messages are not eligible (HTTP 409). A release response is a snapshot, not confirmation that a handler has run. If it fails after the change may have committed, check `show` before acting again.
- Controls are disabled whenever `SENKETSU_PREVIEW_HOST` is configured. This does **not** make the rest of the dashboard safe to share. The inspector is for the [local PostgreSQL broker](../sdk/broker/README.md#local-inspection), not a cloud queue.

## PostgreSQL and objects

`postgres tables DATABASE` lists up to 1,000 public tables. `schema DATABASE TABLE` describes columns and keys; `rows DATABASE TABLE` reads a page in the explorer's physical order. Use simple table identifiers (letters, digits and underscores, not starting with a digit, up to 63 bytes). Results contain `columns`, `rows` (text cells or JSON `null`) and `total`.

For a custom read, explicitly enable SQL **when starting the app**: `SENKETSU_SQL=1 bin/senketsu run`. This also enables the dashboard's insert controls. The CLI exposes no insert command. Use `-` to read from stdin instead of putting SQL in the argument list. Keep secrets out of statements: PostgreSQL can log query text independently.

```sh
bin/senketsu postgres query orders 'SELECT id, total FROM orders ORDER BY id' --limit 25
printf '%s\n' 'SELECT currency, sum(total) FROM orders GROUP BY currency' |
  bin/senketsu postgres query orders -
```

The CLI accepts a single `SELECT` up to 8,192 bytes, with no comment delimiters or internal semicolons, even inside strings. The [explorer](../sdk/database/explorer.blood) runs a cursor in a read-only transaction with a five-second statement timeout and rolls back the query savepoint. This is not a sandbox for untrusted SQL or side-effecting functions. Counting `total` may scan beyond the requested page.

`bucket list BUCKET` returns keys, sizes, content types, ETags and revisions, not object bodies or user metadata. An optional literal `--prefix` (1–1,024 bytes) is applied before `--offset` and `--limit`. Bucket and trace filters are client-side and do not reduce the dashboard response size.

## Boundaries and verification

`bin/senketsu mcp` starts the [read-only Blood MCP server](../cli/mcp/README.md) over stdio against an already running development app. `bin/senketsu run --redact` withholds route text, custom operation names, resource labels, logs and details in the local journal. This does not change live payloads or restrict the database explorer.

The HTTP inspection commands only call `http://127.0.0.1:$PORT/dev/` with proxying and redirects disabled, a 15-second request timeout and a 4 MiB response cap. They reject nonlocal profiles, cloud targets, binding to all interfaces and explicitly disabled development mode. A loopback port does not authenticate the server or isolate other local users. Don't point the app at real data or expose its dashboard. Diagnostics omit raw response bodies and database errors. Span details (including log messages and SQL text) are omitted, but application-defined names, keys and requested database results can still be sensitive.

After `bin/senketsu setup`, with Bun 1.5.0 and local Docker available, run `bash tests/debug.sh` from the checkout with the storefront stopped. It boots `bin/senketsu run` against fresh PostgreSQL and Redis containers and temporary file storage, checks SQL off and on, and exercises a multi-segment fixture built from the live journal. It does not test cloud providers.

The separate [PostgreSQL migration commands](../sdk/database/README.md#local-migration-cli) use the checkout-managed database directly, not the HTTP explorer. Start with `bin/senketsu postgres status -d orders`. `postgres migrate` and the opt-in `postgres mcp` server can change local data without enabling developer SQL.
