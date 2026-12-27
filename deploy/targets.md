# Deploying the storefront

These are staging recipes for synthetic data. Use **one target per deployment**. You can run all three independently; they do not replicate data or fail over to each other. The default is private HTTPS. Neither the CLI nor Helm creates a cloud account, provisions a cluster, applies Terraform or configures authoritative DNS.

| Target | Receipt storage | Delivery after the SQL commit | Reports token |
| --- | --- | --- | --- |
| `self-hosted` | Private volume, OpenSSL-backed file format | In-process PostgreSQL consumer | Optional in the app; base Compose and chart rely on mTLS |
| `aws` | Amazon S3 | Blood worker → SNS → SQS → Blood worker | Secrets Manager `AWSCURRENT` |
| `gcp` | Cloud Storage | Blood worker → Pub/Sub topic → pull subscription → Blood worker | Secret Manager `latest` |

**Common requirements:** isolated Linux amd64 workloads, private PostgreSQL 17 and Redis 7 with verified server certificates and mandatory client certificates, and a dedicated private CA for ingress callers. The [secure profile](secure/README.md#staging-prerequisites) describes the roles, keys, trust stores and Redis ACL. The optional RDS, Cloud SQL, ElastiCache and Memorystore plans are not drop-in replacements. Do not disable verification to make them connect.

Use [the Helm chart](chart/README.md) for EKS with IRSA, GKE Standard with Workload Identity, or self-hosted Kubernetes. It includes a separate migration Job, TCP ingress, and optional cert-manager DNS-01 renewal. The rest of this guide uses **Docker Compose 2.24.4+** on a dedicated host. Choose one orchestrator per environment, not both.

## Build and preview

From the repository root after installing the [build prerequisites](../README.md#run-a-service):

```sh
bin/senketsu setup
BLOOD_CPU=generic bin/senketsu build
docker build -t senketsu-storefront .
docker build -t senketsu-postgres-provider -f deploy/secure/PgBouncer.Dockerfile deploy/secure
target=self-hosted
bin/senketsu deploy "$target" plan
```

For `target=aws` or `target=gcp`, also run `bin/senketsu provider` with Go 1.26+. The output is a separate nonroot image, `senketsu-provider`. Set `SENKETSU_IMAGE` and `SENKETSU_PROVIDER_IMAGE` to select prebuilt images. Pin reviewed images by digest when distributing builds. `plan` renders the Compose services and port mappings; it is not a check of the infrastructure, credentials or files.

## Cloud only

1. Use a dedicated staging account or project. Review the [Terraform roots](README.md) against `bin/senketsu plan`, not the mock fixture. Have an authorized operator provision equivalent resources and IAM. Applying a plan can incur costs. Keep the database and cache options off for this stack.
2. Give the workload access to the specific bucket, topic, subscription and secret. See [AWS permissions](../providers/bridge/awsprovider/README.md) and [Google permissions](../providers/bridge/gcpprovider/README.md). The API and worker share one trusted workload and the union of necessary permissions, **not** separate service identities. Use a dedicated EC2 instance profile with IMDSv2 reachable from the bridge, or a dedicated Compute Engine service account with metadata ADC and the cloud-platform scope. Keep other tenants off the host; any process with metadata access may use the host identity. Prefer the Kubernetes workload identity options in shared environments.
3. Set a nonempty, high-entropy, single-line UTF-8 bearer token as the active version of `ReportsKey` using the provider's secret manager. This is an application secret, not a cloud access key. Never include it in Terraform, a binding map or a shell command. Cloud startup requires the provider read to succeed and never substitutes a local variable. Restart the API after rotating the value.
4. Export **only** the matching `bindings` output from an already provisioned, correctly selected Terraform state. On AWS export `AWS_REGION` for the same region. Example with an operator-owned directory outside this checkout:

```sh
umask 077
export SENKETSU_BINDINGS=/secure/shop/bindings.json
terraform -chdir="deploy/$target" output -json bindings > "$SENKETSU_BINDINGS"
```

Make the file readable by bridge UID 65532 in Compose, without making it writable by the runtime. Check `bucket.invoices`, `topic["order-placed"]`, `subscription["issue-receipt"]` and `secret.ReportsKey`. These are identifiers, **never** credentials. The [bridge](../providers/bridge/README.md) ignores database, cache and dead-letter outputs. Use an isolated private network with DNS and outbound access to the required SDK and identity endpoints. Do not publish provider ports.

## Operator sequence

1. Create an exclusive Compose project and network per environment. Give only this stack and its trusted backends access. Set `SENKETSU_NETWORK` to the existing network name, `SENKETSU_PKI` to an absolute directory outside the checkout, and optionally `SENKETSU_PROJECT` (default `senketsu-$target`). Configure DNS for `postgres.internal` and `redis.internal`. Use [the required PEM layout](secure/README.md#staging-prerequisites). The edge publishes `127.0.0.1:8443` unless `SENKETSU_HTTPS_PORT` changes the port.
2. Bootstrap a **new** database once with [bootstrap.sql](secure/bootstrap.sql) as an administrator. Run `bin/senketsu deploy "$target" migrate` in a maintenance window. This starts only the owner PgBouncer and one-shot migration, then removes that provider. Never run concurrent migrations. Inspect for a leftover owner container after a host failure.
3. As the database owner, apply [grants.sql](secure/grants.sql) **in `orders`**. Do not grant application DDL. If public TLS is needed, configure [Let's Encrypt](acme/README.md) before starting; otherwise leave `SENKETSU_ACME_MODE=off`.
4. Run `bin/senketsu deploy "$target" up` then `bin/senketsu deploy "$target" status`. Use the same exported settings for every command. A successful Compose wait is not evidence of public issuance or cloud delivery. Verify the HTTPS chain and `/readyz` with a trusted caller certificate. Confirm anonymous calls fail, create a synthetic order and retrieve `/receipts/{id}`. On cloud targets also verify `/reports` rejects an absent token. Inspect both the SQL outbox and remote subscription for backlog.
5. To stop, drain traffic and run `bin/senketsu deploy "$target" stop`. This removes containers, including orphans **in that dedicated project**, not named volumes, external networks or cloud resources. Retain previous images, backed-up state and compatible migrations for rollback. Take down the old stack before switching targets or disabling public ingress. There is no automatic data conversion.

## Delivery and recovery

The checkout transaction inserts the order and a PostgreSQL delivery together. On a cloud target the [worker](../examples/storefront/cloud.blood) claims that delivery and acknowledges it only after publish succeeds. A crash between those operations can publish twice. The subscription handler creates `<order-id>.json` only if absent, compares bytes on conflict and acknowledges only a successful or identical write. A conflicting receipt is not overwritten. Configure and monitor dead letters; PostgreSQL publish failures and provider consumer failures have **different** retry and replay queues. See [SQL delivery](../sdk/broker/README.md) and [cloud delivery](../sdk/cloud/README.md).

This example uses one API, one in-process scheduler and, on cloud targets, one worker. The worker polls one delivery per iteration with a 500 ms idle delay. There is no distributed scheduler, autoscaling, cross-region failover or exactly-once guarantee. `/readyz` checks PostgreSQL and Redis, not worker progress. Alert on failed sends, oldest pending delivery, queue lag, missing receipts, certificate expiry and restart loops. Rehearse backup/restore of database, receipts and relevant queue state together before any production review. See [release gates](../docs/release.md#production-gates).
