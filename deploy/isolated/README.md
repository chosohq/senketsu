# Isolated storefront API and worker

`SENKETSU_LAYOUT=split` opts Compose into two independently compiled Blood entry points. The default `shared` layout is unchanged. This recipe needs Docker Compose 2.24.4+, a dedicated project, PostgreSQL certificate authentication and the [external security profile](../secure/README.md). It does not enable managed password mode, configure a cloud account or issue a certificate. For Kubernetes, configure the [split Helm layout](../chart/README.md) separately.

| | [API](../../examples/storefront/api/main.blood) | [Worker](../../examples/storefront/worker/main.blood) |
| --- | --- | --- |
| Hosted components | Orders, pricing, receipt downloads, reports and daily schedule | Fulfillment, including the `issue` worker |
| Database identity | `senketsu_api` | `senketsu_worker` |
| Orders and reports | Select and insert | No access |
| Delivery queue | Enqueue in the order transaction. No reads, claims, deletes or updates | Read, claim, retry or delete; cannot publish a new row or edit payloads |
| Redis | Local proxy on the API's loopback | No proxy, client key or cache URL |
| Self-hosted receipts | Read-only volume | Read/write volume; application uses create-if-absent |
| Cloud bridge | Read one secret and get receipts | Publish, receive, acknowledge, retry, get and create receipts |

Both roles can read the subscription metadata and use the broker sequence. The worker must see the order payload on the queue. It does not need credentials for the orders table. The API's four services **share** one process identity. An app-level grant is not a substitute for SQL or cloud permissions.

## Build

```sh
bin/senketsu setup
mkdir -p .senketsu
SENKETSU_ENTRY=storefront.api.main bin/senketsu plan > .senketsu/storefront-split.json
bin/senketsu package build .senketsu/storefront-split.json deploy/isolated/topology.json \
  development .senketsu/isolated --entries deploy/isolated/entries.json
export SENKETSU_API_IMAGE=$(jq -er '.api.image' .senketsu/isolated/images.json)
export SENKETSU_WORKER_IMAGE=$(jq -er '.worker.image' .senketsu/isolated/images.json)
export SENKETSU_LAYOUT=split
bin/senketsu deploy self-hosted plan
```

Use a fresh output directory per build. These are external-profile entry points. Use `deploy` with the matching target, **not** the generic local HTTP `compose.json`. The standard `senketsu-storefront` image is still needed by the migration job. Private registry publication and rollout are separate operator actions.

## Network, migration and credentials

1. Follow the [operator prerequisites](../secure/README.md) with an exclusive project and isolated network. Use the usual `owner`, `edge`, server and caller material. Instead of a shared runtime certificate, prepare `api/{client.crt,client.key,ca.crt}` and `worker/{client.crt,client.key,ca.crt}` under `SENKETSU_PKI`, each readable by UID 65532. The two client certificates have distinct CNs `senketsu_api` and `senketsu_worker`. Restrict `pg_hba.conf` to the required users, source network, database and certificate authority. Do not authorize the old shared login for the split stack.
2. For a new application database use the existing [bootstrap](../secure/bootstrap.sql) and, connected as the provisioning administrator to `orders`, install [roles.sql](roles.sql) once. Run `bin/senketsu deploy self-hosted migrate` separately as the owner. Apply [grants.sql](grants.sql) to `orders` after migration, **not** the shared grant file. Review all existing role memberships and inherited and public grants. Both programs check the active SQL role at startup.
3. `bin/senketsu deploy self-hosted up` starts the API on the edge proxy's loopback and the worker in the worker database proxy's network namespace. Use `SENKETSU_WORKERS=1..4` to set a fixed worker count. Worker replicas share the worker's privileges. Use a single host and a local filesystem with coherent `flock` and atomic rename. The API mounts the checkout policy read-only. The sample routes still require a trusted network and synthetic data, not public customer traffic.
4. Use `status` and `stop` with the **same** configuration. Stopping retains the receipt volume. Never let legacy writers operate on a retained bucket. Do not switch projects, layouts or volumes without checking ownership and rehearsing restoration.

The worker runs with `SENKETSU_WORKER_CHECK=1` and a private writable tmpfs under `/run/senketsu`. `/app/app health` checks that the worker completed a poll within 45 seconds on the local monotonic clock. It rejects absent, malformed and future markers. Workers update at most once per five seconds after polling; in cloud mode a failed forward or pull does not advance the marker. This checks loop progress, not success of every order. Monitor backlog, oldest delivery, retries and dead letters separately.

## Cloud adapter contract

For a reviewed cloud target, append `aws BINDINGS` or `gcp BINDINGS` to the package build after `--entries FILE`. Use `jq '.provider_bindings'` on each generated `api.runtime.json` and `worker.runtime.json` to extract separate read-only files. Set `SENKETSU_API_BINDINGS` and `SENKETSU_WORKER_BINDINGS` to their absolute paths. Both use the same physical bucket; the worker has no secret binding, and the API has no provider topic or subscription. The [operation allowlist](../roles/README.md) is enforced by the bridge in each network namespace. Build the current bridge with `bin/senketsu provider`; older versions do not enforce the role map.

These controls do **not** split a VM instance profile, protect a cloud metadata endpoint, or prevent direct calls using unrelated credentials. Use independently authorized identities and enforce metadata isolation outside the process. Do not treat a single VM with ambient credentials as a cloud IAM isolation boundary. No hosted identity or live cloud verification is implied.

## Local proof

`bash tests/isolated-cloud.sh` builds self-hosted, AWS-shaped and GCP-shaped images and exercises both providers **only through local emulators**. It uses a disposable database and certificate authorities, checks cross-role SQL denials and receipt write protection, exercises a fresh volume, restarts the processes independently, and verifies the outbox drains while the API is offline. `bash tests/roles.sh` separately tests policy enforcement on the real bridge with networking disabled.
