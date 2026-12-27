# Release status

**Suitable for local evaluation with synthetic data. Not cleared for production.** The [comparison](encore-rs.md#acceptance-tests) defines more than a list of APIs. Each row here names what can be exercised and where the comparison stops. None of the tests certify customer workloads or a cloud deployment.

| Reference scenarios | Implemented here | Not equivalent yet |
| --- | --- | --- |
| M1–M4 · app model | A compiled Blood catalog, ownership and reference checks, explicit exposure, compiled HTTP route matching, domain and call graph | Automatic source scanning, automatic use-site permissions, complete Encore route and manifest semantics, arbitrary service process groups |
| M5–M9 · calls and policy | Typed JSON client with bounded calls, declared edges, configured peer discovery, W3C context, limited typed fields, explicit pub/sub opt-in map | OpenAPI/GraphQL/gRPC code generation, authenticated inter-service transport, full gateway middleware and policy engine. Context fields are not identity proofs. |
| D1–D2 · SQL | PostgreSQL migrations with advisory locking, drift detection and transaction rollback, separate migration and runtime identities in the external profile, raw and pooled connections, explorer | Separate read-only identities, managed replicas and failover, ClickHouse |
| D3–D4 · objects | Local binary files, ETags, conditional writes, ranges, revisions and metadata; S3 and Cloud Storage get/put/create-only/delete/list via bridge | Live cloud verification, full cloud metadata/ranges/versions, R2, signed URLs, lifecycle and retention policies, cross-host concurrency |
| D5 · Redis | Real Redis, bounded reuse, atomic updates, expiry, pipelining and transactions | Cluster routing, IAM refresh, full optimistic transaction retry policy and complete typed command groups |
| D6–D8 · events | Typed JSON, transactional PostgreSQL fanout, per-key ordering, lease fencing, backoff, failed delivery replay; cloud outbox relay, SNS/SQS and Pub/Sub pull, ack and retry | Live broker verification, cloud ordering, full message attributes/filtering and encodings, exactly-once mode. Consumers must tolerate redelivery. |
| D9 · jobs | UTC cron and aligned intervals, local opt-in, manual triggers, stable retries, idempotent report insert | Highly available scheduler, durable missed-run recovery and remote HTTP delivery. The example dispatches in process. |
| O1–O2 · settings | Environment-backed service/shared/global names, redacted values, optional secrets, AWS and Google secret reads, typed validated JSON snapshots, restart on watched changes | Live IAM verification, per-process IAM, layered config and coordinated hot updates |
| O3–O5 · developer experience | Isolated Docker resources per test invocation, persistent dev volumes per checkout and app, watch, CLI checks and two end-to-end exercises | Automatic isolation per individual test/fork, daemon sessions, MCP server and cross-process test propagation |
| O6 · telemetry | Local trace journal, resource spans, logs, metrics, optional OTLP exporter, signal-aware drain | Automatic all-call instrumentation, full trace stitching across asynchronous workers, policy redaction for user-supplied text, managed log/metric storage |
| O7–O8 · deployment | [Three target profiles](../deploy/targets.md), Docker Compose, Helm for EKS/GKE/self-hosting, Terraform, automatic HTTPS via Caddy or cert-manager | Live clusters, public ACME and DNS validation, managed database/cache auth, service-specific images, preview environments, production rollout, enterprise SSO/RBAC, operational audit and rollback |

## How to verify

Use the [root instructions](../README.md#verify) on a clean checkout. The container smoke test requires local Docker, the image built from this revision, and no external account:

```sh
bash tests/container.sh
bash tests/external.sh
```

The first test creates a disposable network, volume, PostgreSQL and Redis. It starts the service with a read-only root filesystem and no Linux capabilities, checks readiness and that the developer API isn't mounted, submits an order, verifies its receipt and checks clean shutdown. It restarts the container and verifies both the order and object persisted. The second exercises the [external security profile](../deploy/secure/README.md) against certificate-authenticated PostgreSQL, Redis and ingress. Cleanup runs on exit. For Terraform validation, run the [offline plan and mock tests](../deploy/README.md#verification). `bin/senketsu plan` emits the same document as `/dev/catalog` without opening the HTTP listener.

The [full verification sequence](../README.md#verify) additionally exercises:

- `tests/deploy.sh`: the three Compose targets with public TLS off, staging and production, plus invalid target/profile combinations.
- `tests/cloud.sh`: includes `tests/external.sh`, tests provider image startup and shutdown without networking, then uses an in-memory bridge fixture for the real Blood API and worker. Separate Go race tests exercise both official cloud SDKs against stub HTTP transports. This is **not** an end-to-end cloud test.
- `tests/acme.sh`: local ACME issuance and renewal with Caddy and Pebble, persistent state and caller authentication. No public CA calls.
- `tests/chart.sh`: renders and validates Helm configurations, then locally checks HAProxy certificate replacement and authentication. It does not run a cluster, identity webhook or cert-manager controller.

## Performance methodology

Build with `BLOOD_CPU=generic bin/senketsu build`, then `docker build -t senketsu-storefront .`. With `wrk` installed, run `SENKETSU_BENCH=1 bash tests/container.sh`. This measures an order read after cache warm-up and a PostgreSQL list with one order, each for ten seconds at 16 keep-alive connections and two client threads. Watch for errors and verify data before interpreting throughput. It is not an internet or TLS benchmark and is not a comparison with Encore.

One run on 2026-12-27 of the original local alpha (before external providers), Linux x86-64, two vCPUs and 8 GiB shared by `wrk`, the storefront and Docker services, Blood 0.0.25, PostgreSQL 17, Redis 7:

| Request | Responses | Requests/s | Median | p99 |
| --- | ---: | ---: | ---: | ---: |
| `GET /orders/1` (warm cache) | 257,007 | 25,448 | 600 µs | 2.30 ms |
| `GET /orders` (one row) | 182,763 | 18,096 | 837 µs | 2.39 ms |

`wrk` reported no socket errors or non-success responses in these runs. The test does not validate every response body during load.

The HTTP router is compiled once. Database and Redis leases are bounded, timed operations use a monotonic clock, and the journal caps spans, rows and encoded bytes. The handler reactor and local worker tick currently perform blocking operations inline. A stalled dependency can delay unrelated work. Run independent sustained concurrency, slow-consumer, outage and restart tests before setting latency or availability objectives.

## Production gates

1. **Toolchain and security.** The external profile avoids Blood TLS and PostgreSQL SCRAM on the reference path. It does not resolve the [upstream compiler limitations](blood.md). Independently review the native boundary, network isolation, service identity, certificate rotation, secret distribution, redaction and ingress.
2. **Access and isolation.** Separate migration privileges from runtime roles, scope each service to required resources, authenticate internal calls, test tenant isolation and keep administrative APIs off the public plane. Replace the sample's optional reports token and public order routes before handling real data.
3. **Provider evidence.** Validate AWS, Google Cloud and self-hosting in isolated, authorized staging environments. Test real permissions, public DNS, issuance and renewal, private key rotation, failover, backups, restores, retries, dead letters, rolling migration compatibility and rollback. A Terraform plan is not that evidence.
4. **Operations.** Define SLOs, data retention, support boundaries, on-call ownership and recovery objectives. Collect load, soak and fault-injection results against representative workloads and audit the build/release supply chain. Independent approval is required before serving customer traffic.
