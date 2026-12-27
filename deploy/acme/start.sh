#!/bin/sh
set -eu
case "${SENKETSU_ACME_MODE:-staging}" in
    staging) SENKETSU_DIRECTORY=https://acme-staging-v02.api.letsencrypt.org/directory ;;
    production) SENKETSU_DIRECTORY=https://acme-v02.api.letsencrypt.org/directory ;;
    *) echo "Choose staging or production" >&2; exit 1 ;;
esac
case "${SENKETSU_DOMAIN:?set SENKETSU_DOMAIN}" in
    *[!a-z0-9.-]*|.*|*.|*..*|-*|*.-*|*-.*|*-) echo "Invalid domain" >&2; exit 1 ;;
    *.*) ;;
    *) echo "Expected a fully qualified domain" >&2; exit 1 ;;
esac
case "${SENKETSU_ACME_EMAIL:?set SENKETSU_ACME_EMAIL}" in
    *[!a-zA-Z0-9.@_+-]*|*@*@*|@*|*@) echo "Invalid certificate contact" >&2; exit 1 ;;
    *@*.*) ;;
    *) echo "Invalid certificate contact" >&2; exit 1 ;;
esac
export SENKETSU_DIRECTORY
unset SENKETSU_RENEW_CHECK
if [ "${1:-}" = adapt ]; then
    exec caddy adapt --config /etc/caddy/Caddyfile --adapter caddyfile
fi
exec caddy run --config /etc/caddy/Caddyfile --adapter caddyfile
