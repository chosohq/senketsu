# External security profile

This is the shared **reference configuration for staging**. It preserves the Blood service API and delegates network encryption and client authentication to established providers. It does not certify Blood's compiler, implement end-user login or make the sample safe for customer data. The base stack does not apply Terraform or require a cloud account. See [deployment targets](../targets.md) for cloud bindings and the CLI wrapper.

## What trusts what

| Connection | Provider | Identity and policy |
| --- | --- | --- |
| Caller → gateway | HAProxy 3.2 / OpenSSL | TLS 1.2 or newer. Callers must present a certificate signed by the dedicated caller CA. No plaintext listener. The caller still has to validate the gateway DNS name and certificate. |
| Gateway → application | Loopback `9400` in the runtime network namespace | HTTP. The gateway strips forwarded headers, inbound trace context and `X-Senketsu-*`. Development routes are not mounted by the app. |
| Application → PgBouncer | Loopback `6432` only | No database password in Blood. A single allowed local identity, session pooling, no Unix listener. |
| PgBouncer → `postgres.internal:5432` | PgBouncer 1.25.1 / OpenSSL | `verify-full` requires a trusted server certificate and matching DNS identity. The server must require certificate authentication and match the client CN to the database role. No SCRAM exchange in Blood. |
| Application → Redis provider | Loopback `6380` only | RESP. Persistent connections carry neither Redis passwords nor TLS state in Blood. |
| HAProxy → `redis.internal:6379` | OpenSSL | Verified CA, DNS name and SNI; Redis must require a trusted client certificate and disable its plaintext port. |

**Loopback is the trust boundary.** The gateway, runtime database provider and application share a dedicated network namespace, not host networking. The migration provider and migration job have a different one. No other workloads may join either. PgBouncer uses `auth_type=trust` **only** inside this boundary. An untrusted process with access to it could act as the configured database identity. Do not expose the loopback ports, share the host namespace or run the workload beside untrusted processes. An orchestrator must restrict outbound connections to the intended peers. The SDK checks the URLs, not the integrity of the host.

The gateway publishes `127.0.0.1:8443` on the host by default. Do not terminate TLS in front of the gateway and forward plaintext. To route remotely, use a separately reviewed TCP ingress. Issue certificates from separate trust domains for inbound callers, PostgreSQL clients and Redis clients. Any client accepted by the inbound CA can use the sample's public routes: this is **workload authentication**, not RBAC or tenant isolation.

## Reproduce the verification

From the repository root, on Linux with Docker Compose 2.20.2+ and OpenSSL 3:

```sh
bin/senketsu setup
BLOOD_CPU=generic bin/senketsu build
docker build -t senketsu-storefront .
bash tests/external.sh
```

This creates disposable CAs and certificates in a private temporary directory, a dedicated Docker network, PostgreSQL 17 and Redis 7. It requires no user secrets. It exercises the actual Compose stack, replays migrations, checks the migration checksum, runs the API with a distinct role, verifies the server-side PostgreSQL TLS identity, checks cached data through a second TLS connection, and reads a receipt. It also checks that anonymous calls, calls with an unrelated certificate issuer and access to the developer catalog fail. It removes the disposable topology on exit. The test-only CA generation is **not** a PKI deployment recipe.

## Staging prerequisites

Use a clean database deployment, a private cache and an existing Docker network with DNS for `postgres.internal` and `redis.internal`. The included PostgreSQL SQL files assume PostgreSQL 17, database `orders` and a non-superuser owner. Do not use the bootstrap on an existing application database.

1. Have an operator create the two roles and database with [bootstrap.sql](bootstrap.sql) using `psql -X -v ON_ERROR_STOP=1`. Require PostgreSQL `hostssl` `cert` authentication for these roles; reject other TCP authentication for them. Enable TLS and configure client CA trust on both database servers. The Redis server should trust only certificates for this workload. Use an isolated Redis instance with a restricted default ACL; Redis mTLS alone is not per-command authorization.
2. Provide a directory **outside the checkout** via `SENKETSU_PKI`, and set `SENKETSU_NETWORK` to the private network name. `SENKETSU_IMAGE` selects a previously built storefront image. Set `SENKETSU_HTTPS_PORT` to change the host port. The Compose file sends only the relevant directory to each provider. It never mounts any key into the application or migration container.

| Directory | Required PEM files | Container UID |
| --- | --- | --- |
| `edge/` | `ingress.pem` (server chain and key), `callers.crt` (caller CA), `cache.pem` (Redis client chain and key), `redis-ca.crt` | 65531 |
| `runtime/` | `client.crt` (CN `senketsu_app`), `client.key`, `ca.crt` (Postgres server CA) | 65532 |
| `owner/` | `client.crt` (CN `senketsu_owner`), `client.key`, `ca.crt` | 65532 |

Use a secret mount, restrict keys to the indicated UID, keep the issuing CA private keys elsewhere and monitor expiry. Do not use a shared parent directory as a provider mount. To rotate private material, replace it through the secret manager and recreate the affected providers and all containers sharing their network namespace. Verify readiness and drain old traffic. [Automatic Let's Encrypt renewal](../acme/README.md) covers the public server certificate only, not these private certificates.

3. In a maintenance window, start only the migration provider, run the one-off migration and remove that provider. Use a fixed Compose project name per environment. If the job fails, remove the migration provider before investigating.

```sh
cd deploy/secure
docker compose build postgres-provider
docker compose --profile migrate up -d --wait migration-provider
docker compose --profile migrate run --no-deps --rm migrate
docker compose --profile migrate rm -sf migration-provider
```

4. As the database owner, run [grants.sql](grants.sql) **in `orders`**, including after an upgrade that introduces the durable scheduler. The application needs no DDL, migration history or subscription-registration rights. It can advance the cron cursor, but cannot register or rename jobs. Start the runtime with `docker compose up -d --wait storefront`. Check `/readyz` through HTTPS using the gateway name and a valid client certificate. `docker compose down` stops the stack without removing its receipt volume. Back up and restore the volume together with the database.

## SDK contract

`SENKETSU_SECURITY_PROFILE` defaults to `local`. The only other supported value is `external`. In that profile `senketsu.configure` rejects developer mode, SQL controls and all-interface HTTP binding. PostgreSQL and Redis URL bindings must match the passwordless loopback forms in [compose.yaml](compose.yaml); real upstream addresses, passwords and Blood TLS options are refused. The storefront also checks PostgreSQL session evidence, role and table access, and Redis reachability before serving.

For a different app, use `Catalog.resolve` for service calls, with an explicitly provisioned loopback HTTP egress provider for each destination. Neither the data providers nor the cloud bridge proxy arbitrary service calls. `Catalog.client` is a lower-level direct-origin helper, **not** a managed connection. The profile cannot police an arbitrary direct HTTP client, third-party library, OTLP exporter or raw `pg`/`redis` connection. Do not enable those paths for production without a transport review.

Provide `senketsu.OpenSsl` at your Blood root, enable `allow_ffi: true` on the SDK dependency, and use `bucket.profiled()` for storage. OpenSSL's EVP SHA-256 protects the external file format; local BLAKE3 storage remains separate. Digests detect corruption, not malicious replacement. Do not switch profiles expecting data to migrate automatically. PostgreSQL computes migration SHA-256 on the server.

The [Blood bindings](../../sdk/security/openssl.blood) call libcrypto 3 directly. `senketsu.secure_digest` returns lowercase SHA-256 hex or fails with `SecurityError.Digest`. `senketsu.secure_equal` hashes the full byte sequences of a redacted secret and a candidate, including embedded zeroes. It compares two 32-byte digests with `CRYPTO_memcmp`, clears both temporary buffers with `OPENSSL_cleanse` and returns false on provider failure. This is not a password storage mechanism. The fixed-length comparison does not hide the input lengths or erase the caller's strings.

## Further reading

- [PgBouncer server TLS and authentication](https://www.pgbouncer.org/config.html#server_tls_sslmode)
- [PostgreSQL certificate authentication](https://www.postgresql.org/docs/current/auth-cert.html)
- [Redis TLS and client authentication](https://redis.io/docs/latest/operate/oss_and_stack/management/security/encryption/)
- [HAProxy 3.2 configuration](https://docs.haproxy.org/3.2/configuration.html)
- [Senketsu release gates](../../docs/release.md)
