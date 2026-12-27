# Managed database and cache connections

This **opt-in Compose overlay** replaces only the upstream data connections of the [external profile](../secure/README.md). It is a staging recipe for synthetic data, not a cloud deployment or a Helm option. PostgreSQL 16 and Redis 7 were exercised locally with TLS and authentication. **No live AWS or Google Cloud endpoint has been verified.** Validate the specific instance, DNS, CA, authentication method and grants before adopting the recipe.

Blood still uses passwordless `127.0.0.1:6432/orders` and `127.0.0.1:6380/0`. PgBouncer runs as one local identity per network namespace, uses session pooling and requires `verify-full` TLS upstream. The migration namespace has the owner identity; the runtime namespace does not. HAProxy retains the existing mTLS ingress, without its Redis listener. Envoy takes over that loopback listener and opens authenticated RESP3 connections using TLS 1.2+ with CA and subject alternative name (SAN) verification. Neither provider publishes a port. Treat all processes in a namespace as trusted; they can exercise that namespace's permissions. Do not share it, join host networking or expose provider ports. Restrict egress to trusted upstreams, DNS and the required cloud APIs.

## Eligible private endpoints

| Provider | Requirements |
| --- | --- |
| [RDS for PostgreSQL](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/PostgreSQL.Concepts.General.SSL.html) | Use the instance DNS endpoint without `:5432`, the applicable RDS CA bundle, `rds.force_ssl=1` and [SCRAM-only password authentication](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/PostgreSQL_Password_Encryption_configuration.html). Review all existing roles before changing an instance-wide parameter. |
| [Cloud SQL for PostgreSQL](https://docs.cloud.google.com/sql/docs/postgres/authorize-ssl) | Require encrypted connections. Use a certified DNS name resolving to the private endpoint, e.g. shared CA mode `GOOGLE_MANAGED_CAS_CA` with its CA bundle and private DNS. A private IP alone or an instance certificate without a matching DNS SAN is not sufficient. Use direct SQL logins, not IAM users or a Cloud SQL Auth Proxy. Check `system_user` below; endpoints reporting `md5` are **not supported**. |
| [ElastiCache Redis OSS](https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/Clusters.RBAC.html) | `SENKETSU_REDIS_MODE=acl` (default). Single writable primary DNS endpoint, cluster mode disabled, TLS required on 6379, trusted issuing CA bundle. Use password RBAC with user name `senketsu_app`, access string `on ~senketsu:sessions:orders:* -@all +get +set` and a disabled `default` user. Do not allow anonymous access or attach other workloads' users. |
| [Memorystore for Redis](https://docs.cloud.google.com/memorystore/docs/redis/manage-in-transit-encryption) | `SENKETSU_REDIS_MODE=memorystore`. Only non-cluster instances supporting RESP3 `HELLO 3 AUTH default …`, [AUTH enabled](https://docs.cloud.google.com/memorystore/docs/redis/about-redis-auth), TLS on 6378 and a server certificate with a SAN for the private IPv4 address. Use that IP and the instance's active CA bundle. Check the SAN before use; no fallback if it is absent. This is an instance-wide password, **not** per-user ACLs. Dedicate the instance and its network access to this workload. |

There is no IAM token refresh, Redis Cluster routing, replica selection or failover guarantee. In particular the Terraform `google_redis_cluster` IAM configuration is **not** a compatible endpoint. A Terraform `blood` database is not the application's `orders` database. The bridge's resource map does not configure either connection or carry passwords. [Envoy's Redis filter](https://www.envoyproxy.io/docs/envoy/v1.40.1/intro/arch_overview/other_protocols/redis) is not a transparent proxy for all commands. The ACL above is for the storefront only. Reserve `senketsu:sessions:orders:ready` as a missing key; the provider checks an actual upstream GET, not the proxy's local PONG.

## Preparation

Follow [the build and target instructions](../targets.md) for Linux Docker Compose 2.24.4+, the storefront, PgBouncer, private network, ingress and any cloud bridge. Do not use the base database bootstrap or client certificates in this mode. Keep the default mTLS profile for deployments that require client certificates on data connections.

Set the following **nonsecret** values, substituting the actual private endpoints:

```sh
export SENKETSU_DATA_MODE=managed
export SENKETSU_PG_HOST=database.example.test
export SENKETSU_REDIS_HOST=primary.cache.example.test
export SENKETSU_REDIS_MODE=acl
export SENKETSU_PKI=/secure/shop
export SENKETSU_NETWORK=shop-private
```

Use a protected secret store to deliver the following files outside the checkout. Compose file secrets are read-only bind mounts, not an encrypted vault. Restrict parent directories and set ownership on the **host** so only the specified UID reads each file (e.g. `0400`). Give the ingress UID directory traversal on `edge/`. Mount no other files there.

| Path below `SENKETSU_PKI` | Container UID | Contents |
| --- | --- | --- |
| `edge/ingress.pem`, `edge/callers.crt` | 65531 | Gateway chain and private key, dedicated caller CA as in the base profile |
| `postgres/ca.crt` | 65532 | PostgreSQL server trust bundle, PEM |
| `postgres/owner.password` | 65532 | `senketsu_owner` password, migration only |
| `postgres/app.password` | 65532 | Independent `senketsu_app` database password, runtime only |
| `cache/ca.crt` | 65533 | Redis server trust bundle, PEM |
| `cache/password` | 65533 | Independent ACL password, or the service-generated 36-character lowercase UUID for Memorystore |

Use independent random 32-byte secrets encoded as **64 lowercase hexadecimal characters**, except the service-generated UUID. Password files contain only those bytes: no quotes, spaces or final newline. Do not place passwords in environment variables, URIs, CLI arguments, SQL literals, Terraform variables, log output or the image. PgBouncer's single-entry password file exists only in its private tmpfs during execution. Envoy reads the password file directly. Apply normal host protections for memory, dumps, swap and Docker administration.

## Bootstrap and run

1. On a **new** PostgreSQL 16+ instance, use a separate authorized operator with `CREATEROLE` and `CREATEDB`. Use a verified TLS `psql` connection to an existing maintenance database. Run [bootstrap.sql](bootstrap.sql) once. The script temporarily permits the operator to `SET ROLE` to the database owner. If interrupted, inspect partial state and revoke that grant before proceeding. Set both passwords through `psql`'s hidden prompts using the matching secret values:

   ```text
   \i deploy/managed/bootstrap.sql
   \connect postgres
   SET password_encryption = 'scram-sha-256';
   \password senketsu_owner
   \password senketsu_app
   ```

2. Check **each** login directly using a PostgreSQL 16+ client and the verified CA file available to the authorized operator. Repeat with `-U senketsu_app`. Require `t` and `scram-sha-256:<matching role>`. PostgreSQL can report the HBA method `md5` even for a SCRAM-stored password. The provider health check and Blood reject that evidence rather than assuming SCRAM.

   ```sh
   psql -X -W -U senketsu_owner \
     "host=$SENKETSU_PG_HOST dbname=orders sslmode=verify-full sslrootcert=$SENKETSU_PKI/postgres/ca.crt require_auth=scram-sha-256" \
     -c 'SELECT ssl, system_user FROM pg_catalog.pg_stat_ssl WHERE pid = pg_backend_pid()'
   ```

3. In a maintenance window, run `bin/senketsu deploy "$target" migrate` for the selected `self-hosted`, `aws` or `gcp` target. Verify the owner provider has been removed, including after a failure. As `senketsu_owner` in `orders`, run `\i deploy/secure/grants.sql` using `psql -X -v ON_ERROR_STOP=1` with the same verified connection parameters. Withdraw `postgres/owner.password` from the runtime host. Do not grant ownership, DDL or migration-history access to the runtime role.
4. Run `bin/senketsu deploy "$target" up` and `bin/senketsu deploy "$target" status`. Verify the gateway certificate and mTLS caller policy, `/readyz`, checkout and receipt delivery as in [the operator sequence](../targets.md#operator-sequence). `stop` removes the stack, not the upstream resources. Drain and stop before changing data modes or rotating secrets or CAs. Replace files via the secret store, re-create providers and all namespace peers, check readiness and retire superseded credentials and sessions. There is no live secret reload.

The Compose file order is `deploy/secure/compose.yaml`, `deploy/secure/cloud.yaml` (cloud runtime only), `deploy/managed/compose.yaml`, `deploy/managed/worker.yaml` (only with `cloud.yaml`), then optional `deploy/acme/compose.yaml` for public ingress. Keep the same target and inputs for every action.

## Reproduce locally

With the current storefront image built as in [the release guide](../../docs/release.md), run `bash tests/managed.sh`. It uses an internal Docker network without host port publishing, disposable certificates and random test secrets. It runs real Blood migrations, checkout and a direct Redis read, checks both Redis authentication styles and role/ACL isolation, and rejects wrong CAs, names, passwords and mismatched PostgreSQL authentication modes. It checks the synthetic secrets against container metadata, running commands and logs. Cloud runtime wiring is rendered only; the test does not provision infrastructure or exercise cloud IAM.
