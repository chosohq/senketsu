# Managed shutdown

The input checks run the actual budget, monotonic time, signal tape, HTTP dispatch
and OTLP accounting decisions. The protocol graph interleaves one synchronous
handler/claim, another intake attempt, repeated stop, release, exporter return
or stall and deadline crossings. It uses the SDK's `Drain` decisions; listener
registration, a successful final SQL operation, resource ownership and task
completion are modeled events. An owner may finish late while the forced
export is running. A forced process exit reclaims descriptors; it does not
certify a transaction outcome or claim that application defers ran.

Scheduling, deadline delivery, syscalls, actual process exit, database/collector
semantics and arbitrary application code are not proven. `tests/shutdown.py`
exercises a real Linux process, PostgreSQL, Redis and loopback OTLP/HTTP.
See also `ingress-server-drain`, `ingress-server-release`, `boundary-worker-drain`
and `workloads-stop-fence`.

| Rule | Source | Safety contract |
| --- | --- | --- |
| shutdown-budget | sdk/shutdown.blood:32 | An absent setting selects 5000 ms; malformed, zero, over-one-hour and overflowing budgets cannot start a managed process. |
| shutdown-clock | sdk/shutdown.blood:57 | Remaining nanoseconds decrease from the first stop; exact expiry, regression and late completion cannot earn more time. |
| shutdown-dispatch | sdk/server.blood:175 | New requests, including requests on existing connections and probes, are refused before dispatch after either watched signal or programmatic stop. |
| shutdown-watcher | sdk/shutdown.blood:167 | A watcher without a pollable descriptor fails startup and releases the acquired watcher; normal close releases it too. |
| shutdown-listener | sdk/shutdown.blood:201 | Only an attached native Linux listener can be shut down by the monitor. Detach clears the descriptor before close, and registration after stop is refused. |
| shutdown-embedded | examples/storefront/runtime.blood:89 | A shared API tick checks the stop gate before each of its eight possible receipt claims, including after an earlier claim completes. |
| shutdown-otlp | sdk/export/shutdown.blood:3 | Completion requires no queued, rejected, dropped or errored spans and all enqueued spans accounted for as exported. |
| shutdown-first-stop | sdk/shutdown.blood:50 | Repeated signals, programmatic shutdown or application return never restart the deadline or reopen intake. |
| shutdown-admission | sdk/shutdown.blood:105 | An admitted operation may finish with its resource after stop, but no new work is admitted. |
| shutdown-release | sdk/shutdown.blood:196 | The sole workload owner releases once after its active work; forced exit cannot be counted as a clean release. |
| shutdown-flush | sdk/shutdown.blood:158 | One final export follows release, or begins at expiry even when the owner has not drained; late release cannot repeat it. |
| shutdown-forced | sdk/shutdown.blood:159 | An expired drain remains incomplete through a late release and forces a nonzero exit after the final export attempt. |
| shutdown-export-timeout | sdk/shutdown.blood:141 | A stalled final export forces exit 1 at its own finite five-second limit, including after drain timeout. |
| shutdown-outcome | sdk/shutdown.blood:63 | Only timely successful cleanup and export yield success and exit 0; earlier failure yields Failed and elapsed grace wins as Timeout, both exit 1. |
