# Storefront recovery and staging checks

These checks exercise the [storefront](../targets.md) with synthetic orders. They do not provision infrastructure, configure DNS, request certificates or establish [production readiness](../../docs/release.md#production-gates).

## Local CI

Run from the repository root with Bash, Python 3.10+ (standard library), OpenSSL 3 and the [ordinary build prerequisites](../../README.md#verify). Neither test needs a staging profile, cloud SDK or account.

```sh
bash tests/staging.sh
bin/senketsu setup
BLOOD_CPU=generic bin/senketsu build
docker build -t senketsu-storefront .
bash tests/recovery.sh
```

`tests/staging.sh` runs the operator command against a loopback TLS fixture with temporary CAs. It covers all three target contracts, refusal before connecting, certificate and identity failures, anonymous access, redirects, hidden developer routes, cloud reports authentication, ambiguous writes and changed receipts. It does not test cloud services.

`tests/recovery.sh [candidate-image [previous-image]]` needs local Linux Docker with a host-reachable internal bridge, PostgreSQL 17 and Redis 7 images (`postgres:17-alpine`, `redis:7-alpine`), curl, jq and GNU coreutils. The storefront images must already be local. No container publishes a port. Use only trusted images and a disposable Docker host. The script uses random names, a temporary directory and synthetic database credentials. It removes its containers, volumes, network, temporary tags and backup files on exit.

1. Start the previous image, create an order, check delivery, drain and upgrade. Take Redis down. Check readiness fails, liveness and SQL reads still work, then restart Redis and verify a cold cache repopulates.
2. Remount receipts read-only. Confirm a second order commits but its delivery enters retry. Drain writes, take a custom-format `pg_dump` and archive the receipt volume. Remove both source stores and the cache.
3. Check the archive hashes. Restore into a new empty database and volume. Compare object hashes and confirm the pending delivery survives, retries and clears. Replay just that delivery from the dump to simulate an acknowledgment loss. Roll back, check that the original object bytes including metadata did not change and create a new order.
4. Upgrade again, create another order and restart the container. Four concurrent clients check **every** response status and JSON value for all orders, their receipts and the descending list. The run reports elapsed time, rate and worst observed latency. `SENKETSU_SOAK_SECONDS` sets the read phase to 1–300 seconds (default 10). This includes client overhead; it is not an SLO or capacity measurement.

By default the previous image is built locally from the candidate with a lower checkout limit; the test proves the policy changes in both directions, not compatibility between different binaries. Supply two distinct reviewed images to check actual release compatibility. This is the **local** database and object format with one stopped writer, not an online backup, cross-region failover, managed queue restore or a rollback of schema changes. Do not run the drill against deployed state.

## Operator-only staging smoke

**Not a CI deployment step.** One successful invocation writes one real synthetic order to an existing staging environment. It can trigger paid provider operations. Obtain approval for the exact target, host, caller and write before proceeding. Never use production or customer data. Check the environment mapping and retention policy independently: the API does not attest which provider backs a host.

Have the operator prepare a protected absolute directory **outside the checkout**, one per target. The CLI accepts `self-hosted`, `aws` or `gcp`. Keep private material out of command arguments and logs.

| File | Required contents |
| --- | --- |
| `approval.json` | The exact target, HTTPS origin and approved caller leaf SHA-256 fingerprint. No extra fields. |
| `server-ca.crt` | PEM trust anchors for the ingress server, not a verification bypass. |
| `callers.crt` | Dedicated caller trust anchors, not CA private keys. |
| `caller.crt`, `caller.key` | PEM caller certificate chain, leaf first, and its matching unencrypted key in an owner-only regular file. |

Example approval (placeholder values only):

```json
{
  "target": "self-hosted",
  "origin": "https://orders.staging.example.test:8443",
  "caller_sha256": "replace-with-the-approved-64-lowercase-hex-digits"
}
```

Compare the independently approved fingerprint with `openssl x509 -in caller.crt -outform DER | sha256sum`. Protect the approval and trust files against modification; the file guards against using the wrong profile, not a malicious operator. Supply the same origin on the command line, including any explicit port. Only lowercase DNS names (or `localhost` for the fixture) are accepted. No credentials, path, trailing slash, query, wildcard or fragment.

```sh
deploy/operations/staging --authorize-write self-hosted https://orders.staging.example.test:8443 /secure/stage/self-hosted
```

Without the flag and an exact matching profile the command does not connect. It ignores HTTP proxy settings, sends no bearer token, follows no redirects and prints neither request/response data nor headers. It requires TLS 1.3, trusted chains, an exact server DNS SAN, a stable server leaf across requests and over seven days of validity for the server leaf and caller chain. Anonymous TLS must fail with the explicit `certificate_required` alert. A timeout, disconnect, HTTP denial or different TLS error is not proof. `/readyz` must be ready and `/dev/catalog` hidden. On `aws` and `gcp`, `/reports` must return 401 without a token.

The command submits a random synthetic purchase **once**, checks the returned fields, polls only a pending receipt (404, 30-second budget) and compares repeated order and receipt reads byte for byte. Network operations have timeouts and the process has a 90-second limit. A write may have committed even on failure. Check staging state before another run; this endpoint has no POST deduplication contract. Repeated reads do not prove broker redelivery. Verify queue lag, dead letters, IAM, object history and certificate renewal separately in the authorized environment.
