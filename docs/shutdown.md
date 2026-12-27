# Managed shutdown on Linux

The storefront API, local receipt worker and cloud relay use one process owner:
`senketsu.Shutdown.run`. The default grace period is **5,000 ms**. The storefront
reads `SENKETSU_SHUTDOWN_MS` (1–3,600,000) before opening resources. Invalid
values fail startup. Allow the supervisor more than this budget **plus five
seconds** for final export and process teardown.

1. Open the SIGINT/SIGTERM watcher **before** starting threads. A scoped task
   watches its pollable descriptor without consuming the signal. Even if a
   synchronous handler blocks in PostgreSQL, the monitor starts the monotonic
   deadline and shuts down the native listening socket. The listener owner
   retains and closes the descriptor; detach and shutdown use the same lock.
2. Check for a stop before dispatch, ticks and each worker fetch. Already
   connected clients cannot start a new handler: they get 503 or a closed
   connection. This includes probes. A worker admitted before stop may still
   finish a claim, write and acknowledge it. A stop after the poll suppresses
   the readiness update. Repeated stops don't extend the deadline.
3. Return from `Managed.run` **after** draining and releasing owned resources.
   Use `defer` in that scope so early returns close them too. A normal return
   starts shutdown if necessary. The monitor calls `FinalExport.flush` once
   after release or at grace expiry, whichever comes first.
4. `ShutdownResult.Success` maps to exit 0. Workload or export failure maps to
   `Failed` (1). Crossing the deadline, including during final export, maps
   to `Timeout` (1). Startup/teardown I/O errors must also exit nonzero. If the
   owner hasn't returned by the deadline, the monitor attempts export of
   already-ended spans, then terminates the process with status 1. An exporter
   stuck for five seconds is cut off with status 1.

**Forced exit is not clean release.** Never close a connection out from under a
borrower. On forced exit the OS reclaims remaining descriptors; application
defers and late spans are not guaranteed. A write can have committed without a
reply. Check durable state before retrying. An unacknowledged delivery remains
subject to the existing broker lease and retry rules.

## Wiring

At the program root provide `std.sys.Host`, `senketsu.ShutdownHost`, your
`senketsu.Managed` layer and a `senketsu.FinalExport` layer. The shutdown host
uses Blood's native thread pool and POSIX `shutdown(2)` for native Linux
listeners. Run one controller per process; don't start another signal consumer
or create unmasked threads first. Don't use a deterministic task scheduler.

```blood
let grace = senketsu.shutdown_ms() ?? return 1
let result = senketsu.Shutdown.run(grace) ?? return 1
return result.code()
```

`Managed.run(stop: senketsu.Shutdown) -> bool` runs on the calling thread.
Call `server.listen_until(stop)` on an existing `http.App` or
`runtime.run_until(stop)` with the same providers as `run_with_inspection`.
Workers call `stop.wait(delay_ns)` before work (`stop.wait()` doesn't block).
`stop.begin()` explicitly requests shutdown. Return `false` on a fatal error.
See the [API](../examples/storefront/runtime.blood), [receipt loop](../examples/storefront/isolation.blood)
and [relay](../examples/storefront/cloud.blood).

`FinalExport.None` is for hosts without buffered telemetry. The default
storefront does not send telemetry to an external destination. With
`Telemetry.Otlp` supply `FinalExport.Otlp(move config)` using your existing
client and trusted destination. Stop any periodic exporter before returning.
The hook treats reported drops, rejections, errors or pending spans as
incomplete export. See [OTLP](../sdk/export/README.md) and the
[loopback fixture](../examples/storefront/testdata/shutdown.blood).

`bin/senketsu test` runs [real process checks](../tests/shutdown.py) with
disposable PostgreSQL, Redis and an OTLP/HTTP receiver. While a PostgreSQL
lock blocks the synchronous handler, the test queues a TCP connection before
SIGTERM. Its closure or reset marks the listener dropping pending connections.
Only then must a fresh connection get `ECONNREFUSED`, with the process still
alive and inside its drain budget. A timeout is never evidence of refusal.
Separately, a request completed on an already accepted socket must get 503
while the original write commits. These checks complement the
[finite proofs](../sdk/verification/shutdown.md). Keep network and SQL
operation limits: a process watchdog isn't a per-request deadline.

## Encore comparison

Sources: [Rust shutdown guide](https://encore.dev/docs/rs/develop/shutdown),
[API](https://encore.dev/docs/rs/runtime/shutdown),
[v2.0.6 coordinator](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/shutdown.rs#L344-L405)
and [signal tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/tests/shutdown.rs#L220-L298).

This is a Linux, synchronous Blood HTTP/1 and worker contract, not Rust's
global Tokio controller. The host explicitly owns the watcher and final
exporter. No implicit watcher under tests, HTTP/2 stream drain, gateway
keep-accepting period, Windows stop events, worker manifest duration override
or global buffered log/metric pipeline is supplied here. A failed final
export is an error even if it returns before grace. Unlike Encore's background
cleanup of shared managers, Blood retains linear resource ownership until the
owner returns or the process exits. The compatibility `Server.listen` and
`Runtime.run*` entrypoints without a stop argument retain the reactor's own
socket-drain timer, not a forced process exit around blocking code.
