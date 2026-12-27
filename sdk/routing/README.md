# Explicit HTTP gateways

`Gateway(move catalog)` and `Runtime.run()` still use `Route.public` and dispatch by HTTP method. To publish by path instead, compile an independent table with `Catalog.gateway` and supply `Gateway.Explicit` as the `http.App` for `Server.listen`. Compile once, before accepting traffic. This does not change any service's routes, internal calls or default gateway. The table is an explicit SDK value, not a manifest discovered by the CLI.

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

## Hooks and write protection

Append `GatewayHook { on_request, on_response }` to `edge.hooks` before providing the layer. Both functions are synchronous, noncapturing Blood functions without host effects. Request callbacks take `(service: str, req: http.Request, mut ctx: Context)` and return `HookAction`: `.Proceed`, `.Respond(http.Response)`, `.Unavailable` (503), or `.Failed` (500). Use `RequestField.set` for request-local state. Hooks cannot edit the incoming headers.

Response callbacks take the same three arguments and a borrowed `http.Response`, returning `Option<HookHeader>`. They run in reverse for hooks that proceeded, including before a later short-circuit. A callback can observe the answer or set one validated `X-` annotation, excluding trace and internal prefixes. Invalid edits fail closed. Each callback has a fresh monotonic `timeout_ms` budget (default 5,000). A late return yields 503; a late request hook never reaches the target. **This is not preemption:** a blocking or nonterminating callback can stall the reactor, and timing out during response handling cannot roll back completed work. There are no asynchronous completion, streaming body, or fail-open hooks.

Both public gateways reject client-provided `x-senketsu-meta-ctx-*` fields and ambiguous browser security headers. GET, HEAD and OPTIONS pass the write check. Unsafe requests use Fetch Metadata or, when absent, the absence of Origin or an exact host match. Otherwise a browser needs an allowed Origin. Uncredentialed CORS permits public origins by default; Cookie or Authorization requires an exact `credentialed_origins` match. Wildcards confer no credential trust. `policy.cors = false` delegates CORS and preflights, **not CSRF**. `trusted_origins` permits exact cross-origin writes independently of CORS. No WebSocket policy, implicit frontend trust or generated header allowlists are provided. Validate Host at ingress and authenticate users in the application.

## Service clients

Local discovery and explicit clients accept HTTP(S) bases with a path prefix and no trailing slash. With `http://internal:8000/catalog`, `items` and `/items` both call `/catalog/items`. Absolute URL overrides, traversal, userinfo, fragments and redirects are not supported. `Catalog.resolve` still requires a declared edge; the external profile still accepts only the exact loopback provider origin, **without** a path. A manually supplied base never opts in to request-field propagation. For verified mTLS and an explicit peer prefix, see [private calls](../peers/README.md).

Run `BLOOD_NO_VERDICT_CACHE=1 blood --frozen test sdk/routing sdk/gateway_tests.blood sdk/fields_tests.blood sdk/profile_tests.blood --engine native` after `bin/senketsu setup` with Blood 0.0.25 on PATH. These tests use Blood's in-process HTTP dispatcher and wire testkit, controlled clocks and a recording client stub; no external network or cloud account is required.
