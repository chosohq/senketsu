# Authenticated service calls

The [example](../../examples/peers/main.blood) runs two Blood processes. `reports` uses the ordinary public gateway. `catalog` runs `Catalog.serve_peer` on a separate, owner-only Unix socket. The private router mounts only the named service's routes, including its unexposed routes. A valid certificate **and** a directed `Service.calls` edge are required. This authenticates the calling workload, not a user or tenant.

## Run locally

On Linux with unprivileged user/network namespaces, install HAProxy with OpenSSL (tested with 2.8), `openssl`, `iproute2`, `util-linux`, `curl` and `jq`, plus the repository's Blood prerequisites. From the root:

```sh
bin/senketsu setup
BLOOD_TOOLCHAIN=local BLOOD_NO_VERDICT_CACHE=1 \
  "${XDG_DATA_HOME:-$HOME/.local/share}/senketsu/blood-0.0.25/blood" --frozen test sdk/peers/peers_tests.blood
bash tests/peers.sh
```

Use `blood` on `PATH` instead if that is how you installed 0.0.25. The shell test builds `peers.main` offline in a fresh network namespace, creates one-day test CAs and leaf certificates, runs both processes and their proxies and removes them on exit. No host ports or external account are needed. It checks nested fields and trace IDs, forged headers, missing/untrusted certificates, an unpinned certificate with the same name, an authenticated but disallowed service, incorrect server name and issuer, and a redirect to an independent local receiver.

## Trust boundary

- Set `SENKETSU_SECURITY_PROFILE=external`. The caller resolves `plan.resolve_peer("reports", "catalog", "/internal")` once, using `SENKETSU_SERVICE_CATALOG=http://127.0.0.1:9510`. Keep the prefix separate from the validated provider origin. `books/7` and `/books/7` both reach `/internal/books/7`. Paths use unreserved ASCII characters and slashes; absolute URLs, percent escapes in path segments, dot segments and double slashes are rejected.
- Run [reports.cfg](../../deploy/peers/reports.cfg) with `reports.pem` (client certificate chain and key), `servers.crt` and `SENKETSU_PEER_ADDRESS=host:port`. Only the caller and this proxy may share the loopback network namespace: reaching its plaintext port grants use of its identity. The proxy verifies `catalog.internal` and its chain, uses TLS 1.3 and removes redirect locations. Use a single-hop HTTP client, not a redirect-following layer.
- Run [catalog.cfg](../../deploy/peers/catalog.cfg) with `catalog.pem` (server chain and key), `callers.crt`, `SENKETSU_PEER_BIND=address:port` and an absolute `SENKETSU_PEER_SOCKET` shared with the callee. HAProxy requires a verified client certificate and replaces caller-supplied identity headers with the SHA-256 fingerprint of the leaf DER. Only the callee and its trusted proxy may access this socket: use a dedicated UID and private directory. The SDK binds mode `0600`, refuses an existing path and removes the socket on graceful exit. Never proxy public traffic to this socket or share it with other workloads.
- Supply trusted `PeerIdentity` bindings at startup (`peers.json` in the example). Each record has a catalog `service` and lowercase `sha256` from `openssl x509 -in client.crt -outform DER | sha256sum` (first column). Multiple certificates may identify one service for rotation; a fingerprint cannot appear twice. Restart to apply changes. Do not distribute CA private keys to applications or proxies.

`PeerApplication.handle` receives the verified caller separately from request fields. The SDK joins the W3C trace parent. Decode only expected typed fields with `RequestField.from_peer` inside the private handler; set fields from trusted application data at the public boundary. The example uses a fixed synthetic tenant and returns diagnostic values for tests. These configs are a local reference, not an identity issuer, automated rotation system or production deployment.
