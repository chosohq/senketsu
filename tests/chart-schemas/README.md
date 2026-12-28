# Offline chart schemas

`tests/validate-chart.sh` unpacks only the inputs listed in [SHA256SUMS](SHA256SUMS)
and checks the original JSON bytes before running kubeconform. The files are
unmodified snapshots from:

- [Kubernetes 1.33.0 standalone strict](https://github.com/yannh/kubernetes-json-schema/tree/d1c4696e4196b30341bd6831f1eaead0585ce936/v1.33.0-standalone-strict) ([notice](Kubernetes-LICENSE), [Apache-2.0](Apache-2.0)).
- [cert-manager.io v1](https://github.com/datreeio/CRDs-catalog/tree/949aa8790a8382b195262b7b0655f7c91989fb62/cert-manager.io) ([MIT](CRDs-catalog-LICENSE)).

To reproduce the fixtures from the repository root with Bash and GNU gzip:

```bash
set -euo pipefail
cd tests/chart-schemas
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
while read -r _ file; do
    case "$file" in
        v1.33.0-standalone-strict/*) source=yannh/kubernetes-json-schema/d1c4696e4196b30341bd6831f1eaead0585ce936 ;;
        cert-manager.io/*) source=datreeio/CRDs-catalog/949aa8790a8382b195262b7b0655f7c91989fb62 ;;
        *) exit 1 ;;
    esac
    curl --proto '=https' -fsSL --retry 3 --max-time 90 --create-dirs \
        "https://raw.githubusercontent.com/$source/$file" -o "$tmp/$file"
done < SHA256SUMS
(cd "$tmp" && sha256sum --strict -c -) < SHA256SUMS
while read -r _ file; do
    mkdir -p "${file%/*}"
    gzip -n -9 -c "$tmp/$file" > "$file.gz"
done < SHA256SUMS
```

For a new kind or version, review the pinned upstream JSON and add its path
and SHA-256 before rebuilding. Run `bash tests/chart.sh` to check all renders.
The schemas are test inputs, not part of the Helm package.
