# Local MCP inspection

`bin/senketsu setup` verifies this separate locked workspace. Start `bin/senketsu run --redact` in a trusted checkout with disposable local data. Configure a local MCP client to launch `/absolute/path/to/bin/senketsu` with the single argument `mcp`. Set `PORT` in that client's environment if the app isn't using `9400`. For a detached session, use the port from `bin/senketsu status`.

The Blood `mcp` and `mcp.stdio` packages handle protocol negotiation and newline-delimited JSON-RPC over stdin/stdout. The adapter uses fixed loopback GETs, does not follow redirects, accepts no URLs, and does not start a session or listen on a network port.

| Tool | Arguments | Result |
| --- | --- | --- |
| `service_catalog` | `{}` | Service names, calls and routes. No secret or resource values. |
| `metrics_list` | `{}` | Built-in runtime integer counters. |
| `trace_list` | `{}` | Latest 20 completed segments. |
| `trace_get` | `{"id":"<32 lowercase hex digits>"}` | Retained segments with links, timings, status and span kinds; no paths, names, headers, resource keys, details or bodies. |

Results are JSON in text content. Tool calls cannot run SQL, inspect rows, read object bodies, trigger jobs, change ports or access cloud accounts. Fixed names and routes still describe your application. Use trusted clients and a trusted loopback listener; possession of a local port is not an identity check. The server is separate from dashboard HTTP and has no hosted control-plane tools.

`bash tests/debug.sh` exercises a protocol handshake, all four tools and rejection cases against a live local storefront. After changing the observer, also run `(cd cli/mcp && blood --frozen check && blood --frozen lint)`.

The explicitly enabled [Pub/Sub operator](../../docs/pubsub-operator.md#stdio) is a separate executable and tool catalog. `mcp --pubsub` can change synthetic local broker data after confirmation; plain `mcp` cannot.
