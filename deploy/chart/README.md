# Senketsu on Kubernetes

One experimental storefront chart, three targets. It consumes **existing** infrastructure. It does not provision a cluster, DNS, databases, identity grants or storage. Use only disposable staging data. Installing the chart may create a billable, internet-facing load balancer. Rendering and the local tests do not.

## Preview

From the repository root, select **one** target file:

```sh
target=self-hosted
chart=deploy/chart
helm template shop "$chart" -f "$chart/values-$target.yaml" --kube-version 1.33.0
bash tests/chart.sh
```

The test needs Linux amd64, Bash, curl, tar, gzip, sha256sum, jq, OpenSSL 3 and Docker. It downloads checksum-pinned Helm, yq and kubeconform, checks eleven renders and both issuer examples in addition to the matrices below, and runs the rendered HAProxy command locally with disposable certificates. It simulates kubelet restarting the edge after rotation. It does **not** contact a cluster, ACME, DNS providers or cloud APIs, or test controller behavior.

With Helm 4.3.0, yq 4.55.1, jq, gzip, sha256sum and kubeconform 0.8.0 on `PATH`, run `bash tests/autoscale.sh` for the scaling matrix or `bash tests/split-chart.sh` for [separate API and worker pods](#split-cloud-workloads). These tests render installs and upgrades and check rejected values. All three suites validate manifests strictly against [checksum-verified local Kubernetes 1.33 and cert-manager schemas](../../tests/chart-schemas/README.md). Missing or changed schemas fail the check; there is no network fallback. This does not exercise a metrics server, scaling decisions, evictions or live rollouts.

## Target prerequisites

Use Kubernetes 1.33+ (native sidecars), Linux amd64 nodes, a dedicated restricted namespace, private DNS, a NetworkPolicy-enforcing CNI and a TCP load balancer. Use a lowercase DNS label for the Helm release name. Build `images.storefront` from the [root Dockerfile](../../Dockerfile) after `BLOOD_CPU=generic bin/senketsu build`, and `images.pgbouncer` from [PgBouncer.Dockerfile](../secure/PgBouncer.Dockerfile) with context `deploy/secure`. Replace the example local tags with trusted registry digests.

| Target | Ingress | Runtime identity |
| --- | --- | --- |
| [aws](values-aws.yaml) | EKS, AWS Load Balancer Controller, NLB IP targets | Set `region` and `identity.roleArn`. Enable IRSA; trust only the cluster OIDC issuer, audience `sts.amazonaws.com`, subject `system:serviceaccount:<namespace>:<release>`. Block pod access to node credentials. The IRSA webhook must honor the skip list for every container except `bridge`. |
| [gcp](values-gcp.yaml) | GKE Standard, external passthrough Network Load Balancer | Set `identity.serviceAccount`. Enable Workload Identity Federation for GKE and metadata-server node pools; grant the exact namespace/release KSA `roles/iam.workloadIdentityUser` on that GSA only. The node selector targets Standard, not Autopilot. |
| [self-hosted](values-self-hosted.yaml) | Existing `LoadBalancer` implementation such as MetalLB | No bridge, worker container, cloud account or cloud annotations. |

In the default shared layout, the runtime ServiceAccount is named after the release. No Kubernetes API token or RBAC grant is requested. On AWS/GCP set `images.bridge` and `bindings.kind` (`ConfigMap` or `Secret`) and `bindings.name`. Create that object separately with **only identifiers**, key `bindings.json`, from the matching Terraform `bindings` output. The bridge alone mounts `/config/bindings.json` read-only. Provision the `ReportsKey` secret version separately; do not put credentials or secret values in Helm values, Terraform outputs or bindings. Scope the runtime cloud identity to the storefront's exact objects, publish/consume operations and secret read. Keep DNS privileges separate.

By default, the storefront and cloud-only `worker` share the pod with PgBouncer, HAProxy and, on cloud targets, the bridge on `127.0.0.1:9410`. The edge startup probe waits for the loopback providers before application containers start. **The entire pod is trusted**: all containers can reach loopback, and GKE metadata identity is pod-wide even without a mounted token. Restrict pod creation, exec, port forwarding, ephemeral containers and admission webhooks. Do not inject untrusted sidecars. The cloud bridge does not replace the data connections below.

## Split cloud workloads

Use [values-aws-split.yaml](values-aws-split.yaml) or [values-gcp-split.yaml](values-gcp-split.yaml) **instead of** the shared target file. With `split.enabled: true`, `<release>-api` and `<release>-worker` each get a Deployment, ServiceAccount, provider ConfigMap and NetworkPolicy. Only the API is selected by the Service. Set `split.api.replicas` and `split.worker.replicas` independently (1–16); counts above one get their own disruption budget and topology spread. Keep top-level `replicas: 1`. Split self-hosting, migrations, autoscaling, shared identity/bindings and signing are rejected.

Build the two [native entries](../isolated/entries.json) for **the selected target** with an identifiers-only bindings JSON file and a fresh output directory. For example, from the repository root after `bin/senketsu setup`:

```sh
target=aws
chart=deploy/chart
out=.senketsu/split-$target
mkdir -p .senketsu
SENKETSU_ENTRY=storefront.api.main bin/senketsu plan > .senketsu/split-catalog.json
bin/senketsu package build .senketsu/split-catalog.json deploy/isolated/topology.json \
  development "$out" --entries deploy/isolated/entries.json "$target" /secure/bindings.json
for role in api worker; do
  jq -e '.provider_bindings' "$out/$role.runtime.json" > "$out/$role-bindings.json"
done
SENKETSU_PROVIDER_IMAGE=senketsu-bridge:local bin/senketsu provider
helm template shop "$chart" -f "$chart/values-$target-split.yaml" --kube-version 1.33.0 \
  --set-string "split.api.image=$(jq -er '.api.image' "$out/images.json")" \
  --set-string "split.worker.image=$(jq -er '.worker.image' "$out/images.json")"
```

This previews local tags; use trusted registry digests for a cluster. The [distroless images](../workloads/Blood.Dockerfile) run `/app/app` directly with their own `/app/runtime.json`. The API mounts the [checkout policy](files/checkout.json) read-only at `/app/examples/storefront/checkout.json`. Only the worker mounts a private memory-backed `/run/senketsu`. Its `SENKETSU_WORKER_CHECK=1` readiness probe runs `/app/app health` and fails on a missing or stale progress tick (over 45 seconds). Readiness does not restart the worker, pause delivery or prove that the queue is draining.

Before any rollout, use a dedicated namespace and prepare the following separately:

- **Data:** follow the [isolated database sequence](../isolated/README.md#network-migration-and-credentials). Install [roles.sql](../isolated/roles.sql) on a new database. Run the one-shot [owner Job](#operator-sequence) using the **shared** target file and standard storefront image, not the split values. Then apply [isolated grants.sql](../isolated/grants.sql) **instead of** the shared grants. `split.api.postgresSecret` and `split.worker.postgresSecret` must each hold `ca.crt`, `client.crt`, `client.key`, with client CN `senketsu_api` and `senketsu_worker` respectively. Restrict PostgreSQL certificate authentication to the intended users and network. Do not grant the old shared login access. The worker has no ingress rule, Redis egress rule, edge proxy or API certificate mounts.
- **Cloud:** bind each KSA only to its own `split.<role>.identity.roleArn` (IRSA) or `split.<role>.identity.serviceAccount` (GKE). Apply the [operation grants](../roles/README.md) to the corresponding cloud principals as narrowly as the provider permits. Each loopback bridge gets just its role from [grants.json](files/grants.json). Use the current bridge; older binaries may ignore the grants. The API can get receipts and read `ReportsKey`; the worker can get/create receipts, publish and pull/ack/retry, not read secrets. A role map does not provision IAM or protect access to cloud metadata.
- **Bindings:** create two distinct external `split.<role>.bindings` objects (`kind: ConfigMap` or `Secret`, plus `name`), each with key `bindings.json` from that role's extracted file. Both must refer to the same physical bucket. Do not give the API topic/subscription bindings or the worker a secret binding. Helm validates references, not external contents, image provenance, certificate subjects, IAM permissions or network enforcement. Roll the affected Deployment after changing external bindings or keys.

`tests/split-chart.sh` checks the packaged chart against the [source grants](../roles/grants.json), [checkout policy](../../examples/storefront/checkout.json) and [SQL identities](../isolated/). This is local render evidence, not live identity or cluster verification.

## Site values and private material

Put environment-specific overrides in a separate file, e.g. `site.yaml` outside this checkout. Replace the sample hostnames, TEST-NET CIDRs, identities, images and resource names. Do not pass arbitrary environment variables or additional annotations.

- `postgres.host` and `redis.host` must resolve in the pod and match the respective server certificate SANs. Set `postgres.cidr` and `redis.cidr` to narrow, reachable external IPv4 ranges. The policy permits TCP 5432 and 6379 respectively and cluster DNS; set `dnsCIDR` for a node-local or custom DNS resolver. Verify CNI behavior after NAT. Cloud runtimes additionally allow outbound HTTPS and, on GKE, metadata. Limit HTTPS to the required provider endpoints using a separate egress firewall. NetworkPolicies are additive.
- Follow the [secure profile](../secure/README.md) for a clean PostgreSQL `orders` database (`hostssl cert`, role = client CN), and a dedicated TLS-only, client-certificate-required Redis with restricted ACLs. PgBouncer verifies the PostgreSQL server name and chain; HAProxy verifies the Redis name and chain and sends SNI. These are **not** drop-in RDS, Cloud SQL, ElastiCache or Memorystore authentication adapters.
- **Self-hosted only:** `receipts.claimName` must reference a dedicated private PVC writable by UID/GID 65532. Prefer encrypted `ReadWriteOncePod` storage with backups. Only the storefront mounts `/data`. The claim is not deleted by Helm. This mode requires one replica and `Recreate` updates.
- **Shared cloud only:** use fixed `replicas` (1–16, default 1) or [CPU autoscaling](#cloud-autoscaling). Each pod runs an API, scheduler and worker against shared infrastructure. Run migrations first and ensure overlapping versions use compatible payloads, grants and schedules.
- Pre-create distinct namespace Secrets from a trusted PKI via a secret manager. Use separate trust domains for callers, PostgreSQL and Redis clients. Keep all CA signing keys elsewhere.

| Value | Required PEM keys | Mounted by |
| --- | --- | --- |
| `postgres.runtimeSecret` | `ca.crt`, `client.crt` (CN `senketsu_app`), `client.key` | Runtime PgBouncer |
| `postgres.ownerSecret` | `ca.crt`, `client.crt` (CN `senketsu_owner`), `client.key` | Migration PgBouncer only |
| `tls.edgeSecret` | `callers.crt`, `redis-ca.crt`, `cache.pem` (Redis client chain and key); also `ingress.pem` (server chain and key) in offline mode | HAProxy |
| `tls.secretName` | `tls.crt`, `tls.key` managed by cert-manager in public mode only | HAProxy |

## Cloud autoscaling

Scaling is **off by default**. For an AWS or GCP runtime with the Kubernetes resource metrics API (`metrics.k8s.io`, e.g. Metrics Server), preview the opt-in settings:

```sh
helm template shop deploy/chart -f deploy/chart/values-aws.yaml --kube-version 1.33.0 \
  --set autoscaling.enabled=true,autoscaling.minReplicas=2,autoscaling.maxReplicas=8
```

Leave `replicas` at 1. The chart rejects a conflicting fixed count, self-hosted scaling and scaling the migration Job. It omits `Deployment.spec.replicas` so subsequent Helm upgrades do not reset the HPA's desired count. The `autoscaling/v2` HPA targets the **whole pod**, not the worker independently. Choose integers `2 ≤ minReplicas ≤ maxReplicas ≤ 16`. On installation or when switching from fixed counts, the Deployment may temporarily run at one replica until the controller reconciles. Plan that transition and check HPA conditions and ready replicas before admitting traffic or draining nodes.

`autoscaling.targetCPUUtilizationPercentage` (1–100, default 70) targets average pod CPU utilization relative to requests, not a CPU limit or queue depth. Set `autoscaling.cpuRequestMillicores` per container (1–8000 each). The [example requests](values.yaml) total 600m across `storefront`, `worker` and the three native sidecars. Tune them against measured load. Check that every running container reports CPU and has a request, and alert on missing metrics and queue lag: a blocked worker may use little CPU.

Cloud rolling updates allow one surge pod and zero planned unavailable replicas, with five seconds of readiness before counting a replacement as available. Fixed counts above one and autoscaled deployments use a soft spread across nodes and a `policy/v1` disruption budget allowing one unavailable pod for voluntary evictions. The budget does **not** constrain HPA scale-down, updates or node failure. The HPA stabilizes scale-down recommendations for five minutes and limits normal scale-in to one pod per minute. Budget node capacity and database connections for the maximum, surge and draining pods. These controls do not guarantee availability.

## TLS and renewal

Set `tls.host` to the externally routed DNS name. Keep **TCP passthrough** on both ports. Port 80 redirects GET/HEAD to the configured HTTPS host, rejects writes and never reaches Blood. Clients must start with HTTPS; never send tokens to port 80. On 443 HAProxy always requires a certificate from `callers.crt`, strips forwarding, Senketsu and trace headers, and denies developer routes. A public server certificate changes **only server trust**, not caller authentication. Any accepted caller can use public routes; this is not tenant authorization. Cloud `/reports` also requires the bearer token.

Leave `tls.clusterIssuer` empty for the offline `ingress.pem` default. For public issuance, install a supported cert-manager with v1 CRDs supporting `renewBeforePercentage` and a ready **DNS-01 ClusterIssuer**. No HTTP challenge path or unauthenticated app ingress is needed. Use an existing issuer, or adapt **one** of these administrator-owned example files (not installed by Helm):

- **EKS or self-hosted Kubernetes with OIDC federation:** [Route 53 staging and production](examples/route53.yaml). Configure IAM federation with the Kubernetes issuer and a dedicated `acme-dns` KSA in cert-manager's cluster-resource namespace. Trust its exact subject and `sts.amazonaws.com` audience. Allow the controller to `create` `serviceaccounts/token` only for that KSA. Limit the solver role to [the required Route 53 changes](https://cert-manager.io/docs/configuration/acme/dns01/route53/) on the selected zone and challenge TXT name. Self-hosted deployments without this federation can use their own existing DNS-01 issuer or stay offline.
- **GKE:** [Cloud DNS staging and production](examples/cloud-dns.yaml). Bind the cert-manager controller KSA via [Workload Identity](https://cert-manager.io/docs/configuration/acme/dns01/google/) to a separate DNS solver GSA with narrowly scoped zone permissions, not the storefront identity.

Replace the email, host selector, zone and account/project identifiers. Restrict who may request certificates from these cluster-wide issuers. Start with `tls.clusterIssuer: letsencrypt-staging` (untrusted test chain); after verifying issuance, switch to `letsencrypt-production` and a fresh `tls.secretName`. Route public DNS to the load balancer. Monitor `Certificate` Ready, renewal and expiry. cert-manager rotates the private key and renews with 33% of the lifetime remaining. The projected Secret is mounted without `subPath`. After kubelet updates the files, two failed 20-second checksum probes restart **HAProxy only**, briefly interrupting ingress and Redis connections. Invalid material fails closed. There is no automatic downgrade: to switch back, supply the offline PEM and clear `tls.clusterIssuer`. Roll the workload explicitly after PostgreSQL key, bindings or application secret changes.

## Operator sequence

Review rendered manifests first. In a maintenance window, bootstrap a **new** database as described in [bootstrap.sql](../secure/bootstrap.sql). Use a separate release for the one-shot owner Job, not a runtime upgrade. This example uses the shared layout; for [split deployments](#split-cloud-workloads), use the separate roles, grants and runtime values above. For example, with the prepared namespace `shop`:

```sh
values=(-f "$chart/values-$target.yaml" -f /secure/site.yaml)
helm install shop-migrate "$chart" -n shop "${values[@]}" --set migration.enabled=true,autoscaling.enabled=false --wait --wait-for-jobs
helm uninstall shop-migrate -n shop
```

The Job has a separate pod, unannotated ServiceAccount and owner-only PgBouncer; its native sidecar stops when `migrate` exits. Inspect and remove a failed Job before retrying. As the database owner, apply [grants.sql](../secure/grants.sql) in `orders` after migrations. Then run `helm upgrade --install shop "$chart" -n shop "${values[@]}" --wait`. Verify `/readyz` via HTTPS using the correct server trust and a valid caller certificate, and verify that anonymous calls fail. Back up the database and receipts together. Do not run overlapping migrations.
