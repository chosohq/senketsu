# Native local cron

The SDK, catalog and planner decisions below exercise production Blood
functions on the listed partitions. The Run model explores two generations,
three ordered UTC minute slots, one mutable schedule, one pending metadata
read and up to two simultaneous calls. The transport, management and
placement decisions model the service boundary; they are not proofs about
the compiler, arbitrary strings, HTTP, OS cancellation, SQLite, wall time,
identifier uniqueness, task fairness or a deployed scheduler. The separate
`croncheck.main` acceptance driver uses real service processes.

| Rule | Source | Contract |
| --- | --- | --- |
| cron-job | sdk/cron/job.blood:20 | A job is immutable metadata. Local is opt-in; tags do not alter the runtime target. |
| cron-name | sdk/internal/cronplan/declaration.blood:50 | Validate lowercase names with interior hyphen and underscore and at most 63 characters. |
| cron-identity | sdk/catalog.blood:196 | Equivalent hyphen and underscore spellings collide even across services. |
| cron-tags | sdk/internal/cronplan/declaration.blood:55 | At most 32 labels; reject reserved keys, invalid characters and lengths. |
| cron-projection | sdk/internal/cronplan/declaration.blood:64 | Preserve path, service, source, doc, domain, tags, title and explicit false through checked metadata. |
| cron-binding | bin/discovery/cron.blood:80 | Require one direct compiler-resolved module-level constructor with literal options in a main service. |
| cron-launch | sdk/cmd/launcher/catalog.blood:191 | Require a linked HTTP service and checked definition, not a callback, implicit grant or subscriber. |
| cron-duration | sdk/internal/cronplan/duration.blood:50 | Every selects positive whole minutes dividing 1440 from checked millisecond terms. |
| cron-nearest | sdk/internal/cronplan/duration.blood:57 | The nearest daily divisor wins and a tie prefers longer. |
| cron-grammar | sdk/internal/cronplan/schedule.blood:76 | Five-field UTC expressions use lists, names, ascending ranges, question marks and positive steps; Sunday is zero. |
| cron-day | sdk/internal/cronplan/schedule.blood:111 | Unstepped wildcards require both day masks; otherwise either suffices. |
| cron-grid | sdk/internal/cronplan/schedule.blood:120 | Every is anchored at UTC midnight, not the worker's start. |
| cron-next | sdk/internal/cronplan/schedule.blood:126 | Next time is strictly later than the current minute and is limited to 366 days. |
| cron-override | cli/pubsub/daemon/cron.blood:101 | Persisted true or false overrides only this checkout; disabled and closed jobs have no next time. |
| cron-store | cli/pubsub/daemon/cron_store.blood:107 | A missing store permits default reads but not writes; failed reads suppress scheduled, not manual requests. |
| cron-tick | cli/pubsub/daemon/cron.blood:186 | Each serving Run sees each wall minute at most once with no catch-up after a gap or rewind. |
| cron-generation | cli/pubsub/daemon/cron.blood:149 | Reading metadata across a stop or replacement cannot open or target a different generation. |
| cron-overlap | cli/pubsub/daemon/cron.blood:174 | A pending call does not block later due calls or impose a serialized lease. |
| cron-stop | cli/pubsub/daemon/session.blood:481 | Only Run owns scheduling. Stop retires the generation, while terminal detach preserves it. |
| cron-call | cli/pubsub/daemon/cron.blood:127 | Manual can open Run regardless of opt-in; invalid declarations and unknown targets cannot open it. |
| cron-environment | cli/pubsub/daemon/session.blood:206 | A cold caller supplies the environment or uses the daemon fallback without pinning; a warm process keeps its snapshot. |
| cron-dotenv | cli/pubsub/daemon/environment.blood:114 | An application process inherits supplied values over service and app defaults; directory substitutions cannot observe a caller value. |
| cron-client | cli/pubsub/daemon/cron_api.blood:118 | A nonempty process environment on loopback RPC requires this daemon's client key and cannot override the selected checkout. |
| cron-rebuild | cli/pubsub/daemon/session.blood:225 | Rebuild stale manual targets on request and keep prior serving code when compilation fails. |
| cron-wire | cli/pubsub/daemon/cron_call.blood:130 | Send an empty platform POST to the app service prefix, matching execution and request IDs, and a separate trace. |
| cron-trace | cli/pubsub/daemon/cron_call.blood:137 | Preserve a client root span and proxy parent link with no raw query in the name. Classify transport and HTTP failures separately. |
| cron-origin | cli/pubsub/daemon/port.blood:56 | Cron attribution comes from the local service port header prefix, never a gateway grant or proof of identity. |
| cron-deadline | cli/pubsub/daemon/cron_call.blood:134 | Remaining budget includes attachment and rebuild, defaulting to 60 seconds manual and 600 scheduled. |
| cron-result | cli/pubsub/daemon/cron_cli.blood:68 | A non-2xx reply is a CLI failure but remains a response for RPC and MCP. Transport failures remain errors. |
| cron-local-api | cli/pubsub/daemon/cron_api.blood:71 | Control calls require this loopback host, acceptable origin and the same checkout; validated namespace and mode selectors do not retarget cron. |
| cron-mcp | cli/pubsub/daemon/cron_mcp.blood:52 | Local MCP settings accept on, off or declared. Trigger defaults to rebuild without a caller environment. |
