# Gateway middleware

These rules cover `Gateway.Hosted` and `GatewayChain` on compiled explicit and
named routes. The [ingress](ingress.md) rules continue to cover the original
strict and drop-failed-edit hook policies, public path checks, rewrites,
browser guards and fresh request roots.

The decision models use the native compiler, validators, views and transitions.
The execution matrix runs the actual chain on a routed POST for each of eight
inner request outcomes, two policies, four response outcomes, open or closed
queue, and with or without a later response-only observer. It checks calls,
status, edits, forwarded attributes, bytes, completion and cleanup
independently. The drain graph separately interleaves two arrivals, abandonment,
enqueue, a single worker and shutdown with capacity one and two completion
consumers per request (one previously called). Real pool cancellation,
concurrent admission, queue overflow, two HTTP listeners and callback history
are exercised by the [hello consumer](../../examples/hello/gateway_middleware_tests.blood).

Exhaustion covers the listed finite partitions, not all strings, timings,
operating systems or interleavings. A completed response is the final buffered
`http.App` reply, not a TCP receipt from the peer. Assume the native HTTP
parser, regex runtime, monotonic clock, atomic operations, task cancellation,
channel and nonblocking observer contracts. An uncooperative native operation
or process trap is not a recoverable callback error.

| Rule | Source | Safety contract |
| --- | --- | --- |
| middleware-registration | sdk/routing/middleware/match.blood:231 | Reject malformed or repeated registrations, empty hooks, zero timeouts or limits, and invalid reads or predicates even in unreachable branches. |
| middleware-interest | sdk/routing/middleware/interest.blood:80 | Single-key JSON matchers round-trip through native types; malformed or ambiguous selectors cannot silently broaden an interest. |
| middleware-selection | sdk/routing/middleware/match.blood:180 | Compile against the selected public template and service, ignore parameter names, include HEAD in GET, and evaluate only matching residuals in registration order. |
| middleware-segments | sdk/routing/middleware/match.blood:43 | Whole-segment stars count one segment, double stars count zero or more without losing required prefix or suffix segments. |
| middleware-fields | sdk/routing/middleware/match.blood:66 | Compare every occurrence, decoding form queries before testing presence, absence, equality, prefix, alternatives and whole-value regular expressions. |
| middleware-view | sdk/routing/middleware/views.blood:130 | Selected reads preserve repeated values and cookie ordering and exclude reserved metadata in either spelling. |
| middleware-edits | sdk/routing/middleware/views.blood:45 | Replace, append and delete in order on a staged copy; a forbidden or malformed later operation cannot commit any earlier edit. |
| middleware-reply | sdk/routing/middleware/views.blood:167 | Permit a final status with either a valid structured error or raw bytes, rejecting illegal combinations and protected headers. |
| middleware-attributes | sdk/routing/middleware/attributes.blood:19 | Preserve typed values with bounded count and lengths, replacing repeated keys without overwriting framework attributes. |
| middleware-redaction | sdk/export/structural.blood:58 | Explicit redaction removes all four gateway attribute types from a previously unprotected request before downstream storage and export. |
| middleware-admission | sdk/routing/middleware/chain.blood:3 | A limited request hook refuses excess work without incrementing its count, and each admitted permit can be released exactly once. |
| middleware-context | sdk/routing/middleware/views.blood:20 | Set and clear typed fields in order and reject aggregate overflow without changing the committed snapshot. |
| middleware-state | sdk/routing/middleware/api.blood:251 | Request IDs isolate insertions, replacements and removals. A removed value stays absent without affecting the other request. |
| middleware-deadline | sdk/routing/edge.blood:99 | A fresh default or custom budget excludes the boundary and rejects monotonic regression. |
| middleware-continuation | sdk/routing/middleware/chain.blood:56 | Only an accepted chain reaches the target, once, and commits attributes. Fail-open does not override an intentional refusal; a failed edit never leaks. Closed overload and timeouts return 503 and other closed errors 500. |
| middleware-unwind | sdk/routing/middleware/chain.blood:136 | Unwind unskipped callbacks in reverse for entries with a passed or absent request hook, even following an early reply. Drop bad or late edits without replacing the result or replaying a write. |
| middleware-body | sdk/routing/middleware/chain.blood:87 | Observe and count only forwarded request bytes, but include the response body for both service and short-circuit replies, including for response-only observers. |
| middleware-completion | sdk/routing/middleware/completion.blood:124 | Each active completion receives final forwarded headers, status and rejection attribution even if its request hook was never reached; cleanup follows completion or immediate refusal of the job. |
| middleware-drain | sdk/routing/middleware/completion.blood:81 | Across shutdown, abandonment and a full queue, count dropped events individually, preserve pending batches, and finish only previously invoked or completed middleware. |
