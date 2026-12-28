# Explicit HTTP gateways

Without `Catalog.gateways`, `Runtime.run()` and `Gateway(move catalog)` retain the original method-specific `Route.public` behavior. To publish a standalone table from code, compile it once with `Catalog.gateway` and supply `Gateway.Explicit` as the `http.App` for `Server.listen`. To use the same declarations for runtime, route inspection and generated clients, use [named gateways](#named-gateways) instead.

```blood
let edge = catalog.gateway([
    senketsu.GatewayRule { service: "catalog", path: "/books" },
    senketsu.GatewayRule { service: "catalog", path: "/books/{*tail}" },
    senketsu.GatewayRule { service: "catalog", path: "/v2/{id}", rewrite: "/books/{id}" },
])?
edge.policy.credentialed_origins = ["https://shop.example"]
provide { senketsu.Gateway.Explicit(move edge) } {
    server.listen()?
}
```

Supply `Application`, `Telemetry`, `Lifecycle` and the server's host services as usual. The layer resolves its compiled table in `handle`, not in an outer method router. Don't put a wrapper that rejects unmatched methods or paths (such as the development dashboard) in front of it.

## Routing

- An empty table returns 404. A rule can publish an undocumented path and **every method** on it; the target service must still enforce its own method and authorization rules. `/{*tail}` also publishes future handlers. Probes and `/dev` are reserved.
- The native Blood trie matches case-sensitively: literal, then `{id}`, then final `{*tail}`. `/books/{*tail}` includes `/books/`, not `/books`. Rules are limited to 8 KiB and 16 distinct ASCII identifier captures. Identical rules collapse. Unknown services, indistinguishable rules, malformed templates, unbound rewrite parameters, catch-alls narrowed to one segment and identical rewrites fail with `InvalidPlan`.
- The service gets the destination `req.pattern`, positional `req.param()` values in destination order, the rewritten `req.path()` and the original query, headers and body. The trace and hooks use the **public** template. Use the request accessors, not the connection buffer as a serialized outbound request.
- Both gateways reject invalid paths before running application code: non-origin-form targets, duplicate separators, dot segments, controls, backslashes, malformed escapes, invalid UTF-8, encoded slash and encoded unreserved bytes. Use ASCII templates and percent-encoded UTF-8. Explicit matching compares decoded literals; forwarding keeps original escapes in captures and passthrough paths. Don't decode twice. The native router also excludes dynamic segments ending in a dot or space. There is no permissive slash normalization mode.

## Named gateways

Declare `gateways` on the Blood catalog. Each `GatewaySpec` has a standalone name and optional `expose` rules naming the service. `Service.expose` can contribute `Expose` rules naming the gateway instead. Both use the SDK's `path` (public source) and optional `rewrite` (service destination), equivalent to `path` or `src`/`dst` in the [Rust APIs guide](https://encore.dev/docs/rs/primitives/apis#exposure-and-gateways). This is a native catalog, not an Encore manifest importer.

```blood
let plan = senketsu.Catalog {
    app: "library",
    services: [senketsu.Service {
        name: "catalog",
        routes: [
            senketsu.Route { method: "GET", path: "/books/{id}" },
            senketsu.Route { method: "POST", path: "/index" },
        ],
        expose: [senketsu.Expose { gateway: "api", path: "/v2/{id}", rewrite: "/books/{id}" }],
    }],
    gateways: .Some([
        senketsu.GatewaySpec { name: "api" },
        senketsu.GatewaySpec { name: "closed" },
    ]),
}
```

Pass that catalog to `configure` as usual. Set `SENKETSU_GATEWAY_NAME=api` on the listener. `GET /v2/7` goes to `catalog` at `/books/7`; `/books/7` itself and `/index` return 404. `closed` publishes nothing. With one gateway, omit the name to use it. Zero declared gateways (`.Some([])`), an unknown name or multiple gateways without a selection fail startup and public generation. No selection falls back to legacy routes. For custom hooks use `plan.select_gateway("api")?` and `Gateway.Explicit`; the legacy `mount`, `Gateway` and standalone `gateway(rules)` adapters refuse declared tables.

- A declaration publishes **every verb** at the selected path, even verbs not in `Service.routes`. `Route.public` only selects legacy method routes; it is not a deny list on a named gateway. A catch-all can expose undocumented and future handlers. Keep private actions on nonoverlapping destinations and authorize in the service. Admin policy registration refuses any public destination covering the action. A workload must host the selected gateway **and all its targets**; missing placements fail closed, never fall through to a wider rule.
- The named table and service route templates use the explicit grammar above. All tables validate before selection. [Path conflicts](https://encore.dev/docs/errors/ENC0029) ignore service methods. Senketsu folds exact duplicates only: renamed but indistinguishable declarations also fail for the same service. `GatewaySpec` is not a hosted gateway, origin selector or gRPC manifest.
- `plan.gateway_surface("api")?` reports each service method and original template with its complete public template when available. The [gateway client](../../codegen/README.md) and development catalog use that projection. Rewrites preserve query bytes and capture order at the destination. Traces and hooks use the matched public rule, which can spell captures differently or be broader than an individual operation's URL. In development `/`, assets, `/dev` and probes remain reserved for the runtime. Use the plain listener to serve an API at `/`.

See the [pinned v2.0.6 resolution](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/queries.rs#L1228-L1275), [exposure tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/tests/expose.rs#L629-L733) and [rewrite forwarding](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_gateway/src/lib.rs#L1697-L1724). Run `bash tests/gateways.sh` for loopback coverage, including both selection modes, bad declarations, omitted methods, denial and recovery.

## Hooks and write protection

Append `GatewayHook { on_request, on_response }` to `edge.hooks` before providing the layer. Both functions are synchronous, noncapturing Blood functions without host effects. Request callbacks take `(service: str, req: http.Request, mut ctx: Context)` and return `HookAction`: `.Proceed`, `.Respond(http.Response)`, `.Unavailable` (503), or `.Failed` (500). Use `RequestField.set` for request-local state. Hooks cannot edit the incoming headers.

Response callbacks take the same three arguments and a borrowed `http.Response`. They run in reverse for hooks that proceeded, including before a later `.Respond`. Return `.None` to observe or `.Some(HookHeader { name, value })` to set one validated `X-` annotation. Trace, Senketsu and Encore prefixes are reserved. For recoverable failures use `GatewayHook.fallible(authorize, annotate)` with an `annotate` callback returning `Result<Option<HookHeader>, ResponseHookError>`. Its `try_response` callback runs **instead of** `on_response`, never as a retry.

Each callback gets a fresh monotonic `timeout_ms` budget (default 5,000). Choose the **response** policy on the explicit gateway before providing the layer:

- `.Strict` (default) stops the unwind and replaces the reply with 500 on an invalid edit or `.Err(.Failed)`, or 503 on a late callback, `.Err(.TimedOut)` or `.Err(.Unavailable)`. The target may already have committed. Do not blindly retry a write.
- Set `edge.policy.response_hooks = .DropFailedEdits` for [Encore.rs response handling](https://encore.dev/docs/rs/runtime/gateway#middlewareon_response). A failure discards just that callback's proposed edit, logs a fixed diagnostic in the bounded request trace and continues in reverse. Earlier hooks see the retained edits. A committed 201 stays a 201; a rejection stays a rejection. This also blocks `X-Encore_` aliases of reserved headers. Trace and CORS headers are still applied by the gateway last.

The [v2.0.6 chain](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_gateway/src/middleware/chain.rs#L864-L904) drops failed edits even when request failures are closed. Neither policy permits requests through on error: `.Failed`, `.Unavailable` and late request hooks return immediately without invoking the target or response hooks. Unlike [Encore's hosted gateway](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_gateway/src/middleware/hosted.rs#L95-L112), only an explicit `.Respond` unwinds prior hooks on a request short-circuit. **No preemption or rollback:** a blocking callback can stall the reactor, Blood traps are fatal, and discarded edits do not reverse changes to `ctx` or completed work. There are no multi-header edit batches, asynchronous completion, streaming body or fail-open request hooks.

Both public gateways reject client-provided `x-senketsu-meta-ctx-*` fields and ambiguous browser security headers. GET, HEAD and OPTIONS pass the write check. Unsafe requests use Fetch Metadata or, when absent, the absence of Origin or an exact host match. Otherwise a browser needs an allowed Origin. Uncredentialed CORS permits public origins by default; Cookie or Authorization requires an exact `credentialed_origins` match. Wildcards confer no credential trust. `policy.cors = false` delegates CORS and preflights, **not CSRF**. `trusted_origins` permits exact cross-origin writes independently of CORS. No WebSocket policy, implicit frontend trust or generated header allowlists are provided. Validate Host at ingress and authenticate users in the application.

## Service clients

Local discovery and explicit clients accept HTTP(S) bases with a path prefix and no trailing slash. With `http://internal:8000/catalog`, `items` and `/items` both call `/catalog/items`. Absolute URL overrides, traversal, userinfo and fragments in the initial path are rejected. `Catalog.resolve` requires a declared edge. A manually supplied base never opts in to request-field propagation. The external security profile's discovered loopback providers and [verified mTLS peers](../peers/README.md) stay single-hop.

Use a single-hop `http.Client`: [Senketsu's OpenSSL profile](#production-https-and-wss) for direct production HTTPS, or `http.ClientFetch` / `http.Client.Reactor` for development or a trusted local cleartext hop. **Do not stack a redirect or retry layer underneath a service client.** By default a redirect is terminal. Opt in at client construction, not from inbound request data:

```blood
let catalog = plan.resolve("reports", "catalog")?.with_redirects()?
let count = catalog.call<str, u64>(mut ctx, "GET", "/count", "")?
let request = http.ClientRequest.put("items").with_bytes_body([0, 1, 255])
    .with_timeout(http.ClientTimeout { total_ms: 800 })
let response = catalog.send(mut ctx, move request)?
```

`call` decodes a successful JSON response or reports `CallError` (including `.Status(code)` on terminal redirects). `send` takes a Blood request with a **relative** URL and returns the final `http.ClientResponse`, including status, method, URL, headers and bytes. Both apply a maximum five-second total timeout and 1 MiB response budget per hop. `send` can lower these bounds. A transport failure is not a reason to retry.

- As in [Encore.rs](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/src/clients.rs#L413-L496), follow at most ten redirects (eleven requests). A 301/302 rewrites POST only; 303 rewrites any method except GET and HEAD. A rewrite sends GET without a body or its representation headers. Otherwise 301/302/303 keep the method and body, as do 307/308. Other responses are terminal.
- Resolve `Location` against the **current URL**, not the configured base. A relative sibling, query replacement, root-relative path, scheme-relative URL or absolute URL can be followed; fragments are not sent. Stop at a missing, empty, duplicate, invalid or unsafe destination, a downgrade, a prefix escape or the hop limit. A redirect cannot expand the configured prefix.
- `with_redirects(["https://files.example/inbox"])` additionally allows that external origin under `/inbox`. This explicitly authorizes delivery of replayable payloads there, **including writes**. Never include a destination that must not receive the body. Only negotiation and representation headers survive a change of origin, not credentials, custom headers, W3C trace headers or request fields. Coming back to the service restores the active service context, not stripped credentials. This is stricter than Encore's origin-only check and its retention of the baseline `traceparent`.
- Blood uses the explicit `Context` passed at send time. A sampled raw request to a discovered service uses one child across service hops unless the request already supplies a `traceparent`. Raw requests must leave Host, connection and framing headers to the transport. Never assume tracing authenticates the caller.

### Production HTTPS and WSS

For direct HTTPS origins, select the **OpenSSL 3** profile at the application root. This is a transport selection, **not** a new `SENKETSU_SECURITY_PROFILE` value. The `external` profile still requires discovered calls through its exact loopback providers; do not replace its authenticated sidecars with this layer. The production client refuses HTTP and WS, even with a local cleartext opt-in. Do not wrap it in a redirect or retry layer.

```blood
provide { std.sys.Host, std.tasks.PoolTasks, http.DnsLookup, senketsu.OpenSslClient } {
    let trust = senketsu.ClientTrust.from_env()?
    let resolver = senketsu.ClientResolver.new()
    defer resolver.release()
    scope {
        let worker = fork { resolver.serve() }
        defer worker.join_ok()
        defer resolver.close()
        provide { senketsu.ProductionTls(trust, resolver), senketsu.Https } {
            let catalog = plan.resolve("reports", "catalog")?
            let count = catalog.call<str, u64>(mut ctx, "GET", "/count", "")?
        }
    }
}
```

- Wire once around the service lifetime, not once per request. `OpenSslClient` grants the separate client FFI service, **not** the existing digest-only `OpenSsl`. The direct `senketsu` dependency requires `allow_ffi: true`; provide the native binding and `ProductionTls` in `main` or a test. `ProductionTls` supplies `senketsu.ClientStreams`; `Https` supplies the standard single-hop `http.Client` for `call`, `send`, OpenAPI and HTTP GraphQL. No additional FFI grant is needed by a generated client. TCP and readiness polling remain Blood effects; OpenSSL handles TLS through memory BIOs.
- `ClientTrust.system()` requires `std.sys.TlsRoots` and reads Linux system PEM roots. `from_env()` additionally requires `Env` and `Fs`: if set, `SSL_CERT_FILE` **replaces** the store. `ClientTrust.pem(move bytes)` accepts a supplied PEM bundle. Empty, unreadable, unparseable or oversized (over 16 MiB) stores fail configuration; there is no fallback to other roots or a different TLS transport. Recreate the scope to rotate trust. Native OS DER/distrust stores are not converted. Private addresses are denied unless the operator explicitly sets `trust.allow_private_ips = true`; WSS also requires the call's own opt-in.
- The original DNS name selects SNI and DNS SAN verification, or an IP literal requires its IP SAN (no SNI). The existing TLS 1.3 floor remains. ALPN offers HTTP/1.1, not HTTP/2. The lower transport never follows redirects. A failed or stale connection is not retried, even for GET.
- `Https` shares up to 16 idle HTTP/1.1 connections for 15 seconds within this trust scope, keyed by origin. It buffers replies up to the lower of the requested limit and 1 MiB, with at most 256 outstanding response handles. Batches run in order under Blood's aggregate limit. Use the normal `http.Client` body-close protocol. Only complete persistent responses without surplus data can return a socket. WebSockets and one-shot uploads use dedicated connections.
- `ClientResolver.serve` workers use the provided `http.HostLookup`; IP literals require no DNS. Run additional workers as needed. Each name lookup waits only within its connection deadline; a full 64-entry queue fails closed. A stalled synchronous resolver can still occupy a worker until the host call returns, including during shutdown. Stop admission, close the resolver, join workers, then release the queue. The resolver does not grant DNS or filesystem access itself.

### One-shot uploads

Blood 0.0.25's `http.ClientBody` has only buffered variants. In production use `send_stream_tls` with `ClientStreams` and `std.sys.Clock` for real chunked HTTP/1.1 uploads. Both the initial write and any permitted bodyless redirect use the selected OpenSSL transport, not application HTTP middleware. The producer returns `.Ok(.Some(bytes))`, `.Ok(.None)` at EOF, or `.Err(.Transport)` on failure. It must cooperate with deadlines.

```blood
let chunks = [std.bytes.of_str("one"), std.bytes.of_str("two")]
let i: u64 = 0
let response = catalog.send_stream_tls(mut ctx, http.ClientRequest.post("import")) { =>
    if i == chunks.len() { .Ok(.None) } else {
        i += 1
        .Ok(.Some(chunks[i - 1].clone()))
    }
}?
```

Supply an empty request body and no `Expect`. If following would require resending this upload, the original redirect response is returned. A rewrite that discards the upload can proceed without invoking the producer again.

**Development compatibility only:** `send_stream(mut ctx, request, policy) { ... }` keeps the earlier initial `http.Socket` path under `http.HostLookup`, `std.sys.Net`, `Poll`, `Clock`, `Random` and `TlsRoots`. Its `http.ClientFetchConfig` denies HTTP and private destinations by default. Bodyless follow-ups use the application's `http.Client`. Providing `Https` alone does **not** upgrade this older initial write. [Blood TLS is not for production](../../docs/blood.md); use `send_stream_tls` instead.

### Propagation without following

`senketsu.Propagate(client, state)` is a native `http.Client` layer. Pass a borrowed `std.sync.Mutex<senketsu.Context>` parameter as `state`; the owner can recover the context with `into_inner()` after the scope. The layer handles individual requests and batches, replacing stale field headers only from a resolved client whose explicit destination and prefix match. Missing or other origins get no injected trace or fields. It passes through the actual response or transport error and **never follows**. As with [PropagateLayer](https://encore.dev/docs/rs/runtime/clients#propagatelayer), custom redirect handling must wrap this layer, not sit beneath it. The outer caller owns destination and credential policy; use the service APIs above for Senketsu's scoped policy.

Run `BLOOD_NO_VERDICT_CACHE=1 blood --frozen test sdk/routing sdk/gateway_tests.blood sdk/fields_tests.blood sdk/profile_tests.blood --engine native` after `bin/senketsu setup` with Blood 0.0.25 on PATH. These tests include two ephemeral loopback listeners, in-process dispatch, controlled clocks and a recording client stub. The commit test also needs `SENKETSU_DB_SDK_TEST` pointing to a disposable PostgreSQL database; `bin/senketsu test` supplies one and checks the write from a separate connection. No cloud account is required.
