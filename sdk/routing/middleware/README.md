# Hosted gateway middleware

Use `senketsu.gateway.Middleware` on a `GatewayPlan` from `Catalog.gateway`
or `Catalog.select_gateway`. `GatewayChain.serve_on` owns the completion
worker, not the listener: close your listener and release the chain after the
call returns. Provide `std.sys.Host`, `std.tasks.PoolTasks`, `Application`,
`Telemetry` and your middleware layer. See the [independent hello
consumer](../../../examples/hello/gateway_middleware_tests.blood) for a
two-listener example.

```blood
let plan = catalog.select_gateway("api")?
let chain = plan.middleware([
    senketsu.gateway.Registration {
        name: "auth",
        hooks: senketsu.gateway.Hooks { request: true, response: true, complete: true },
        matching: .All([.Service(["orders"]), .PathPrefix("/api")]),
    },
])?
defer chain.release()
let drained = chain.serve_on(listener, stop)?
```

Each registered name selects the corresponding callbacks on the provided
shareable layer. Names must be unique, lowercase, hyphen-separated and at
most 63 bytes. Omitted callback implementations are no-ops. A registration
needs at least one enabled hook. Set `stop` to end intake and drain. A
second `serve_on` on the same chain is refused. To supply a different
`http.App` host, provide `Gateway.Hosted(chain)` with a borrowed chain and
run `chain.run_completions()` once on a pool worker. `shutdown(duration)`
closes intake and reports whether the worker finished by the deadline;
join it before releasing. The default queue takes 4,096 requests. Callbacks
must not block: a drain budget is not permission to detach a live callback.

## Selection and views

The [matcher contract](https://encore.dev/docs/rs/runtime/gateway-match)
applies to the original public request, after path and browser checks,
before rewrites or any header edits. Service and route predicates are
specialized at registration. Unknown routes or services and unreachable
registrations produce `chain.warnings()`, not wider matching. `GET` also
guards `HEAD`, with `HEAD` retained in the view. Paths are decoded once
and ignore one trailing slash for matching; path parameters stay raw.
`*` matches one whole segment; `**` matches zero or more. Query pairs
use form decoding, cookies use the current Cookie headers, and header
names are case-insensitive. All duplicate values participate in matching.
Regexes are compiled at registration using Blood's nonbacktracking matcher
in whole-input mode, rejecting lookaround. Registration rejects invalid
selectors even in branches a request will never visit.

Native registrations read all non-private headers, query pairs and cookies
by default. Narrow them with `Reads`. An empty list reads nothing. For the
gateway core's wire format, `Registration.parse` accepts an exact spec
(`name`, `interest`, optional `timeoutMs`, `maxConcurrency`, `onError`):
omitted **wire** reads mean no reads. Match trees and hook sets support
`std.json.encode` / `std.json.decode`. Register authentication on the
protected route itself, not on the presence of an optional credential.

## Decisions and lifecycle

* `on_request` runs in order. Return `.Ok(senketsu.gateway.proceed())`,
  `.Ok(.Continue(...))`, `.Ok(senketsu.gateway.reject(code, message))` or
  `.Ok(.Respond(...))`. `Respond` stops even a fail-open chain. Error
  codes render as JSON with `code`, `message` and null `details`; custom
  replies accept binary bodies. Request failures default to 500, or 503
  on overload or timeout. Use `.FailOpen` only for optional work.
* Return ordered `Set`, `Add`, `Remove` edits, typed `RequestField.assign`
  or `unset` changes, attributes and a hook skip set in `Continue`.
  A failed decision commits none of them. Never put secrets in attributes.
  Only forwarded, unprotected server roots accept them: 32 keys, 128-byte printable
  names, 1,024-byte texts, finite floats, integers and booleans, no
  framework namespaces. `Telemetry.Redacted` also strips these attributes
  when installed closest to the handler. Trace, routing, framing, browser policy and private
  metadata headers cannot be edited. The legacy strict adapter is separate.
* Each request or response hook has a fresh five-second budget by default.
  `with_timeout` cancels cooperative waits and a monotonic check discards
  late returns. An admission limit applies to requests only. Blood process
  traps and blocking foreign code cannot be recovered by a task deadline:
  use typed `HookError` results and cancellation-aware operations.
* Body callbacks receive at most 16 KiB at a time from Blood's buffered
  `http.App` request and response, with `end` on the last chunk. This does
  not expose TCP frame boundaries. The service sees the committed headers,
  original query and body, and rewritten path. Middleware that passed its
  request step or has no request hook sees the body and response. A response-only
  observer after a refusal still sees that refusal. `on_response` runs in
  reverse before final CORS and trace headers. Failed or late edit batches
  are dropped and logged, never retried and never substituted for a write.
* After the gateway finalizes the reply, one worker calls every matched,
  unskipped `on_complete`, including on early responses and even for
  registrations not reached on request. Completion measures the buffered
  application result; `http.App` exposes neither peer IP nor a socket
  delivery acknowledgement. On close/full queue, count dropped events
  (`dropped_completions`) and immediately finish previously called entries.
  Cancellation before forwarding finishes called entries without queuing
  a successful completion. Use `on_finish` for last-use removal from
  `gateway.State<T>`, keyed by process-unique request ID.

These are application-side middleware semantics, not a deployment or a
daemon-hosted gateway declaration. [Proof domains](../../verification/middleware.md)
describe the checked boundaries.
