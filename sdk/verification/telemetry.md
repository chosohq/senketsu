# Telemetry: modeling assumptions, limitations and effects

Scope: Senketsu's implemented contracts, especially docs/release.md:16 and
docs/runtime.md:31–39, not every feature in the Encore comparison. The unit of
recording is a completed segment, not an entire distributed request. Trace IDs
correlate work; they and request fields are not credentials. Assume trusted
caller wiring, safe service names and IDs, explicit instrumentation with static
templates, balanced application spans above the root, and representable totals.
Generated recording policy is installed on a trusted service before routing.
Assume honest request/response direction and schema markings on explicit JSON
log calls, not that unmarked strings are safe. Models use representative
schemas, data and budgets, not all possible JSON or the generator itself.
Separate stdout, manual traces, other contexts and metric labels are outside
the interceptor. There is no automatic HTTP payload collection.

Model clocks, entropy, collector responses and task scheduling as finite inputs.
Treat mutex sections as atomic, with a single flusher and potentially concurrent
producers. The contracts concern observations at those boundaries, not thread
fairness, delivery guarantees, memory allocation, randomness quality or real
network and disk behavior. Dashboard selection and storefront wiring require
abstractions: Blood does not execute Vue or boot a deployed worker. No claim
about browser rendering, spreadsheet execution, arbitrary input lengths or all
integer and floating-point values follows from a finite model. Gateway admission,
peer authentication, broker encoding, worker drain and CLI/MCP policies belong
to their respective inventories.

The protocol states store finite event histories. Replaying each reachable
prefix reconstructs mutable SDK state without putting locks, borrowed handles
or services inside the verifier's hash keys. Events are distinct operations,
not an exploration depth limit. Schedules cover nested opens/closes, replacement
and refusal, delivery after the publishing span closes, journal pressure,
collector failure and recovery, competing metric writes and late dashboard
responses. Independent expected values use stacks, byte totals, pending names,
arithmetic counts and selected IDs. Stateless cases cross input classes and
limits. Verify the model, not every possible sequence or every implementation.

The tests run the SDK context, field, journal, redaction, structural projection,
span enqueue, OTLP exporter, metric registry and dashboard response code. Blood's
in-memory HTTP transport captures real requests and supplies chosen responses;
the exporter model also admits new spans during a flush. Host-dependent layers
cannot be installed directly inside a pure verifier, so the model composes
enqueue with local recording and models the stdout sampling gate, handler
instrumentation, worker capture and checkout recording. The Vue selections
are translations over representative data, not a check that the JavaScript
and Blood implementations cannot drift. Real receiver behavior, OS writes,
application wiring and dashboard code still need the integration tests.
Recording models include the generated portal policy, synthetic delivery
receipts and a bounded queue with a failed first flush. The separate
sdk/export/recording_flow_tests.blood fixture runs real loopback listeners,
PostgreSQL publication and retries, and a rejecting then accepting OTLP
receiver. Neither the proofs nor the fixture certify an arbitrary collector.

Topic models use trusted, explicitly supplied service and wire-field policies,
not inference about arbitrary JSON or source annotations. They cross producer,
consumer and same-named subscription identities with absent, conflicting,
unsupported and malformed inputs; selected byte limits and UTF-8 cuts; and
fixed-clock traces with sampled, failing and repeated calls. SQL frames and
HTTP responses model the broker and bridge boundaries; real PostgreSQL,
redelivery, replay and collector recovery run in sdk/export/topic_flow_tests.blood.
The discovery model represents the method-to-grant table, not a proof of Bun.

| Rule | Source | Safety contract |
| --- | --- | --- |
| telemetry-trace-seed | sdk/trace.blood:63 | Starting a segment fails on random-source failure, a seed other than 24 bytes or a resulting zero trace ID. |
| telemetry-trace-parent | sdk/trace.blood:65 | A valid parent supplies the trace ID, root parent and sampling bit; absent or invalid parents start a sampled local trace without a parent. |
| telemetry-trace-root | sdk/trace.blood:75 | Starting a context creates a server root except for SUB and RELAY, which create consumer roots. |
| telemetry-span-ancestry | sdk/trace.blood:108 | Each recorded span gets a distinct nonzero 16-hex-digit segment-local ID and links to the active parent; end closes in reverse order. |
| telemetry-active-parent | sdk/trace.blood:89 | The outbound traceparent identifies the active recorded span and preserves sampling, or is empty with no active span. |
| telemetry-span-limit | sdk/trace.blood:104 | A context records at most 128 spans including its root; ending skipped operations cannot close a recorded span. |
| telemetry-text-limits | sdk/trace.blood:113 | Clip on UTF-8 boundaries to 63 service, 16 method, 512 pattern, 32 kind, 160 name, 128 resource and 1024 detail bytes. |
| telemetry-span-time | sdk/trace.blood:137 | Segment offsets and durations use elapsed monotonic microseconds, saturating backwards intervals at zero. |
| telemetry-span-finish | sdk/trace.blood:141 | Finish preserves completed outcomes, fails unfinished children and sets the segment status and root success from status below 400. |
| telemetry-context-log | sdk/trace.blood:124 | A context log records a completed info span of kind log under the active span without changing the enclosing operation. |
| telemetry-field-name | sdk/fields.blood:18 | Accept field names of 1–63 bytes starting with a lowercase letter, then lowercase letters, digits or internal hyphens, excluding the senketsu- prefix. |
| telemetry-field-codec | sdk/fields.blood:41 | Field values round-trip as unpadded base64url JSON; reject malformed encoding, invalid UTF-8 and incompatible typed JSON. |
| telemetry-field-size | sdk/fields.blood:19 | Encode and decode enforce the encoded-value limit of 4096 bytes, reduced to 1024 for message fields. |
| telemetry-field-budget | sdk/fields.blood:31 | A context holds at most 64 distinct field names and 8192 encoded value bytes, charging a replacement only for its new value. |
| telemetry-field-replacement | sdk/fields_tests.blood:32 | Successful replacement updates just that name and its opt-in flag; rejected writes preserve every previous entry. |
| telemetry-field-isolation | sdk/fields_tests.blood:17 | Context fields are request-local and neither their plaintext nor encoded contents are serialized into completed traces. |
| telemetry-field-peer | sdk/fields.blood:55 | A peer import reads only the named context header, validates its typed value before installation and leaves an absent field unchanged. |
| telemetry-field-forwarding | sdk/fields_tests.blood:19 | Only resolved clients forward context-field headers; a manually supplied origin receives none. |
| telemetry-publish-link | tests/multiworker.sh:49 | Delivery and relay roots follow the captured publish span, including on retry, rather than a later active span or an unrelated segment. |
| telemetry-safe-inputs | docs/design.md:9 | Framework-generated spans use route and SQL templates, not private path parameters, query values, authorization headers, bodies or SQL arguments. |
| telemetry-policy-catalog | sdk/export/recording.blood:59 | Reject wrong service, duplicate operation names or targets, undeclared routes, oversized policies and malformed projection trees when validating a catalog. |
| telemetry-policy-target | sdk/export/recording.blood:77 | Match the service, method and full destination template before clipping; ambiguous or missing matches in a protected service grant no payload visibility. |
| telemetry-policy-text | sdk/trace.blood:110 | Protected spans retain structural kinds, ancestry, timing and outcomes, not caller-provided service, names, resource, detail or free-form log messages. |
| telemetry-policy-copy | sdk/export/recording.blood:90 | Explicit JSON copies mask marked subtrees and repeated array elements in the selected direction while retaining declared safe siblings and leaving input bytes unchanged. |
| telemetry-policy-withhold | sdk/export/recording.blood:130 | Withhold malformed JSON, unknown fields, duplicate traversed keys, shape mismatches, input above 64 KiB and projections exceeding 1024 bytes, never a raw or partial fallback. |
| telemetry-policy-limits | sdk/export/recording.blood:139 | No JSON log span without a policy and direction shape, on a sensitive endpoint or after 128 spans; skipped logs do not change the active span. |
| telemetry-policy-sinks | sdk/trace.blood:77 | Gateway replies retain original bytes and metadata; journal, structural and OTLP projections exclude marked values, with stricter redaction still removing all details. |
| telemetry-policy-miss | sdk/export/recording.blood:160 | An unresolved or ambiguous protected target emits no path or OTLP route, and uses the method alone or HTTP for an unknown method as its span name. |
| telemetry-policy-consumer | sdk/export/recording.blood:174 | Delivery.context joins both initial and repeat claims to the publish span using the subscription name, not the message body, fields, attributes, ordering key or application text. |
| telemetry-policy-backpressure | sdk/export/recording_flow_tests.blood:128 | Queue overflow, failed flush and recovery never expose protected input in the journal or OTLP bytes, including the rejected batch. |
| telemetry-topic-target | sdk/export/topic_redaction.blood:47 | Exact service and topic plus publish or the named subscription select one independent rule; an absent or invalid identity never falls back to another target. |
| telemetry-topic-conflict | sdk/export/topic_redaction.blood:73 | Identical rules agree, but disagreement or an unusable repeated entry permanently denies that target alone, regardless of order. |
| telemetry-topic-policy | sdk/export/topic_redaction.blood:55 | Empty policy lists, nonterminal map keys, oversized field names and excess rule, path or step budgets grant no recording authority. |
| telemetry-topic-fields | sdk/export/topic_redaction.blood:118 | Match decoded keys through nested arrays, including duplicates, preserving the unmarked wire spelling, null branches and the input bytes; whole-value masks dominate descendants. |
| telemetry-topic-maps | sdk/export/topic_redaction.blood:141 | Map keys and values are distinct selections; a value path follows every entry, independently of exact member paths. |
| telemetry-topic-withhold | sdk/export/topic_redaction.blood:181 | Bad JSON, UTF-8, shape or trailing input withhold the entire copy even after the output limit, with no raw or partially parsed fallback. |
| telemetry-topic-limits | sdk/export/topic_redaction.blood:172 | With a policy, cap input at 1 MiB and output at a complete UTF-8 prefix of 64 KiB with a truncation flag; a missing policy precedes either size check. |
| telemetry-topic-gate | sdk/export/topic_recording.blood:11 | Only sampled, active, eligible JSON content gets a payload event; omission, redaction failure, raw or Protobuf wire and exhausted spans leave the parent intact. |
| telemetry-topic-publish | sdk/export/topic_recording.blood:39 | Record a valid attempted publication under its producer before broker outcome; use the original wire bytes, ordering key and metadata with the active trace parent. |
| telemetry-topic-batch | sdk/export/topic_recording.blood:56 | Preflight precedes any batch event; preserve original indices and skip unsent ordered suffixes without losing unrelated attempts. |
| telemetry-topic-budget | sdk/export/topic_recording.blood:14 | Batch capture consumes at most 16 content events and 256 KiB per call before the journal clips details to 1024 bytes; omitted events spend neither budget. |
| telemetry-topic-consumer | sdk/export/topic_recording.blood:65 | Each attempt selects by topic and subscription, joins its original parent with inherited sampling and suppresses arbitrary handler text before success or failure. |
| telemetry-topic-settlement | sdk/export/topic_recording.blood:89 | A traced handler failure requests retry; only a successful acknowledgement records success. Idle or unclaimable work produces no handler trace. |
| telemetry-topic-bridge | sdk/cloud/messages.blood:98 | Traced bridge calls preserve the context envelope and original data on the wire; project only the data under the eligible named topic, never envelope metadata or tokens. |
| telemetry-topic-envelope | sdk/cloud/messages.blood:116 | Accept unwrapped legacy data but require exactly one unambiguous data member in a context envelope and an explicit topic to record delivery. |
| telemetry-topic-sinks | sdk/export/topic_recording.blood:22 | Journal details carry only projected JSON. Structural and OTLP output contain no payload content, and strict redaction clears the details. |
| telemetry-topic-discovery | bin/discover.mjs:19 | Traced single and batch publication require topic publish; traced claim and dispatch require subscription consume, not permission on another resource kind. |
| telemetry-journal-oversize | sdk/trace.blood:170 | An encoded segment over 256 KiB is not retained and cannot evict existing records. |
| telemetry-journal-retention | sdk/trace.blood:171 | Each local journal retains the newest eligible records first, evicting oldest records until both 200 entries and 2 MiB fit. |
| telemetry-journal-totals | sdk/trace.blood:166 | Every completion, including background, unsampled and unretained work, contributes once to count and duration, and only statuses at least 500 increment errors. |
| telemetry-journal-bytes | sdk/trace.blood:202 | Reported trace bytes equal the serialized lengths of retained records only, excluding array delimiters and evictions. |
| telemetry-structural-projection | sdk/export/structural.blood:38 | Structural JSON preserves links, timing and outcomes but only permits validated service and allowlisted method and kind text, never routes, names, details or resources. |
| telemetry-structural-sink | sdk/export/structural.blood:74 | Structural telemetry attempts one stdout line per sampled segment only and exposes neither recent records nor metrics, even on write failure. |
| telemetry-redacted-trace | sdk/export/structural.blood:54 | Redaction strips paths, custom names, resources, details and arbitrary method, kind and span-service text while preserving IDs, links, timing, sampling and outcomes. |
| telemetry-redacted-scope | sdk/export/README.md:52 | Redacted development mode covers both gateway and captured worker telemetry without mutating live data or suppressing wrapped metric reads. |
| telemetry-otlp-delegation | sdk/export/otlp.blood:57 | The OTLP wrapper passes every original segment once to its underlying telemetry and preserves recent and metric reads regardless of export eligibility. |
| telemetry-otlp-eligibility | sdk/export/otlp.blood:14 | Unsampled or invalid trace IDs and invalid span or nonempty parent IDs consume no queue capacity or counters; a bad span does not discard valid siblings. |
| telemetry-otlp-time | sdk/export/otlp.blood:23 | Convert millisecond bases and microsecond offsets and durations to exact nanoseconds, skipping negative bases and unrepresentable timestamps before enqueue. |
| telemetry-otlp-identity | sdk/export/otlp_tests.blood:57 | Exported spans retain trace, span and parent IDs, with remote parent set only for a parented segment root, plus mapped kind and success status. |
| telemetry-otlp-attributes | sdk/export/otlp.blood:25 | Export under the configured resource and senketsu scope with logical service, kind and optional resource; exclude detail and attach HTTP attributes only to a server root. |
| telemetry-otlp-capacity | sdk/export/README.md:39 | A full queue drops and counts new spans without evicting accepted ones. |
| telemetry-otlp-flush | sdk/export/README.md:40 | Only explicit flush sends HTTP, in FIFO batches respecting the batch limit and never exceeding the queued count at flush entry. |
| telemetry-otlp-failure | sdk/export/otlp_tests.blood:112 | A terminal export failure propagates an error, counts and drops only that batch and leaves later batches queued. |
| telemetry-otlp-accounting | sdk/export/otlp_tests.blood:78 | Cumulative stats distinguish enqueued, dropped, rejected and exported spans and export errors; repeated empty flushes cannot recount spans. |
| telemetry-metric-catalog | sdk/metrics/registry.blood:116 | Construction requires a valid catalog and a declared owner for each service-scoped metric. |
| telemetry-metric-names | sdk/metrics/registry.blood:57 | Metric identifiers allow only ASCII letters, digits after the first character and underscores, with no double-underscore prefix and a 96-byte limit. |
| telemetry-metric-labels | sdk/metrics/registry.blood:75 | Declare at most eight distinct legal identifiers of at most 32 bytes as labels, never le. |
| telemetry-metric-units | sdk/metrics/registry.blood:69 | Units contain at most 32 printable non-space ASCII bytes excluding backslash. |
| telemetry-metric-bounds | sdk/metrics/registry.blood:83 | Only histograms take bounds; reject more than 1000, nonfinite or non-increasing values and supply the fifteen standard bounds when omitted. |
| telemetry-metric-namespace | sdk/metrics/registry.blood:99 | Reject duplicate logical names, reserved senketsu_ wire names and normalized collisions including counter base and total and generated histogram names. |
| telemetry-metric-budget | sdk/metrics/registry.blood:143 | Admit at most 256 families with 1–1024 slots each and at most 16384 potential sample lines, charging one series if unlabelled and bounds plus three lines per histogram series. |
| telemetry-metric-scope | sdk/metrics/registry.blood:214 | Bind declared names and kinds only: owner-qualified service metrics require their owner, shared metrics a catalog service, and global metrics a catalog service or empty caller. |
| telemetry-metric-key | sdk/metrics/registry.blood:177 | Bind exactly the declared typed labels once each and canonicalize them in declaration order regardless of input order. |
| telemetry-metric-text | sdk/metrics/registry.blood:165 | Reject label text over 128 UTF-8 bytes or containing ASCII controls other than newline. |
| telemetry-metric-cardinality | sdk/metrics/registry.blood:194 | A distinct key reserves a slot at bind time; capacity rejects new keys without evicting or invalidating previously bound handles. |
| telemetry-metric-disabled | sdk/metrics/metrics_tests.blood:219 | Disabled registries still validate declarations and bindings but allocate no series, ignore writes and emit no snapshots or text. |
| telemetry-metric-isolation | sdk/metrics/metrics_tests.blood:271 | Concurrent shared writers combine like keys without lost updates or leakage between service families, distinct label keys or registries. |
| telemetry-metric-writers | sdk/metrics/instruments.blood:59 | Only successful shared writes add a service to recorded_by, exactly once per service and never for other scopes. |
| telemetry-metric-counter | sdk/metrics/instruments.blood:41 | Counters accumulate unsigned additions monotonically; signed up/down counters apply positive and negative deltas exactly. |
| telemetry-metric-gauge | sdk/metrics/instruments.blood:73 | An enabled gauge stores the latest finite value, including zero and negatives. |
| telemetry-metric-histogram | sdk/metrics/instruments.blood:79 | A finite observation increments count and sum and the first inclusive upper bucket or overflow, with cumulative counts ending at the total. |
| telemetry-metric-write-failure | sdk/metrics/metrics_tests.blood:150 | Nonfinite inputs and integer, histogram count or sum overflow fail atomically without changing readings or publishing an unwritten point. |
| telemetry-metric-snapshot | sdk/metrics/snapshot.blood:35 | Owned per-family snapshots include only successfully written series and sort logical names, typed label tuples and writer names without mutating earlier snapshots. |
| telemetry-metric-prometheus | sdk/metrics/snapshot.blood:90 | Emit only populated families with normalized names, a single counter suffix, up/down as gauge, and complete histogram bucket, sum and count samples. |
| telemetry-metric-escaping | sdk/metrics/snapshot.blood:63 | Prometheus labels escape backslash, quote and newline and preserve typed values without introducing extra samples. |
| telemetry-metric-composition | sdk/metrics/snapshot.blood:142 | WithMetrics appends application samples to wrapped metrics without replacing local counters, intercepting records or changing recent traces. |
| telemetry-checkout-meter | examples/storefront/runtime.blood:14 | The storefront counts successful 201 checkouts only in development and does not change the checkout response on a recording error. |
| telemetry-dashboard-endpoints | sdk/dashboard.blood:60 | Developer trace and metric reads select the configured telemetry layer's JSON history and Prometheus text respectively, without caching or self-recording. |
| telemetry-dashboard-group | dashboard/app/utils/spans.ts:13 | Join only retained segments with identical trace IDs, preserving every span and its parent and leaving the input segments unchanged. |
| telemetry-dashboard-response | dashboard/app/utils/spans.ts:24 | Joined groups retain the first chronological parentless root's response and duration, falling back to the earliest segment, and count other statuses at least 400 separately. |
| telemetry-dashboard-clock | dashboard/app/utils/spans.ts:25 | Joined span offsets are relative to the earliest millisecond start and end-to-end time covers every adjusted span and at least the root duration. |
| telemetry-dashboard-tree | dashboard/app/utils/spans.ts:37 | Traverse rooted spans parent-first and retain disconnected or cyclic spans without visiting the same span twice. |
| telemetry-dashboard-detail | dashboard/app/components/TraceDetail.vue:6 | Detail and copied prompt select only the requested exact trace ID, never another group when the requested one is absent. |
| telemetry-dashboard-filter | dashboard/app/components/TraceHistory.vue:10 | History intersects service, status and text filters using root or span service, root or downstream errors, and searchable summary and span names, not detail. |
| telemetry-dashboard-refresh | dashboard/app/composables/useTask.ts:20 | Cancelled or superseded reads cannot overwrite a newer selection's result, error or pending state. |
| telemetry-dashboard-routes | dashboard/app/utils/catalog.ts:39 | Dashboard request choices and gateway targets derive only from published routes, never private service routes. |
| telemetry-dashboard-request | dashboard/app/components/RequestsView.vue:19 | The developer request tool rejects off-origin or decoded developer paths and disables redirects and caching. |
| telemetry-dashboard-secret | dashboard/app/utils/catalog.ts:30 | Resource detail selection always hides secret detail, including when the catalog supplies text. |
| telemetry-dashboard-columns | dashboard/app/utils/database.ts:19 | Search and CSV export operate only on the visible projection of the current table page; hidden cells cannot affect matches. |
| telemetry-dashboard-csv | dashboard/app/utils/database.ts:30 | CSV quotes fields, doubles embedded quotes and prefixes cells and headings beginning with equals, plus, at, minus, tab or carriage return with an apostrophe. |
