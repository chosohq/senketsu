# Application metrics

`senketsu.MetricRegistry` is an in-process registry, not a global meter. Create
one at startup, borrow it in your application layer and monitoring handler,
and close it after joining writers and taking any final snapshot. This example
assumes a validated `plan: senketsu.Catalog` containing the `orders` service:

```blood
let metrics = senketsu.MetricRegistry.new(plan, [
    senketsu.Metric {
        scope: .Service("orders"), name: "created", kind: .Counter,
        labels: [("success", .Bool)], max_series: 2,
    },
    senketsu.Metric { scope: .Shared, name: "in_flight", kind: .UpDownCounter },
    senketsu.Metric { scope: .Global, name: "queue_size", kind: .Gauge },
    senketsu.Metric {
        scope: .Service("orders"), name: "latency", kind: .Histogram,
        unit: "ms", bounds: [1.0, 5.0, 25.0],
    },
], true)?
defer metrics.close()

let created = metrics.counter("orders", "orders.created", [("success", .Bool(true))])?
let active = metrics.up_down_counter("orders", "in_flight", [])?
let queue = metrics.gauge("", "queue_size", [])?
let timer = metrics.histogram("orders", "orders.latency", [])?
active.inc()?
created.inc()?
queue.set(2.0)?
timer.record(5.0)?
active.dec()?
```

Pass `false` as the last argument when there is no exporter, including ordinary
tests. Declarations and named bindings still validate, but recording does
nothing and both export methods return empty results. Use `true` to test
measurements explicitly. Construction, binding and writes fail with
`senketsu.MetricError`; decide how to handle recording failures independently
of any already-committed business operation.

## Scopes, labels and limits

- `.Service("orders")` binds only from `orders`, by `orders.created`.
  `.Shared` uses the raw name and accepts any service in the catalog. Its
  snapshot lists the services that successfully wrote in `recorded_by`;
  they share the same series for the same labels. `.Global` also accepts an
  empty caller for library code. Supply caller names from trusted wiring,
  never a request field. The registry checks declarations, not identities.
- Bindings must match the declared kind and exact label names and types.
  Labels are pairs such as `("code", .Int(200))`, `("cache", .Bool(true))`
  and `("zone", .Text("east"))`. Order at binding does not matter. Units
  and bounds come only from the declaration. Text is at most 128 UTF-8 bytes;
  ASCII control characters other than newline are rejected. Values are
  exported, **not redacted**. Prefer fixed categories; never use IDs, tokens,
  raw paths, query strings, user data or other unbounded values.
- Metric and label identifiers match `[A-Za-z_][A-Za-z0-9_]*` (96 and 32
  bytes respectively); `__` prefixes, label `le` and the `senketsu_` wire
  namespace are reserved. Units are optional, at most 32 printable non-space
  ASCII bytes excluding backslash. Duplicate or colliding declarations,
  including generated histogram and counter names, fail at construction.
- Up to 256 families, eight labels each. A new label combination takes one
  slot at bind time, up to `max_series` (default 16, range 1–1,024). Exceeding
  it returns `.Cardinality`; existing handles remain valid, with no eviction.
  The registry admits at most 16,384 potential sample lines: each family
  reserves its series limit (one if unlabelled) times one for scalar instruments
  or `number of finite bounds + 3` for a histogram.
- `Counter.add(u64)` is monotonic; `UpDownCounter.add(i64)` supports negative
  deltas. Gauge values and histogram observations must be finite `f64`.
  Overflow and nonfinite inputs leave prior measurements intact. Histogram
  bounds must be strictly increasing, finite and at most 1,000 in number.
  Empty bounds use the OpenTelemetry defaults: 0, 5, 10, 25, 50, 75, 100,
  250, 500, 750, 1,000, 2,500, 5,000, 7,500 and 10,000. No unit conversion.

## Reading measurements

Bind fixed combinations once and reuse the borrowed handles. Updates lock
only one family; histogram recording binary-searches the bounds and increments
one bucket. Snapshots are consistent per family, not transactions across
families. `metrics.snapshot()` returns owned, cumulative measurements sorted
by logical name and typed label tuple. Point labels follow declaration order.
Series appear only after a successful write. Histogram counts include the
upper bound and finish with an overflow bucket (`+Inf`).

`metrics.prometheus()` returns Prometheus text 0.0.4, not an OTLP batch.
Service dots and hyphens become underscores, counters get `_total` once and
up/down counters export as gauges. For example, the counter above emits
`orders_created_total{success="true"} 1`. On a **separate, access-controlled**
monitoring route, return:

```blood
http.Response.ok(metrics.prometheus())
    .with_content_type("text/plain; version=0.0.4; charset=utf-8")
    .with_header("Cache-Control", "no-store")
```

No listener, background task, remote provider, retention or final flush is
installed by the registry. For a local development app, provide
`senketsu.Telemetry.WithMetrics(registry)` over `senketsu.Telemetry.Local`
to include application samples in `/dev/metrics`. The [storefront](../../examples/storefront/runtime.blood)
binds a counter once at startup and increments it for successful checkouts.
`bin/senketsu metrics get orders_created_total` returns the labelled series.
The sample disables these measurements outside development; it does not
expose a public metrics endpoint. Never use secrets or unbounded user input
as labels. Trace redaction does not change metric labels.
See [the application-layer test](application_tests.blood) for borrowing the
registry and producing the HTTP response without opening a socket.

Run `blood --frozen test --engine native sdk/metrics/` after `bin/senketsu setup`.
