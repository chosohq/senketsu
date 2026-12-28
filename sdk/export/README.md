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

## OpenAPI recording

Install a [generated recording policy](../../codegen/README.md#recording-policy-for-a-service) on the service. The default gateway, explicit gateway, private peer and scoped test peer bind it before application logging. Lookup uses service, method and the exact **destination template** before clipping, not the client-supplied path or query. Matched rewrites retain the public template in the trace. A missing or ambiguous target in a protected service omits the path and OTLP route and names the span by method alone (`HTTP` for an unknown method), as in the [stable HTTP span tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/src/telemetry/http.rs#L189-L243). Keep catalog names, templates, IDs and exporter resource attributes static and non-sensitive.

No request or response bodies are captured automatically. A protected context records the endpoint's `operationId`, method, route template, status, timing and span links. Free-form `ctx.log` messages, custom span names, resources, services and details are suppressed; only structural kinds and fixed framework diagnostics survive. Explicitly log a JSON copy only when the unmarked fields are suitable for the journal:

```blood
ctx.log_json(.Request, req.body_bytes())
ctx.log_json(.Response, reply.body.as_bytes())
```

These calls borrow bytes, not live mutable data. Use the correct direction and complete, uncompressed JSON. `log_json` emits **no event** for an unconfigured context, missing or ambiguous endpoint, sensitive endpoint, absent direction shape or full span budget. Otherwise the local log detail contains the schema projection: marked nodes become `"[REDACTED]"`, other declared siblings remain visible. Invalid JSON/UTF-8, unknown members, duplicate traversed keys, incompatible shapes, input over 64 KiB, parse depth over 16 or output over 1,024 bytes yield only `[WITHHELD]`, not a prefix. This is not request validation: missing properties are not required, masked subtrees need not match their documented type, and unmarked strings are not inspected for secrets.

The projection happens before `Telemetry.record`. Structural stdout and OTLP still never receive JSON details in their output. `Telemetry.Redacted` still removes all details and routes; install it **inside** the other telemetry layers (closest to the handler) to also hide names and routes before export. Without `Service.recording`, existing `ctx.log` and custom span behavior is unchanged. No filtering of unrelated contexts, direct `Trace` construction, application stdout or metric labels.

### Following a protected request through delivery

Carry `ctx.message()` from the active publish span. `msg.context("receipts")?` remains a structural-only context for an existing claim. The [storefront publisher](../../examples/storefront/orders.blood) and [worker](../../examples/storefront/workers.blood) use `publish_traced` and `claim_traced` without a payload policy. They preserve the subscription and original publish parent on retry. The delivery gets **no** HTTP projection or arbitrary application text. A consumer must not assume an upstream operation's field rules describe a broker message.

`bash tests/codegen.sh` regenerates the two policies used by the [live flow test](recording_flow_tests.blood) and checks their bytes. `bin/senketsu test` runs that test with real HTTP listeners for the gateway, scoped peer and OTLP receiver, and a disposable PostgreSQL broker. It checks original bytes after forwarding and redelivery, trace ancestry, nested and repeated references, malformed and duplicate keys, queue overflow, a rejected batch and recovery. No external telemetry destination is used.

**HTTP comparison boundary.** [Encore.rs API guide](https://encore.dev/docs/rs/primitives/apis#sensitive-endpoints-and-values), [tracing](https://encore.dev/docs/tracing#redacting-sensitive-data) and [Rust redaction reference](https://encore.dev/docs/rs/runtime/redaction) are live documentation. The comparison target is stable **v2.0.6**, not nightly: [precedence and parser tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/apispec/openapi.rs#L697-L947), [value traversal](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/apispec/openapi/redaction.rs#L274-L328), [lowering](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/routes.rs#L87-L168), [runtime policy](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_telemetry/src/redaction/mod.rs#L50-L102) and [safe-copy and unmatched tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_telemetry/src/redaction/tests.rs#L59-L155). Unlike Encore, Senketsu does not turn on default local payload capture, use deployed-mode switching, collect URL/header values or truncate projected HTTP copies. It rejects recursive models instead of masking re-entry; there is no support here for forms, compressed/streaming payloads, arbitrary schema composition, GraphQL, protobuf or gRPC.

## Topic recording

Topic payloads are **off by default**. Install a trusted `TopicPolicy` at the service's publish or consume call site only if **all unmarked wire fields** are safe for the local trace journal. This is a mask list, not an allowlist. An absent field is not an error: spell wire keys and aliases exactly. Use `[[]]` to mask the whole document. Do not load policy from a message, request, user input or transport metadata.

The [selector and parser](topic_redaction.blood) and [trace recorder](topic_recording.blood) do not require SQL or a broker. The example below uses the existing [PostgreSQL compatibility adapter](../broker/traced.blood); it is not an embedded NSQ implementation. The [private local operator](../../docs/pubsub-operator.md) has separate consent and projection rules. A topic trace policy never enables, populates or grants access to private payload history.

```blood
let policy = senketsu.TopicPolicy { service: "orders", rules: [
    senketsu.TopicRule { topic: "sales.new", target: .Publish,
        paths: [[.Field("billing")], [.Field("secret")]] },
    senketsu.TopicRule { topic: "sales.new", target: .Delivery("ship"),
        paths: [[.Field("address")], [.Field("secret")]] },
    senketsu.TopicRule { topic: "sales.new", target: .Delivery("file"),
        paths: [[.Field("tax")], [.Field("secret")]] },
] }
let id = sales.publish_traced(mut db, mut ctx, event, policy)?
let status = shipping.deliver_traced(mut db, "orders", policy) { mut conn, message, mut delivery =>
    handle_shipment(mut conn, message.data, mut delivery)?
}?
```

`sales` is a JSON `Topic<T>`, `shipping` its `ship` subscription. Give a separate worker its own `TopicPolicy` with that worker's service name; it needs no publish rule. The context supplies the publishing service and the worker supplies its own service, **not** the producer's. Rules are looked up anew for every call, delivery attempt and replay. An identical repeat is harmless. A conflicting or invalid entry disables only that exact target; neither stage falls back to the other, a namesake on another topic or an HTTP rule.

- `publish_traced` takes optional `ordering_key` and `meta`. Without `meta` the context supplies its publishable fields. A traced call uses the active producer as `traceparent`; other fields and attributes stay on the wire. `publish_batch_traced(mut db, mut ctx, items, policy)` uses each publication's metadata and a shared producer. Both encode once. Attempts that reach the broker retain their masked event even when the broker rejects them. Failed preflight and unsent ordered suffixes produce no payload event.
- `claim_traced(mut db, service, policy)` returns `Option<(Delivery<T>, Context)>` for manual settlement. Finish and record once per attempt, including failures. `deliver_traced` wraps a handler with that context, retries on handler failure, records success only after ack and records nothing when idle. Context setup precedes claiming so entropy failure cannot consume a lease. The existing claim, lease, ordering and settlement mechanisms are unchanged.
- The provider bridge's `CloudTopic.publish_traced(mut ctx, data, policy)` sends a context envelope. `CloudSubscription.pull_traced(service, policy)` accepts that envelope or a legacy JSON message and returns a message and context for manual settlement. Only a **qualified** `CloudSubscription` with `topic: .Some(...)` can record a copy; only its application `data` is projected. No envelope metadata, attributes, order key, token or error text is added to a trace.
- `policy.topic("orders", "sales.new")` returns a borrowed `TopicRedactor`. Calling `.publish(bytes)` or `.delivery("ship", bytes)` on it returns a `Payload` directly, without logging. Pass one complete UTF-8 JSON value. `.Field("pin")` matches every occurrence of the decoded name (including escapes), traversing arrays without consuming a step. `.MapValue` selects every value; `.MapKey` must be last and masks member names, **not** their values. Sensitive subtrees become `"[REDACTED]"`. Other bytes retain their original spelling. A redacted copy is telemetry, not a document to deserialize: map key masking can yield duplicate names, and a truncated copy may be incomplete JSON.
- Missing, invalid or conflicting policies return `.Nothing` before reading bytes. A policy has at most 256 rules; each rule has 1–128 paths, up to 128 steps per path, 1024 total steps and 256 bytes per key. Empty path **lists** never enable raw capture. Malformed input, invalid Unicode, non-null scalars encountered while descending a path or depth over Blood's 128-container bound return `.Withheld(.Malformed)`. Over 1 MiB returns `.Withheld(.TooLarge)`. `.Content { body, truncated }` caps the projected copy at a UTF-8 boundary at 64 KiB, after validating the entire input, including masked and truncated tails.
- Only sampled JSON `.Content` yields a log span under the producer or consumer. Raw, UTF-8 and Protobuf topic bindings never opt in by looking like JSON. A batch records at most 16 events and 256 KiB of projected bytes before the journal's 1024-byte detail cap. Names include a zero-based batch index for multiple items and `.truncated` on clipping. Existing span and journal limits still apply. Structural output and OTLP omit details, `Telemetry.Redacted` removes them, and no history endpoint is added. Direct application logging outside protected contexts is not intercepted.

Reference: [live TopicRedactor](https://encore.dev/docs/rs/runtime/redaction#topicredactor), v2.0.6 [selection and payload limits](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_telemetry/src/redaction/mod.rs#L404-L511), [JSON path tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_runtimecfg/src/redact/json/tests.rs) and [capture and batch tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/pubsub/manager.rs#L2442-L2545). Senketsu uses explicit typed policies rather than Rust schema derivation or automatic payload export. Its empty-policy refusal, parser depth and journal limits are stricter. [Local flow tests](topic_flow_tests.blood) use synthetic messages, PostgreSQL and a loopback OTLP receiver.
