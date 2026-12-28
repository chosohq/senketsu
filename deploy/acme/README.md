# Automatic public HTTPS with Caddy

The [Compose deployment](../targets.md) can obtain and renew a Let's Encrypt **server** certificate for a single hostname on any of the three targets. No cron task or manual certificate copy is needed. Public HTTPS does not make the API anonymous: callers must still present a trusted client certificate. Kubernetes uses [cert-manager and DNS-01](../chart/README.md#tls-and-renewal) instead.

## Before enabling

- Point the hostname's public A and any AAAA records at this host. Route TCP **80 and 443** directly to Caddy; allow outbound DNS and HTTPS. Port 80 is required for [HTTP-01](https://letsencrypt.org/docs/challenge-types/#http-01-challenge), including renewals. No wildcards. Use HTTPS from the first request; HTTP redirects cannot protect submitted credentials.
- Keep the [private PEMs](../secure/README.md#staging-prerequisites). Caddy re-encrypts to `edge:8443`, checks the server name `api.internal`, and presents its own client certificate. The edge's `ingress.pem` must cover that name. Trust only the appropriate gateway identity in `edge/callers.crt`. Keep the Docker network private and the edge host port loopback-only.
- Add `$SENKETSU_PKI/acme/` with `callers.crt` (trusted external client CA), `edge-ca.crt` (private edge server CA), `client.crt` and `client.key` (Caddy's client chain and private key). Mount only these files, readable by UID 65530. Never put a CA signing key in this directory. Rotate these **private** credentials separately and recreate Caddy after replacement.

## Staging first

`bin/senketsu deploy` defaults to `off`. With a dedicated `SENKETSU_PROJECT`, set the real operator contact and hostname in place of the examples:

```sh
export SENKETSU_DOMAIN=orders.example.org
export SENKETSU_ACME_EMAIL=ops@example.org
export SENKETSU_ACME_MODE=staging
bin/senketsu deploy "$target" plan
```

After approval to expose the host and request certificates, `bin/senketsu deploy "$target" up` starts [Caddy](Caddyfile). The [launcher](start.sh) selects the [staging directory](https://letsencrypt.org/docs/staging-environment/) or the production directory, not a caller-supplied URL. Verify issuance in Caddy's logs, check the served hostname, issuer and expiry with the appropriate staging trust on an isolated client, and confirm `/readyz` requires mTLS. **Staging certificates are not publicly trusted.** Never install the staging CA in a production trust store.

For an approved public deployment set `SENKETSU_ACME_MODE=production`, rerun `up` and verify the public chain and caller authentication again. This selects separate project- and mode-specific `acme-data` and `acme-config` volumes. Preserve `/data` across restarts; it holds private keys, ACME account state and certificates. Restrict access, encrypt backups and monitor expiry and renewal errors. Do not routinely delete state to force reissuance. [Automatic HTTPS](https://caddyserver.com/docs/automatic-https) maintains the certificate and loads replacements while running. A successful `up` does not mean the CA has issued a certificate.

To return to private mode, `stop` with the current settings, remove public DNS/routing as appropriate, set `SENKETSU_ACME_MODE=off` and start again. Protect retained private keys. Public clients may retain HSTS for a year.

## Offline check

`bash tests/acme.sh` checks both directory selections without network access, then runs Caddy with [Pebble](https://github.com/letsencrypt/pebble), a disposable local ACME server. It verifies HTTP-01, both mTLS hops and anonymous rejection. It does not request a public certificate, validate a site's DNS or exercise the real CA's rate limits.

Pebble's suggested renewal window can span the whole lifetime of a short-lived certificate. To distinguish reuse from early renewal, the fixture starts with the normal 10-minute maintenance interval, then pauses Pebble. It restarts Caddy with the same data volume and a 2-second check interval. An authenticated request must return the original serial while issuance is impossible. Only then does the test resume Pebble and require a different trusted serial without restarting Caddy again. The 105-second test lifetime leaves time for the restart and puts Caddy's usual two-thirds renewal point (70 seconds) inside the 90-second wait.
