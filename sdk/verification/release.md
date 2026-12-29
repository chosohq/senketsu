# Release safety

## Modeling assumptions, limitations and effects

The subject is Senketsu’s deployment decisions, emitted controls and local drills for the
reference storefront, not a production clearance. Assume a dedicated project or namespace,
trusted images, isolated loopback, operator-controlled files and one operator at a time.
The recovery drill has one writer and compatible local schemas. Input classes distinguish
targets, actions, modes, boundary values, invalid inputs and identity or resource mismatches.
Checks on templates are about what the framework requests, not what the orchestrator enforces.

Abstract effects include provider readiness, caller and server evidence, stores, failures
between durable steps, restart, renewal and HTTP outcomes. Treat trust, authentication and
digest comparisons as observations; no cloud account, grant, TLS implementation, cryptographic
algorithm, scheduler or certificate authority is verified. Finite scenarios do not exhaust
parsers, arbitrary inputs, timings or workloads. SDK profile, workload packaging, discovery,
broker and storage primitives have separate inventories; this one covers their release wiring.

The model calls Senketsu’s target and security validation, database URL parser, secret lookup,
catalog validation, workload loader and the ACME fixture’s evidence checks on overlapping cases.
For ACME it varies the TLS response, issuer availability, issue count, stored and served identities,
process continuity and issuer and cache events. The remaining decisions are explicit
Blood abstractions of the cited Bash, SQL, Python, proxy, Compose, Helm and Terraform inputs.
No model reads this checkout or invokes those interpreters. Their own integration tests are
still needed to detect drift, including merges of overlays and actual schema validation.
An admission model enumerates products of representative classes (including missing or
conflicting settings); a syntax class is not a proof for every string accepted by a regex.

For the stateful checks, provider start, health, failure, drain and cleanup are distinct
events. SQL grants and session evidence denote role capabilities, not a database engine.
Chart rollout and HPA models concern configuration intent, using discrete reconciliation
steps, not observed pod availability. Certificate projections distinguish unchanged, valid
replacement and invalid replacement. Staging uses status, leaf and byte-equivalence classes,
with pending polls compressed into time steps. Recovery represents orders and receipts by
their sequential identities plus a generation marker for duplicate writes, compresses
equivalent readers, and compares one complete read cycle rather than simulating elapsed load.
Archive damage, read errors and prior-version compatibility are explicit inputs, not proofs
of backup tools, actual images or a provider's durability.

The split models distinguish the API and worker, their orchestration units, and each
provider's loopback authority. A binding file has a path and an underlying file identity.
Compose inspects the map contents; Helm can inspect only the references. Image identity
means the configured reference for Compose and the final digest or tag reference for
Helm, not inspected image bytes. A projection or checksum change means a request to roll
one pod template, not successful replacement or automatic external key rotation. The models
assume a coherent local receipt volume, no legacy writer or inherited grants and authorized
operator-provisioned credentials; neither metadata isolation nor live IAM is inferred.
Each split image loads synthetic role metadata from memory. A single queued order models
independent API and worker restarts. The upgrade graph crosses two configuration edits with
intervening or batched rendering; distinct checksum inputs stand for distinct revisions.
Policy parity models matching and stale artifact classes, not a live filesystem comparison.

The protected-project decisions call `ReleaseChange` directly with representative
digests, policy outcomes and removal lists. A projection models the host CLI's
canonical proposal, provider operation filters, effective grants, pinned images
and staged mount contents. The lifecycle model explores one protected project,
two revisions, rejection, drift, failure and retry under exclusive ownership.
Assume trusted local release inputs, private state, an authorized operator, intact
release tooling, collision-free digests and a cooperative local daemon. This is
not proof of Bash/Bun/jq, locking, filesystem atomicity, image provenance, Docker,
live IAM, agent identity, provider drift detection or authorization of a person.

The boundary follows docs/release.md:17 and docs/release.md:61. Approval to serve customers,
staging validation against real infrastructure, operator sequencing outside the shipped
commands, continuous availability, online backups, live failover and schema downgrade are
not automated release gates. A successful preview, startup or smoke run is not that evidence.

| Rule | Source | Safety contract |
| --- | --- | --- |
| release-deploy-command | bin/deploy:11 | Legacy dispatch accepts one self-hosted, aws or gcp target and one plan, migrate, up, status or stop action; review and protected execution have separate argument checks. |
| release-deploy-modes | bin/deploy:96 | Compose accepts only mtls or managed data and off, staging or production ACME, defaulting to mtls and off. |
| release-worker-count | bin/deploy:92 | Compose accepts 1 through 4 workers on cloud or split deployments; shared self-hosting requires 1 and starts no worker service. |
| release-cloud-bindings | bin/deploy:83 | Shared cloud up requires an absolute readable file with nonempty string bindings for invoices, order-placed, issue-receipt and ReportsKey. |
| release-compose-layout | bin/deploy:46 | The default shared layout and opt-in split are the only Compose layouts; split requires mtls data even when migrating. |
| release-split-images | bin/deploy:57 | Split nonmigration actions require distinct nonempty API and worker image references, with separate placeholders supplied only for plan. |
| release-split-migration | bin/deploy:49 | Split migration uses the standard owner job and image without split runtime overlays, images, binding maps or public ingress. |
| release-split-binding-files | bin/deploy:71 | Split cloud up requires two absolute regular binding files that do not resolve to the same underlying file. |
| release-split-binding-content | bin/deploy:74 | Unprotected split cloud up requires exactly the API invoices and ReportsKey map and worker invoices, order-placed and issue-receipt map with nonempty string values and identical bucket IDs. |
| release-queue-binding-mode | bin/deploy:78 | Only protected reviews may substitute a qualified order-placed.issue-receipt binding. The API and worker roles stay separate and the reviewed map must match the workload exactly. |
| release-aws-region | bin/deploy:89 | AWS up requires a nonempty region; other targets and offline previews do not. |
| release-compose-preview | bin/deploy:141 | Plan renders only project, worker count and service image, ports, namespace and command without starting anything or exposing environment or mount contents. |
| release-compose-status | bin/deploy:155 | Status only inspects services in the selected project. |
| release-compose-migration | bin/deploy:147 | Migrate waits for the isolated owner provider before a single one-shot job and starts neither runtime nor cloud nor public ingress services. |
| release-migration-cleanup | bin/deploy:146 | The deploy wrapper requests owner-provider removal on both successful and failed migration exits. |
| release-private-transition | bin/deploy:151 | Private up refuses a project with an existing ACME container, even if that container is stopped. |
| release-compose-stop | bin/deploy:156 | Stop removes this project's containers and orphans, not named volumes, external networks or provisioned resources. |
| release-enrollment | bin/deploy:31 | A protected project never falls back to legacy execution when its arguments, private state or exclusive lock are missing; a surviving protected container blocks unguarded execution. |
| release-change-inputs | bin/release.mjs:51 | Reject invalid, duplicate-key, ambiguous or oversized review documents and corrupt or foreign state. |
| release-change-placement | bin/release.mjs:211 | Use actual grouped or split placement for policy evaluation; require one distinct target-specific provider principal per cloud workload. |
| release-change-scopes | bin/release.mjs:175 | Project only authorized operations and require matching physical bindings in the actual role, not its peer. |
| release-change-grants | bin/release.mjs:191 | Compare declared workload grants, bridge operations and provider actions per identity, preserving changes that leave the other layers unchanged. |
| release-change-physical | bin/release.mjs:258 | A removed or replaced physical resource needs confirmation even with retained logical grants; deduplicate overlapping logical removals. |
| release-queue-projection | bin/release.mjs:142 | Project a physical queue only from the matching workload's declared consume permission, never a sibling with the same short name. |
| release-queue-transition | bin/release.mjs:253 | Match physical queues by topic and local name across a selector expansion or collapse. Report only a lost or rebound pair under its prior selector. |
| release-queue-approval | sdk/release.blood:28 | A shared-name retarget requires the exact prior qualified removal, and no stale proposal, identity change, sibling key or bare alias is admissible. |
| release-change-policy | sdk/release.blood:25 | No deny, invalid action or absent current plan can be overridden by an approval. |
| release-change-digest | cli/release/gate/main.blood:21 | Execution and any approval must name the recomputed plan, binding the revision, baseline, deployment, workloads, identities, effective grants and exact removals. |
| release-change-required | sdk/release.blood:19 | Only up with known unchanged infrastructure and no removal may proceed without approval, still naming the current plan. |
| release-change-removals | sdk/release.blood:28 | Require each pending removal exactly once, ignoring order but rejecting missing, duplicate and extraneous IDs. |
| release-change-snapshot | bin/release.mjs:330 | Execute only a reproducible pinned Compose snapshot with reviewed read-only non-secret mount bytes, not mutable input files or rebuilt images. |
| release-change-decision | bin/release.mjs:317 | Preview, approval and rejection do not execute; rejecting invalidates the old revision and any outstanding approval. |
| release-change-replay | bin/release.mjs:335 | Consume the decision and advance the revision before an execution attempt, including failed attempts. |
| release-change-commit | bin/deploy:159 | Only successful up advances the active workload baseline; failures require a fresh review and a successful retry can recover. |
| release-compose-topology | deploy/isolated/compose.yaml:48 | Compose keeps application and provider ports unpublished and the edge HTTPS binding on loopback, separating the split worker namespace from the API edge. |
| release-runtime-hardening | deploy/secure/compose.yaml:1 | Deployment containers use nonroot identities and read-only roots with all capabilities dropped and privilege escalation disabled. |
| release-runtime-profile | tests/chart.sh:62 | Release application processes select external security, disable wildcard binding and connect to the role-specific passwordless loopback provider. |
| release-receipt-placement | deploy/isolated/README.md:12 | Only self-hosting mounts receipt storage, writable by the shared storefront or the split worker and read-only for the split API; cloud uses a bridge and separate worker. |
| release-bindings-mount | deploy/chart/README.md:30 | Only the cloud bridge mounts the identifier map, read-only, never as application credentials. |
| release-provider-startup | deploy/secure/cloud.yaml:7 | Compose gates API and worker startup on database and applicable bridge health, with managed API startup also gated on cache health. |
| release-process-selection | examples/storefront/main.blood:69 | The standard image's worker and migrate commands take no extra arguments, require valid external deployment settings and never start HTTP; worker additionally requires a cloud target. |
| release-report-secret | examples/storefront/runtime.blood:171 | Cloud startup requires the provider's nonempty ReportsKey without local fallback; the optional self-hosted key cannot be empty when set. |
| release-report-access | examples/storefront/runtime.blood:19 | A configured reports key requires a matching bearer token before reading reports. |
| release-runtime-readiness | examples/storefront/runtime.blood:67 | A failed SQL or Redis read prevents readiness; worker progress is not readiness evidence. |
| release-cloud-cutover | tests/cloud.sh:50 | A cloud API leaves committed delivery pending without workers rather than creating local receipts or acknowledging on their behalf. |
| release-data-bootstrap | deploy/secure/bootstrap.sql:3 | Only the owner owns orders; runtime gets connect and schema usage without public database access or public schema creation. |
| release-data-timeouts | deploy/secure/bootstrap.sql:6 | Runtime SQL defaults to a 15-second statement limit, 5-second lock limit, 30-second idle transaction limit and pg_catalog-first search path. |
| release-managed-bootstrap | deploy/managed/bootstrap.sql:17 | Successful managed bootstrap revokes its temporary non-inherited operator membership in the owner role. |
| release-runtime-grants | deploy/secure/grants.sql:2 | Shared runtime grants are limited to order and report reads and inserts, subscription reads, delivery CRUD, sequence usage and cron reads and cursor updates. |
| release-runtime-database | examples/storefront/runtime.blood:120 | Shared external API and worker require verified app-role sessions, matching subscription and schedule, required DML and sequence privileges, and no DDL or cron definition changes. |
| release-split-logins | deploy/isolated/roles.sql:2 | Both split logins receive orders connection and public schema usage with runtime timeouts and search path but no administrative, replication, RLS bypass or DDL privileges. |
| release-split-business-grants | deploy/isolated/grants.sql:2 | Only the split API receives order and report reads and inserts, cron reads, cursor-column updates and cron sequence usage. |
| release-split-queue-grants | deploy/isolated/grants.sql:5 | Both split roles read subscription metadata and use the broker sequence; only the API inserts deliveries and only the worker reads, deletes and updates the seven settlement columns. |
| release-split-database-identity | deploy/isolated/compose.yaml:20 | The split API and worker each use a passwordless loopback URL, PgBouncer identity, client certificate mount and health query matching only their own SQL role. |
| release-split-entrypoints | deploy/isolated/entries.json:2 | Dedicated role images run their native entry without a shared worker argument or runtime override, placing the edge and four application services only on API and fulfillment.issue only on worker. |
| release-split-bridge | deploy/isolated/cloud.yaml:34 | Split cloud Compose places one bridge per role namespace with its own role selector and read-only grants and role-specific bindings, never the peer's binding file. |
| release-split-api-material | tests/isolated.sh:99 | Only the split API side receives read-only checkout policy, ingress and Redis configuration; workers receive no cache URL, client key, proxy or application secret variables. |
| release-split-progress-probe | deploy/chart/templates/workload.yaml:224 | Only split workers enable the health command with private memory-backed progress storage; Helm wires it to readiness rather than liveness. |
| release-split-provider-startup | deploy/isolated/cloud.yaml:50 | A split role starts only after its own database provider and applicable cloud bridge are healthy, independently of the peer workload. |
| release-split-independent-delivery | tests/isolated.sh:105 | Stopping the split worker leaves a new order queued without a receipt; a restarted worker can deliver with the API offline and a restarted API reads the matching receipt. |
| release-data-credentials | deploy/secure/README.md:38 | Database credentials mount only into the matching runtime or migration provider and never into application processes. |
| release-postgres-channel | deploy/secure/pgbouncer.ini:17 | The single-role loopback session pool resets backend state and requires TLS 1.2 or 1.3 with full upstream name and chain verification. |
| release-redis-channel | deploy/secure/haproxy.cfg:42 | In mtls mode the loopback Redis listener uses a client certificate, TLS, SNI and verified server chain and DNS name. |
| release-managed-overlay | deploy/managed/README.md:5 | Managed mode replaces only upstream data authentication, passes the mode to every Blood process and retains the authenticated edge with one cache listener. |
| release-managed-postgres | deploy/managed/postgres.sh:6 | Managed PostgreSQL accepts only a filtered DNS host, app or owner identity and exactly 64 lowercase hexadecimal password bytes. |
| release-managed-scram | deploy/managed/compose.yaml:14 | Managed PostgreSQL health requires TLS and SCRAM evidence for the current role, not an md5 login or successful ping. |
| release-managed-redis | deploy/managed/redis.sh:17 | Redis ACL mode pairs a DNS host and 64 lowercase hex bytes with the app user on 6379; Memorystore pairs IPv4 and lowercase UUID credentials on 6378. |
| release-managed-redis-trust | deploy/managed/redis.sh:87 | Managed Redis requires TLS 1.2 or newer, CA trust and the exact DNS or IP SAN for the selected authentication mode. |
| release-managed-cache-probe | deploy/managed/redis.sh:8 | Managed cache health requires a null response for the reserved readiness GET, not a proxy-local PONG. |
| release-managed-secret-handling | deploy/managed/README.md:44 | Managed passwords stay in provider-only files and private temporary storage, never in environment, arguments, image, logs or binding outputs. |
| release-edge-authentication | deploy/secure/haproxy.cfg:18 | The HTTPS edge requires TLS 1.2 or newer and a certificate from the dedicated caller trust domain even with a public server certificate. |
| release-edge-development | deploy/secure/haproxy.cfg:19 | The edge denies the developer route and descendants case-insensitively before application forwarding. |
| release-edge-headers | deploy/secure/haproxy.cfg:21 | The edge strips forwarded, Senketsu and trace context headers before proxying and sets one-year HSTS on responses. |
| release-acme-inputs | deploy/acme/start.sh:8 | The public launcher requires one filtered lowercase dotted hostname without wildcards and a filtered single-address certificate contact. |
| release-acme-issuer | deploy/acme/start.sh:3 | Only the selected staging or production directory is used; caller directory and renewal overrides cannot change the launcher policy. |
| release-acme-exposure | deploy/acme/compose.yaml:11 | Only the opt-in public overlay publishes 80 and 443 for HTTP-01 and HTTPS; the edge remains loopback-published. |
| release-acme-hops | deploy/acme/Caddyfile:21 | Public forwarding requires a trusted external client and re-encrypts to the authenticated api.internal edge with a separate client identity. |
| release-acme-state | deploy/acme/compose.yaml:31 | ACME account and certificate state persists through restart in volumes separated by project and issuer mode. |
| release-acme-refusal | sdk/cmd/acmecheck/main.blood:201 | Only the TLS certificate-required alert counts as anonymous rejection; a successful connection, network error or HTTP failure does not. |
| release-acme-reuse | sdk/cmd/acmecheck/main.blood:205 | The first authenticated leaf served after restart must match storage and the original nonempty serial while issuance is paused with exactly one certificate issued. |
| release-acme-rotation | sdk/cmd/acmecheck/main.blood:209 | Rotation requires distinct nonempty serials issued in order by the local CA, successful renewal and subsequent cache replacement in the same running Caddy process. |
| release-chart-inputs | deploy/chart/values.schema.json:4 | The chart rejects missing required or unknown fields and ill-typed or malformed names, hosts, images and IPv4 CIDRs, including a zero prefix length. |
| release-chart-platform | deploy/chart/Chart.yaml:6 | The native-sidecar chart requires Kubernetes 1.33 or later and selects Linux amd64 nodes. |
| release-chart-target | deploy/chart/values.schema.json:141 | Shared Helm self-hosting forbids cloud inputs; cloud targets require bridge and named bindings with AWS role and region or GCP service account and optional signer, never mixed identities. |
| release-chart-secrets | deploy/chart/templates/_validate.tpl:54 | All configured shared and split PostgreSQL, edge, server TLS and mounted bindings Secrets must be distinct, and no bindings ConfigMap can alias a generated provider map. |
| release-chart-migration | deploy/chart/templates/workload.yaml:31 | Migration renders only a no-retry 300-second owner Job with PgBouncer, without a runtime Deployment, cloud identity, ingress, receipt mount or scaling resources. |
| release-chart-identity | deploy/chart/templates/workload.yaml:10 | Only cloud runtime service accounts request target-specific identity annotations; no release asks for automatic Kubernetes API tokens or application RBAC. |
| release-chart-aws-identity | deploy/chart/templates/workload.yaml:63 | The AWS pod requests IRSA injection only for the bridge and disables EC2 metadata credential fallback there. |
| release-chart-network | deploy/chart/templates/network.yaml:53 | Only edge pods receive ingress and Redis egress; all pods get DNS and PostgreSQL plus cloud runtimes get HTTPS excluding link-local and GCP-only metadata exceptions. |
| release-chart-probes | deploy/chart/templates/workload.yaml:156 | Native sidecars gate app startup on database and applicable bridge and cache listeners; edge readiness checks the API and applicable bridge. |
| release-chart-split-mode | deploy/chart/templates/_validate.tpl:11 | Split rendering requires AWS or GCP runtime, top-level replicas 1, no autoscaling and no shared identity or bindings, even without schema validation. |
| release-chart-split-fields | deploy/chart/values.schema.json:37 | Split requires exactly two complete role configurations with image, replicas, PostgreSQL secret, identity and bindings; disabled split forbids either role's settings. |
| release-chart-split-identities | deploy/chart/templates/_validate.tpl:23 | Each split role requires only its target's identity type without signing, with distinct principals after case folding and ignoring AWS role paths. |
| release-chart-split-images | deploy/chart/templates/_validate.tpl:33 | Helm requires distinct shared, API and worker image references and rejects reuse of a digest under different names. |
| release-chart-split-bindings | deploy/chart/templates/_validate.tpl:36 | Each split role requires an external named Secret or ConfigMap, with distinct binding names even across kinds. |
| release-chart-split-selectors | tests/split-chart.sh:48 | API and worker have disjoint named Deployments, service accounts, provider maps and policies with matching component selectors; only API gets the release Service and optional Certificate. |
| release-chart-split-accounts | tests/split-chart.sh:94 | Each split pod uses its own KSA and cloud principal, requesting bridge-only IRSA with metadata fallback disabled on AWS or metadata-enabled nodes on GCP, without automatic Kubernetes tokens. |
| release-chart-split-policy | deploy/chart/templates/providers.yaml:12 | Each split provider map contains only that component's grants and API-only checkout policy; missing required packaged policy prevents rendering. |
| release-chart-split-projection | deploy/chart/templates/workload.yaml:249 | Only the split bridge receives the read-only bindings projection combining its role's grants and that role's external binding map, with matching role and no signer. |
| release-chart-split-parity | tests/split-chart.sh:9 | Packaged checkout policy, role grants and rendered database identities must match the corresponding repository sources. |
| release-chart-split-replicas | deploy/chart/README.md:36 | Split API and worker independently accept integer fixed counts 1 through 16 and receive per-component spread and matching one-unavailable budgets only above one. |
| release-chart-split-upgrade | tests/split-chart.sh:132 | Updating the worker image or count leaves the API Deployment unchanged, and changing API count, TLS or Redis leaves the worker Deployment unchanged. |
| release-chart-split-checksums | deploy/chart/templates/workload.yaml:55 | Every split pod template incorporates its own provider configuration and cloud identity checksums so changing either updates the corresponding template. |
| release-chart-redirect | deploy/chart/templates/providers.yaml:60 | The chart's plaintext edge redirects only GET or HEAD slash paths to the configured HTTPS host and denies other requests without forwarding. |
| release-chart-certificate | deploy/chart/templates/network.yaml:26 | Only a runtime with a configured issuer requests a host-specific Certificate, always rotating the key and renewing at 33 percent remaining lifetime. |
| release-chart-rotation | deploy/chart/templates/workload.yaml:182 | Edge liveness detects projected key changes or listener loss and requests an edge-only restart after two failures, without automatic fallback to offline keys. |
| release-fixed-replicas | deploy/chart/values.schema.json:29 | Fixed cloud counts are integers 1 through 16; self-hosting always uses one replica and Recreate updates. |
| release-scaling-admission | deploy/chart/templates/_validate.tpl:11 | Autoscaling is opt-in only for a shared cloud runtime with fixed-count input left at 1, never migration, split or self-hosting. |
| release-scaling-range | deploy/chart/templates/autoscaling.yaml:2 | Autoscaling limits are ordered integers from 2 through 16 and CPU utilization is an integer from 1 through 100. |
| release-scaling-requests | deploy/chart/values.schema.json:51 | CPU autoscaling requires and renders one integer request from 1 through 8000 millicores per app container and native sidecar. |
| release-scaling-ownership | tests/autoscale.sh:45 | The CPU autoscaler targets the entire release Deployment and Helm omits fixed replicas on install and upgrade. |
| release-scaling-stability | deploy/chart/templates/autoscaling.yaml:26 | Scale-in requests a 300-second stabilization window and at most one pod per 60 seconds. |
| release-cloud-rollout | deploy/chart/templates/workload.yaml:39 | Cloud updates request zero unavailable, one surge pod, five ready seconds and a 60-second termination grace period. |
| release-disruption-budget | tests/chart.sh:118 | Only replicated or autoscaled runtimes request soft node spread and a one-unavailable disruption budget matching the workload selector. |
| release-plan-prefix | deploy/catalog/main.tf:7 | Deployment prefixes are lowercase letter-led alphanumeric groups with single hyphens and no reserved goog, sthree or amzn-s3-demo prefix per the catalog filter. |
| release-plan-ownership | deploy/catalog/main.tf:34 | Terraform accepts only named apps, unique nonblank service names and supported resources owned by a declared service. |
| release-plan-identifiers | deploy/catalog/main.tf:89 | Resource names use alphanumeric groups with single separators. Normalized identifiers including the scope of repeated subscription names must be unique per kind. |
| release-plan-name-limits | deploy/catalog/main.tf:95 | Generated identifiers fit 63 characters or 40 for caches; bucket identifiers exclude the reserved google variants and s3alias and an suffixes. |
| release-plan-subscription | deploy/catalog/main.tf:48 | Subscription detail names an exact declared topic; its output retains that link and a per-subscription dead-letter identifier. |
| release-plan-queue-scope | deploy/catalog/main.tf:80 | Shared subscription names use topic-qualified output keys and distinct normalized queue and dead-letter IDs; normalization collisions fail instead of sharing an ID. |
| release-plan-schedule | deploy/catalog/main.tf:55 | Cron detail has five fields and previews its owner and UTC schedule without scheduling an invocation. |
| release-plan-use | deploy/catalog/main.tf:60 | Terraform use edges must be unique, reference a declared service and resource, match the kind's action set and respect secret, config and subscription ownership. |
| release-plan-grants | deploy/catalog/main.tf:133 | Service policy previews derive only from explicit uses, not ownership, routes or calls, and do not provision application principals or grants. |
| release-plan-bucket-permissions | deploy/README.md:39 | Bucket list, read, write and delete map to distinct permissions; AWS list is bucket-scoped and GCP write grants creation without deletion. |
| release-plan-bindings | deploy/README.md:37 | Provisioned bindings identify named resources and endpoints only; config and unprovisioned stores remain external and secrets contain no version values. |
| release-plan-data-opt-in | deploy/README.md:43 | Database and cache planning is independently opt-in per kind, covering each declaration of the selected kind and none otherwise. |
| release-plan-aws-network | deploy/aws/data.tf:29 | Opted-in AWS stores require valid nondefault subnet groups and explicit security groups, plus a valid user group for each cache. |
| release-plan-gcp-network | deploy/gcp/data.tf:26 | GCP roots require valid project and region identifiers and each opted-in data kind requires an explicit nondefault network path. |
| release-plan-data-protection | deploy/README.md:33 | PostgreSQL plans request private, deletion-protected and backed-up instances with AWS encrypted storage and managed password or GCP encrypted-only connections. |
| release-plan-cache-protection | deploy/README.md:34 | Managed cache plans require private connectivity, TLS and the designated AWS user group with at-rest encryption or GCP IAM with deletion protection. |
| release-plan-bucket-protection | deploy/README.md:30 | Both bucket plans disable force deletion and require private access with AWS ACL suppression, public blocks and encryption or GCP uniform access and public prevention. |
| release-plan-aws-delivery | deploy/aws/messaging.tf:46 | AWS plans bind encrypted queues to their exact source topic and redrive after five receives to an encrypted 14-day DLQ accepting only its source queue. |
| release-plan-gcp-delivery | deploy/gcp/messaging.tf:48 | GCP plans bind each pull subscription to its topic and dedicated nonexpiring 14-day DLQ after five attempts, scoping forwarding and acknowledgment to the project service agent. |
| release-stage-authorization | deploy/operations/staging:149 | Staging makes no connection without explicit write authorization, a supported target and an absolute profile with unique, exact target, origin and caller fingerprint fields. |
| release-stage-origin | deploy/operations/staging:34 | Only a bare HTTPS origin with lowercase DNS host or localhost and optional canonical port 1 through 65535 is eligible. |
| release-stage-caller | deploy/operations/staging:57 | Before connecting, staging requires a private regular matching key, pinned caller leaf and trusted client chain valid now and seven days ahead. |
| release-stage-server | deploy/operations/staging:88 | Every staging connection requires TLS 1.3 or newer, trusted chain, exact server DNS SAN, more than seven days left and the same leaf across requests. |
| release-stage-boundary | deploy/operations/README.md:57 | Staging contacts the approved authority directly without proxy, redirect, bearer token or logging credentials, request or response contents. |
| release-stage-access | deploy/operations/staging:109 | A write requires exact ready status and bytes, an explicit certificate-required anonymous TLS alert, hidden developer catalog and cloud-only unauthenticated reports rejection. |
| release-stage-write | deploy/operations/staging:161 | A run submits at most one synthetic order and never retries a possibly committed POST. |
| release-stage-order | deploy/operations/staging:124 | Only 201 with unique exact order fields, matching synthetic purchase, integer total, placed status and positive signed-64-bit integer ID permits verification. |
| release-stage-receipt | deploy/operations/staging:134 | Only a pending 404 receipt can trigger another poll within 30 seconds; success requires repeated 200 order and receipt reads matching the creation bytes. |
| release-stage-bounds | deploy/operations/staging:104 | Staging rejects incomplete or larger-than-64-KiB responses, uses network timeouts and caps the whole run at 90 seconds. |
| release-recovery-isolation | tests/recovery.sh:9 | Recovery requires local Docker, local storefront images and isolated disposable infrastructure without published ports, with cleanup scoped to the drill. |
| release-recovery-images | tests/recovery.sh:33 | Explicit rollback images must resolve to distinct identities; the default changes policy on one binary and is not version compatibility evidence. |
| release-recovery-drain | tests/recovery.sh:90 | Each backup or image replacement requires the previous writer to have stopped with clean exit. |
| release-recovery-cache | tests/recovery.sh:150 | Cache outage fails readiness but preserves liveness and SQL-backed reads; a cold cache repopulates with the original order. |
| release-recovery-snapshot | tests/recovery.sh:164 | The cold snapshot captures committed SQL including an unleased storage retry together with the existing receipt bytes after writes drain. |
| release-recovery-restore | tests/recovery.sh:180 | Fresh restore checks both archive hashes, restores SQL transactionally and compares the receipt manifest and pending retry before restarting. |
| release-recovery-retry | tests/recovery.sh:188 | Recovery cannot pass until the pending receipt matches the committed order and the delivery queue has cleared. |
| release-recovery-rollback | tests/recovery.sh:199 | Rollback after lost acknowledgment preserves the receipt manifest including metadata, drains the replay and still accepts a new order. |
| release-recovery-restart | tests/recovery.sh:240 | Re-upgrade and restart must preserve every order and receipt, descending list contents and an empty queue through the bounded 1–300 second read drill. |
