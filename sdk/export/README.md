# OTLP trace export

`senketsu.Telemetry.Otlp` wraps an existing `Telemetry` layer. Recording a
completed trace enqueues sampled spans in Blood's bounded `otel.SharedBatchProcessor`
and forwards the trace to the original layer. **Only `TraceExport.flush` sends HTTP.**
`Telemetry.recent()` and `Telemetry.metrics()` still use the wrapped layer,
including for traces with `sampled: false`. Those traces never enter the OTLP queue.

With Blood 0.0.25, use the `.Blood` packages `otel` and `http` in the application
that wires the layers. Include `.Env` in the `senketsu` and `otel` dependency
capabilities alongside `.Clock, .Fs, .Net, .Process, .Random, .Scheduler`.
Inside a scope providing `http.Client` and `std.sys.Clock`:

```blood
let resource = otel.Resource.with_service_name("storefront")
let exporter = otel.OtlpHttpExporter.new(otel.OtlpHttpConfig {
    endpoint: "http://127.0.0.1:4318/v1/traces",
})
provide {
    senketsu.Telemetry.Local,
    senketsu.Telemetry.Otlp(move resource, otel.BatchConfig.default()),
} {
    run_service()
    let _ = senketsu.TraceExport.flush(mut exporter)?
}
```

Replace `run_service()` with your workload. For a trusted **local collector only**,
the surrounding `provide` can use `std.sys.Host`, `http.DnsLookup` and
`http.ClientFetch(http.ClientFetchConfig { allow_http: true, allow_private_ips: true })`
at the program root. Blood's default live client refuses cleartext and private
addresses. For other collectors, supply the appropriate client and use
`otel.OtlpHttpConfig.from_env()?` with `std.sys.Env` for standard OTLP settings.
Blood 0.0.25's TLS is pre-alpha and unaudited.

- For long-running workloads, drive a single periodic flusher in a scoped task.
  Stop producers, join the task, then flush before leaving `provide`, including on
  error paths. There is no implicit timer or final flush. For
  [managed shutdown](../../docs/shutdown.md), provide
  `senketsu.FinalExport.Otlp(move config)` beside `Telemetry.Otlp`; the
  controller then owns the last flush, including after a drain timeout.
- Defaults: 2,048 queued spans, 512 per HTTP request, protobuf. Full queues drop
  new spans. A flush drains at most the entry count; the native exporter handles
  retries and partial success. A failed batch is dropped, `otel.Error` propagates,
  and later batches remain queued. `TraceExport.stats()` returns cumulative counts.
- Set the resource to the emitting process. Each span keeps its logical service,
  kind and resource as `senketsu.*` attributes. Use safe names and route patterns:
  OTLP omits `Span.detail`, but the local journal retains the original trace.
  Invalid IDs and unrepresentable timestamps are skipped before queue accounting.

`blood test --engine native sdk/export/` uses `http.Client.Stub` and decodes the
outbound protobuf with Blood's `otel` package. No collector is required.
## Local redaction

`bin/senketsu run --redact` sets `SENKETSU_REDACT=1` for the development runtime. It wraps gateway telemetry with `Telemetry.Redacted`. For background work, install `provide { senketsu.Telemetry.Redacted }` **before** constructing layers that capture the telemetry service when `runtime.redact` is true, as in [the storefront](../../examples/storefront/main.blood). Wrapping the HTTP listener alone does not intercept a worker's captured service.

The wrapper changes only the consumed trace. It removes paths, custom names, details, resource keys and arbitrary method/kind values, preserving service, IDs, timing, statuses and parent links. Keep service names and IDs free of sensitive data. This does not scrub application stdout, credentials, actual HTTP responses, separate exporters outside the layer, SQL explorer results or object contents.
