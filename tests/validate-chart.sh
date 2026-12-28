#!/usr/bin/env bash
set -euo pipefail
umask 077
if (( $# < 2 )); then
    echo "Usage: bash tests/validate-chart.sh <kubernetes-version> <manifest>..." >&2
    exit 2
fi
version=$1
shift
fixtures=$(cd "$(dirname "$0")/chart-schemas" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

while read -r _ file; do
    mkdir -p "$tmp/${file%/*}"
    gzip -dc "$fixtures/$file.gz" > "$tmp/$file"
done < "$fixtures/SHA256SUMS"
(cd "$tmp" && sha256sum --strict --quiet -c "$fixtures/SHA256SUMS")

kubeconform -strict -summary -kubernetes-version "$version" \
    -schema-location "$tmp/{{.NormalizedKubernetesVersion}}-standalone{{.StrictSuffix}}/{{.ResourceKind}}{{.KindSuffix}}.json" \
    -schema-location "$tmp/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
    "$@"
