#!/usr/bin/env bash
set -euo pipefail
url="http://127.0.0.1:${PORT:-9400}"
api() {
    curl -q --noproxy '*' -fsS --max-time 10 "$url$1" "${@:2}"
}

api /dev/catalog | jq -e '.app == "storefront"' >/dev/null
currencies=(IDR USD USD EUR GBP SEK)
for _ in {1..21}; do
    currency=${currencies[RANDOM % ${#currencies[@]}]}
    body=$(jq -nc --arg shopper "shp_$((1000 + RANDOM % 2000))" --arg currency "$currency" \
        --argjson total "$((1000 + RANDOM * 3))" '{shopper:$shopper,currency:$currency,total:$total}')
    id=$(api /orders --json "$body" | jq -er '.id')
done
api /dev/cron/daily-summary -X POST -H 'X-Senketsu: dashboard' >/dev/null
api /orders >/dev/null
api "/orders/$id" >/dev/null
api "/orders/$id" >/dev/null
printf 'Created 21 orders and requested a summary. Open %s/#traces\n' "$url"
