# Plan infrastructure from a Blood catalog

For the application runtime, start with [the three deployment targets](targets.md), [automatic HTTPS](acme/README.md) or [Kubernetes](chart/README.md). This page describes the separate `aws/` and `gcp/` Terraform/OpenTofu roots. Both read the same JSON snapshot through `catalog/`. The CLI does not run an apply or change DNS.

Self-hosting uses PostgreSQL delivery and file objects. Cloud deployments explicitly select a target and load the matching `bindings` output into the [provider bridge](../providers/bridge/README.md). Creating resources alone does not switch adapters. The default runtime requires separately configured PostgreSQL and Redis with certificate authentication. [Managed data mode](managed/README.md) supports compatible SCRAM and Redis AUTH endpoints in Compose. The optional managed data resources below are not drop-in runtime bindings.

## Preview without cloud access

From the repository root, capture the compiled application's plan. Keep catalog snapshots free of secret values. The smaller `deploy/fixture.json` is for Terraform tests, not a storefront binding map.

```sh
bin/senketsu plan > deploy/catalog.json
jq '{prefix: "shop-dev", catalog: .}' deploy/catalog.json > deploy/catalog/preview.tfvars.json
terraform -chdir=deploy/catalog init -backend=false -input=false
terraform -chdir=deploy/catalog plan -input=false -var-file=preview.tfvars.json
```

This shared module has no providers or managed resources. It checks ownership, references, permissions and names and previews identifiers and UTC cron metadata. `fixture.json` shows the expected `{app, services, resources, uses}` shape. Only subscription (exact topic name) and cron (five fields, not a full syntax check) use `detail`.

**Upgrade:** owners, routes and call edges no longer imply cloud permissions. Supply `Catalog.uses` with explicit `{service, kind, name, action}` declarations. An omitted or empty list generates **no** grants. Rebuild old catalogs and review the [policy diff](../policy/README.md) before applying changes. This model validates declarations; it does not infer uses from arbitrary Blood code.

Use a stable, unique app/environment `prefix` beginning with a lowercase letter and containing lowercase letters, digits and single hyphens. Cloud names are `prefix-kind-name` (`prefix-dlq-name` for dead letters). Resource names accept alphanumerics separated by single `.`, `_` or `-`. Case and separators normalize to lowercase and hyphens; collisions within a kind fail. Full names must fit 63 characters, 40 for caches. The module rejects common reserved names; the provider still checks availability, including globally unique bucket names.

Subscription names do not contain periods. When a name occurs on multiple topics, use `topic.subscription` as the logical grant and binding key. The generated queue and DLQ include both normalized components separated by `--`, for example `shop-dev-subscription-orders-paid--notify`. The ordinary length and collision checks still apply. A unique name retains its previous identifiers. **Adding the first namesake or removing the last one changes addresses and physical names**: review replacements, drain or explicitly migrate existing queues and update bindings and grants before applying any provider plan. No migration or apply is automatic. The local PostgreSQL broker already stores the two components separately and needs no identity migration.

## What the cloud roots declare

| Catalog kind | AWS | Google Cloud |
| --- | --- | --- |
| `bucket` | S3, ACLs disabled, all four public access blocks, SSE-S3 | Cloud Storage, uniform access, public access prevention, default Google-managed encryption |
| `topic` / `subscription` | SNS with AWS-managed key → encrypted SQS queue and consumer DLQ | Pub/Sub pull subscription, dead-letter topic and durable DLQ subscription, narrowly scoped service-agent grants |
| `secret` | Secrets Manager container | Secret Manager container |
| `database` (opt-in) | Private encrypted RDS PostgreSQL 16, RDS-managed admin password | Private Cloud SQL PostgreSQL 16, TLS required |
| `cache` (opt-in) | ElastiCache Redis OSS 7.1, TLS and existing user group | Memorystore for Redis Cluster, Private Service Connect, TLS and IAM |
| `config` / `cron` | External config names / UTC plan only | External config names / UTC plan only |

There are no secret versions, scheduled invocations or application principals. `bindings` contains resource identifiers and endpoints, `external` lists unprovisioned data/config names and `cron_plan` lists schedules. `service_policies` (AWS JSON) and `service_bindings` (Google resource/role or permission pairs) are **outputs, not grants**. Review each workload's required union before assigning identities. No project-wide roles, database users, cache logins, DLQ operators or cross-account access are inferred. AWS dead letters cover consumer failures, not SNS delivery failures; Google forwarding is best effort.

On AWS, `list` is separate from `read`: without `s3:ListBucket` S3 can return 403 instead of 404 for a missing receipt. On Google, bucket bindings have `role = null` and the exact `permissions` for an operator-managed custom role. `write` maps to create, not delete: overwriting an existing Cloud Storage object also requires explicit `delete`. The storefront uses create-only writes.

Both roots require `catalog_path` (e.g. `../catalog.json`, relative to the root module directory) and `prefix`. AWS uses the provider's region configuration, e.g. `AWS_REGION`. Google also requires `project_id` and `region`, enabled APIs, permission to read the project number and an existing Pub/Sub service agent for subscriptions.

Managed stores are **off by default**. Each non-null setting below opts in every resource of that kind, one database instance (database `blood`) or cache per declaration. These are development sizes, not HA/production defaults.

- AWS `postgres`: `{ private_subnet_group = "db-private", security_group_ids = ["sg-12345678"] }`. Use an existing private RDS subnet group.
- AWS `redis`: `{ private_subnet_group = "cache-private", security_group_ids = ["sg-abcdef12"], user_groups = { recent = "orders-users" } }`. Use an existing private ElastiCache subnet group and authenticated, least-privilege user groups keyed by logical cache name. Disable anonymous/default access there.
- Google `postgres_network` and `redis_network`: independently supply `projects/PROJECT/global/networks/NETWORK`. Cloud SQL needs private services access; Redis needs a regional service connection policy for `gcp-memorystore-redis`.

These settings validate identifiers, not network isolation. Verify private routes, restrictive security groups/firewalls, regional SKU availability and backups separately. Use protected remote state and review replacement/deletion plans, especially after catalog removals or prefix changes. Cloud plans require credentials and may contact APIs. Applying either root would incur charges **even with managed stores off**.

## Verification

Tested with Terraform 1.12.2. Provider initialization downloads signed plugins unless a mirror is configured. After initialization, validation and the mock-only plan tests require no cloud account.

```sh
set -eu
terraform fmt -check -recursive deploy
for module in catalog aws gcp; do
  terraform -chdir="deploy/$module" init -backend=false -input=false
  terraform -chdir="deploy/$module" validate
done
terraform -chdir=deploy/catalog test
terraform -chdir=deploy/aws test -test-directory=terraform-tests
terraform -chdir=deploy/gcp test -test-directory=terraform-tests
```

OpenTofu 1.13.13 also validated all three modules and ran the shared catalog tests. Use a separate checkout for `tofu init`: it rewrites the Terraform registry lock entries. The cloud mocks are in `terraform-tests/` because plan-time `override_during` is Terraform-specific. These checks do not exercise live APIs, prove account permissions or test SDK/cloud interoperability.
