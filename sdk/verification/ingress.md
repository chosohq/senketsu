# Ingress: assumptions, limits and effects

The boundary is Senketsu's HTTP SDK, not the application behind it. Assume a stable validated catalog, a trusted dashboard directory and operator-supplied origins, an unmodified configured runtime, and Blood's HTTP parser, route IDs and header accessors. GET routes implicitly answer HEAD unless explicitly overridden. Explicit paths deliberately publish all methods, not just documented service routes. Applications still authenticate users, authorize operations, select inspector resources and control headers they set themselves.

Finite input classes represent path bytes, templates, methods, headers, policies, callback outcomes, settings and resource limits. The models call both gateway adapters, configure, Probes, ReplayDashboard, Assets.load and Client.call. HTTP dispatch is in memory; deterministic clocks, entropy and recorded transport requests make outcomes inspectable. The two-hook protocol compares its expected transcript with the production hook chain, including failures before and after target execution. A late callback cannot be preempted, and a late response cannot undo completed work.

The filesystem model orders edits around snapshot creation. The count boundary uses distinct virtual filenames backed by one identical file; the byte boundary uses actual buffers. For rewrites a symbolic receive-buffer offset exercises 32-bit extent checks without allocating four GiB; representable targets and missing slots use the real forwarder. The reference inspector's database and SQL permission handoff is modeled, not linked to the example binary. PostgreSQL effects, resource-specific inspector logic and user authorization are outside the proof.

The server model abstracts startup, two connection arrivals, two ticks, either shutdown signal, completion, grace expiry and failures. It checks ownership, release ordering and work accounting, not timely shutdown or OS-level close success. The server's connection limits and mode flags are checked as configuration; timeout settings are replayed against Blood HTTP connection phases. Runtime composition, the listener options handoff, OS signal delivery and socket scheduling remain modeled, not verified against a live listener. No graph proves behavior for arbitrary bytes, arbitrary-length hook chains or an actual browser or deployment.

This inventory covers the implemented subset in docs/release.md and docs/runtime.md, including sdk/routing/README.md, sdk/gateway_tests.blood, sdk/routing/*_tests.blood and tests/e2e.sh. Catalog and security-profile validation, authenticated peer listeners, field codecs, trace retention, SQL execution and job deduplication have separate contracts. The SQL opt-in here is the development handler's handoff to the explorer, not an automatic restriction on arbitrary Inspector implementations.

| Rule | Source | Safety contract |
| --- | --- | --- |
| ingress-public-mount | sdk/catalog.blood:185 | The default gateway mounts only public routes and dispatches a match to its declaring service, including when another service has private routes. |
| ingress-method-match | sdk/gateway.blood:15 | A default gateway miss returns 404 and a method mismatch returns 405 with the allowed methods, without invoking the application. |
| ingress-reserved-paths | sdk/routing/paths.blood:50 | Neither public gateway forwards /healthz, /readyz, /dev or its descendants to application code, even through a wildcard. |
| ingress-path-form | sdk/routing/paths.blood:46 | Both gateways reject non-origin-form, non-ASCII, control, space, backslash, fragment, duplicate-separator or dot-segment paths before hooks and handlers. |
| ingress-path-escapes | sdk/routing/paths.blood:22 | Both gateways reject malformed escapes, encoded separators, backslashes, unreserved bytes, invalid UTF-8 and encoded C0, DEL or C1 controls before hooks and handlers. |
| ingress-rule-target | sdk/routing/rules.blood:107 | An explicit table cannot compile against an invalid catalog, an unknown service or a reserved public path. |
| ingress-rule-template | sdk/routing/rules.blood:50 | Source and rewrite templates require valid paths of at most 8192 bytes, with at most 16 distinct whole-segment ASCII identifier captures and a catch-all only in final position. |
| ingress-rule-conflict | sdk/routing/rules.blood:123 | Duplicate identical rules collapse while distinct rules with indistinguishable normalized patterns fail compilation regardless of insertion order. |
| ingress-rewrite-bindings | sdk/routing/rules.blood:80 | Rewrites cannot repeat the source template, refer to unbound names or narrow a catch-all to one segment. |
| ingress-explicit-exposure | sdk/routing/README.md:21 | Only paths in the separate explicit table are exposed, independent of catalog visibility and method, with an empty table returning 404. |
| ingress-route-priority | sdk/routing/README.md:22 | Explicit matching is case-sensitive and prefers a complete literal over a parameter over a catch-all, including fallback and a slash-delimited empty tail. |
| ingress-literal-decoding | sdk/routing/rules.blood:158 | Explicit matching compares decoded literals once without promoting escaped syntax to a capture or decoding forwarded path bytes. |
| ingress-rewrite-parameters | sdk/routing/rules.blood:189 | Only the selected service receives the rewritten path, pattern and raw capture values in destination order, including empty and multi-segment tails. |
| ingress-rewrite-envelope | sdk/routing/README.md:23 | Rewriting preserves the method, original query including an empty delimiter, headers and body. |
| ingress-rewrite-extent | sdk/routing/rules.blood:195 | Missing capture data or an unrepresentable 32-bit request span stops rewriting without a target call. |
| ingress-rewrite-restore | sdk/routing/rules.blood:209 | After forwarding, response hooks and the caller see the original public request rather than the temporary destination view. |
| ingress-private-context | sdk/routing/edge.blood:44 | A public request bearing any case variant of the internal context header prefix is forbidden before hooks, trace creation or service dispatch. |
| ingress-browser-ambiguity | sdk/routing/edge.blood:47 | Repeated Origin or Sec-Fetch-Site headers are rejected before dispatch even on safe methods. |
| ingress-origin-form | sdk/routing/edge.blood:62 | A supplied Origin must be a parseable HTTP or HTTPS origin without path, query, fragment or wildcard, even if trusted by policy. |
| ingress-write-metadata | sdk/routing/edge.blood:73 | GET, HEAD and OPTIONS bypass the write gate; other methods with fetch metadata require same-origin, none or an allowed same-site or cross-site origin, never an unknown site value. |
| ingress-write-fallback | sdk/routing/edge.blood:79 | Without fetch metadata a write needs absent Origin, an exact HTTP or HTTPS Host match or permission for that origin. |
| ingress-write-trust | sdk/routing/edge.blood:83 | Cross-origin writes require exact trusted origin or enabled CORS, with the CORS path requiring exact credential trust for Cookie or Authorization and never wildcard credential trust. |
| ingress-cors-grant | sdk/routing/edge.blood:145 | Gateway CORS grants credentials only to an exact configured origin and adds a wildcard only for otherwise uncredentialed requests, never when CORS is disabled. |
| ingress-preflight | sdk/routing/edge.blood:154 | With CORS enabled, matched OPTIONS with valid Origin returns a gateway preflight without starting a trace or invoking hooks or service; disabled CORS delegates it. |
| ingress-fresh-context | docs/runtime.md:23 | Public calls start a new root with no caller-supplied trace parent, identity or inherited request-local fields. |
| ingress-context-failure | sdk/routing/edge.blood:158 | Failure to establish the root trace returns 503 without running hooks or service code. |
| ingress-trace-attribution | sdk/routing/edge.blood:163 | Each started request records one completion with selected service, method, public template rather than raw input, final status and the same ID returned in X-Trace-Id. |
| ingress-hook-order | sdk/routing/edge.blood:103 | Request hooks share request-local state in registration order and only unanimous Proceed invokes the target once. |
| ingress-hook-unwind | sdk/routing/edge.blood:121 | Normal replies and Respond short-circuits unwind only the proceeded prefix in reverse, exposing earlier response edits to the next callback. |
| ingress-hook-failure | sdk/routing/edge.blood:116 | Failed and Unavailable terminate the hook chain with 500 and 503 respectively without a target invocation. |
| ingress-hook-deadline | sdk/routing/README.md:30 | Each callback gets a fresh monotonic budget, default 5000 ms; zero, regression or expiry at the boundary returns 503 and a late request hook cannot reach the target. |
| ingress-hook-annotation | sdk/routing/edge.blood:92 | Response hooks may set only a valid X- annotation outside the case-insensitive trace, Senketsu and Encore prefixes; invalid edits stop with 500. |
| ingress-client-edge | sdk/gateway.blood:49 | Neither explicit nor discovered service clients can be constructed for an undeclared caller-to-target edge. |
| ingress-client-discovery | sdk/gateway.blood:38 | Discovery requires valid security settings and the target's environment binding, restricted under external security to an exact loopback provider origin. |
| ingress-client-base | sdk/gateway.blood:51 | Service bases require an HTTP or HTTPS origin with a valid host and optional valid prefix, excluding userinfo, query, fragment and trailing slash. |
| ingress-client-target | sdk/gateway.blood:65 | Unsupported verbs and invalid relative targets fail before transport, and either leading-slash form preserves the configured authority and prefix. |
| ingress-client-context | sdk/gateway.blood:84 | Outgoing calls propagate the active trace parent, but only discovered clients send request-local field headers. |
| ingress-client-request | sdk/gateway.blood:90 | GET and HEAD send no body and other supported verbs send the JSON input with the selected method. |
| ingress-client-limits | sdk/gateway.blood:82 | Outgoing service calls use a five-second total timeout and a one-MiB response limit. |
| ingress-client-result | sdk/gateway.blood:91 | A call succeeds only on decodable typed 2xx output, terminates on transport errors or redirects and closes its client span with the result. |
| ingress-plan-only | sdk/server.blood:32 | Configuration validates catalog and security before emitting a plan or returning a runtime; plan emits only the catalog without serving and other commands fail. |
| ingress-runtime-endpoint | sdk/server.blood:39 | Serving requires a port from 1 through 65535, default 9400, and forbids a development runtime binding all interfaces. |
| ingress-dev-visibility | sdk/server.blood:71 | The configured runtime loads and mounts the dashboard and developer endpoints only in development and fails startup on a bad dashboard snapshot. |
| ingress-redaction-selection | sdk/server.blood:59 | Only development plus explicit redaction selects the configured redacted gateway telemetry layer. |
| ingress-probes | sdk/server.blood:93 | Liveness succeeds independently of readiness and readiness returns 503 exactly when Lifecycle.ready fails, without dispatching either probe to application code. |
| ingress-server-limits | sdk/server.blood:110 | The listener defaults to loopback, 65536 body bytes and 512 connections and supplies the configured limits with 15-second idle, 5-second read-progress and 10-second write budgets. |
| ingress-server-drain | sdk/server.blood:115 | Interrupt or termination starts drain, stopping new accepts and periodic ticks while active connections may finish within the configured grace interval, default five seconds. |
| ingress-server-release | sdk/server.blood:107 | The server relinquishes each acquired signal watcher and listener on both normal shutdown and startup or service failure. |
| ingress-dashboard-host | sdk/dashboard.blood:75 | Dashboard-wrapped requests require an exact localhost or IPv4 loopback Host with configured port, or an exact configured preview host. |
| ingress-dashboard-origin | sdk/dashboard.blood:76 | Except for preview-enabled HTML and assets, the dashboard requires absent, same-origin or none fetch metadata and any Origin must match local HTTP or configured preview HTTPS. |
| ingress-dashboard-dispatch | sdk/dashboard.blood:30 | Only registered method and path pairs reach their designated developer operations, with matched application routes delegated and no dashboard catch-all. |
| ingress-dashboard-intent | sdk/dashboard.blood:44 | Developer POSTs require the exact dashboard intent header before any inspector or replay operation. |
| ingress-inspector-absent | sdk/dashboard.blood:9 | Disabled inspectors and unsupported replay return 404 rather than performing a management operation or falling back to a trigger. |
| ingress-database-body | sdk/dashboard.blood:53 | Database inspection rejects bodies over 65536 bytes or invalid UTF-8 before invoking the inspector. |
| ingress-sql-permission | examples/storefront/runtime.blood:35 | The reference inspector selects only the configured database and permits custom SQL or inserts only with explicit SENKETSU_SQL=1. |
| ingress-cron-replay | sdk/dashboard.blood:59 | An execution header selects replay, never a fresh trigger, and requires an empty body and 1 to 128 printable non-space ASCII bytes. |
| ingress-asset-admission | sdk/dashboard_assets.blood:47 | Dashboard snapshots exclude hidden or unsafe names, the top-level dev tree, non-regular entries and media outside the static allowlist, including arbitrary JSON. |
| ingress-asset-budget | sdk/dashboard_assets.blood:39 | Loading requires a readable regular UTF-8 index and fails on more than 4096 additional assets or more than 32 MiB total including the index. |
| ingress-asset-snapshot | sdk/dashboard_assets.blood:68 | Exact static routes serve the startup snapshot's bytes and media type, not later file contents or an HTML fallback. |
| ingress-cache-policy | sdk/dashboard_assets.blood:70 | Only non-JSON Nuxt assets matching the fingerprint convention receive private immutable caching; other files, HTML and developer responses use no-store. |
| ingress-dashboard-headers | sdk/dashboard.blood:118 | Served dashboard and developer replies enforce nosniff, no-referrer and a self-only default CSP blocking frames, objects, form actions and base URLs. |
