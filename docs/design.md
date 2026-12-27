# Senketsu: design and parity target

The reference is [Encore.rs](https://encore.dev/rs) and its [Rust SDK](https://encore.dev/docs/rs/runtime/encore-dev), not a port of the Encore.go route annotations. Use [Blood's own runtime model](blood.md). The objective is behavior and developer workflow, not a source-compatible Rust crate. An application should be able to use a resource without adopting the sample shop, the dashboard or a proprietary control plane.

## Boundaries to preserve

1. **Discovery before effects.** Represent service ownership, domains, explicit gateway routes, client edges and resource declarations in Blood. Plan and validate before listening. Keep an inspectable, serializable catalog with no credentials. Use the same data for routing, local operations, documentation and topology. A local monolith and independent service processes have different trust boundaries.
2. **Storage and execution.** Talk to real PostgreSQL and Redis. Isolate local state per workspace. Object keys are not host paths. Persist publications independently of delivery, with one acknowledgment per subscription. Protect retried side effects with idempotency keys. Use UTC for schedules. Time out network work and bound queues.
3. **Developer plane.** Show traces with a time axis and span details, database tables and SQL, a directed dependency map, and a catalog grouped by domain. Derive counts, edges and durations from the running app; empty states must be truthful. Keep administrative capabilities local and separate from the public API. Never copy secret values, authorization headers, request bodies or SQL arguments into telemetry.
4. **Release plane.** A local provider proves local semantics only. A production provider needs explicit account/region selection, managed resource lifecycle, least-privilege IAM, rollback, a supported transport stack and failure testing. No cloud provisioning or customer-data operations as a side effect of local development.

## Acceptance probes from the reference

| Reference | Probe |
| --- | --- |
| [Services](https://encore.dev/docs/rs/primitives/services), [clients](https://encore.dev/docs/rs/runtime/clients) | Reject duplicates and unresolved edges. Expose only declared routes; internal calls propagate context, external requests never receive private context. Verify generated typed client and gateway behavior independently. |
| [Databases](https://encore.dev/docs/rs/primitives/databases) | Provision per name. Migrate in numeric order. Verify replay, failure, concurrent startup, parameters, transaction rollback, connection reuse, least-privilege reads, and persistence across restarts. |
| [Buckets](https://encore.dev/docs/rs/primitives/object-storage) | Round-trip arbitrary bytes. Check metadata, prefix pagination, create-only races, delete, versioned and signed access separately. |
| [Topics](https://encore.dev/docs/rs/primitives/pubsub) | Deliver a typed payload to independent consumers. Crash after claim; observe redelivery. Check dead-letter and ordering behavior separately. Do not describe at-least-once as exactly-once. |
| [Redis](https://encore.dev/docs/rs/primitives/redis) | Check TTL, missing value, atomic operations, pipelines, transactions, data structure commands, separate databases and connection failure. |
| [Secrets](https://encore.dev/docs/rs/primitives/secrets), [config](https://encore.dev/docs/rs/runtime/config) | Distinguish private/shared/global, optional and required values. Detect missing values before serving. Prove redaction. Validate typed config and reject invalid reloads. |
| [Cron](https://encore.dev/docs/rs/primitives/cron-jobs) | Reject intervals that do not divide a UTC day. Local scheduled execution is opt-in; manual runs remain possible. Test stable execution ID on retry. |
| [CLI](https://encore.dev/docs/cli/cli-reference), [testing](https://encore.dev/docs/rs/runtime/testing) | Start a new checkout, run parallel isolated tests, clean up, rebuild, inspect traces and data, stop gracefully. Per-worktree isolation and per-test isolation are not interchangeable. |
| [Telemetry](https://encore.dev/docs/rs/runtime/telemetry), [deployment](https://encore.dev/docs/platform/introduction) | Correlate requests, calls, query templates, logs and spans. Verify policy, scaling, recovery and rollout on real providers. Track vendor-operated platform features separately from SDK support. |

This is the target, not a list of shipped features. See the repository README for tested coverage and remaining release gates.
