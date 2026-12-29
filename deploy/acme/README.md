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

From the repository root, run `bin/senketsu setup`, then `blood --frozen run --dev acmecheck.main`. If setup installed Blood outside `PATH`, use `~/.local/share/senketsu/blood-0.0.25/blood` for `blood`. This replaces `bash tests/acme.sh`. The [driver](../../sdk/cmd/acmecheck/main.blood) needs a local Linux Docker Engine with Compose, access to its internal bridge from the host, OpenSSL 3 and curl 7.88+ with OpenSSL.

The driver checks the staging and production launcher offline. It then runs two independent trials with [Pebble](https://github.com/letsencrypt/pebble), disposable identities and no published ports. Both require HTTP-01, both mTLS hops and a TLS certificate-required alert for anonymous requests.

- **Restart:** Caddy uses the normal 10-minute check interval. The fixture’s 20-minute certificate outlasts the test but falls inside CertMagic’s [five-interval renewal threshold](https://github.com/caddyserver/certmagic/blob/v0.25.6/certificates.go#L176-L186) on restart. With Pebble paused, the first authenticated response after restart must match the original serial and the certificate in `/data`. Only then does the driver resume Pebble and require a new certificate without another restart.
- **Periodic renewal:** a fresh issuer, volume and Caddy process use the original 48-second lifetime and two-second maintenance interval. The process must replace its certificate without a restart. Pebble’s suggested renewal window can span nearly that entire lifetime, so the timing of this rotation cannot decide the restart assertion.

Both trials check the served serials against Pebble issuance and Caddy renewal and cache replacement events. Neither contacts a public CA, validates a site's DNS nor exercises public rate limits or a managed cloud load balancer.
