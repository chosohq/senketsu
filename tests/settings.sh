#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ ${1-} != isolated ]]; then
    exec env -i HOME="$HOME" PATH="$PATH" XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}" \
        bash tests/settings.sh isolated
fi
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/examples/hello" "$tmp/app/books" "$tmp/app/views"
cp -R sdk bin workspace.blood package.lock "$tmp/"
cp examples/hello/package.blood "$tmp/examples/hello/"
cp codegen/discovery/workspace/senketsu.app.json "$tmp/app/"
cp codegen/discovery/workspace/views/senketsu.service.json "$tmp/app/views/"
cd "$tmp"
cat >examples/hello/main.blood <<'BLOOD'
namespace hello

fn catalog() -> senketsu.Catalog {
    senketsu.Catalog {
        app: "library",
        services: [senketsu.Service { name: "catalog" }, senketsu.Service { name: "reports", calls: ["catalog"] }],
        resources: [
            senketsu.Resource { service: "catalog", kind: "secret", name: "Token" },
            senketsu.Resource { service: "reports", kind: "secret", name: "Token" },
            senketsu.Resource { service: "reports", kind: "secret", name: "Empty" },
        ],
    }
}

fn matches(key: str, value: str) -> bool needs { std.sys.Env } {
    std.sys.Env.var(key) == .Some(value.clone())
}

fn probe(phase: str) -> bool needs { std.sys.Env } fails { senketsu.SecretError } {
    let first = senketsu.Secret { service: "catalog", name: "Token" }
    let second = senketsu.Secret { service: "reports", name: "Token" }
    let blank = senketsu.Secret { service: "reports", name: "Empty" }
    if phase == "plain" {
        return std.sys.Env.var("APP_LAYER").is_none() && first.optional()?.is_none()
    }
    if !matches("APP_LAYER", "app-local") || !matches("APP_BARE", "file")
        || !matches("APP_HOST", "shell") || !matches("APP_EMPTY", "")
        || !matches("SENKETSU_ENV_SERVICE_CATALOG__APP_HOST", "shell")
        || !matches("SENKETSU_ENV_SERVICE_REPORTS__APP_HOST", "specific")
        || !matches("SENKETSU_ENV_SERVICE_CATALOG__APP_COPY", "file/base/app-local")
        || !matches("SENKETSU_ENV_SERVICE_CATALOG__APP_LAYER", "catalog")
        || !matches("SENKETSU_ENV_SERVICE_REPORTS__APP_COPY", "file/base")
        || std.sys.Env.var("APP_ONLY").is_some()
        || std.sys.Env.var("SENKETSU_ENV_SERVICE_CATALOG__APP_ONLY").is_some() {
        return false
    }
    if phase == "removed" {
        return first.optional()?.is_none() && blank.optional()?.is_none()
            && second.value(.Local)?.expose().is_empty() && (try second.value(.Production)).is_err()
            && matches("SENKETSU_ENV_SERVICE_REPORTS__APP_LAYER", "reports")
            && std.sys.Env.var("SENKETSU_ENV_SERVICE_REPORTS__APP_ONLY").is_none()
    }
    let one = first.value()?
    let two = second.value()?
    let .Some(empty) = blank.optional()? else { return false }
    if !empty.expose().is_empty() || "$one $two" != "<REDACTED> <REDACTED>" { return false }
    if phase == "edited" {
        return one.eq_str("fixture-catalog") && two.eq_str("fixture-edited")
            && matches("SENKETSU_ENV_SERVICE_REPORTS__APP_LAYER", "edited")
    }
    if phase == "shell" { return one.eq_str("fixture-catalog") && two.eq_str("fixture-shell") }
    return one.eq_str("fixture-catalog") && two.eq_str("fixture-reports")
        && matches("SENKETSU_ENV_SERVICE_REPORTS__APP_LAYER", "reports-local")
        && matches("SENKETSU_ENV_SERVICE_REPORTS__APP_ONLY", "token:fixture-reports")
        && matches("APP_LITERAL", r"${HOME} $(touch executed) `touch executed`")
}

pub fn main() -> u8 {
    provide { std.sys.Host } {
        let phase = std.sys.Env.arg(0) ?? ""
        if phase == "plan" {
            let _ = senketsu.configure(catalog()) ?? return 1
            return 0
        }
        if probe(phase) ?? false { 0 } else { 1 }
    }
}
BLOOD
SENKETSU_ENTRY=hello.main bin/senketsu build -o "$tmp/native"
"$tmp/native" plan >catalog
printf 'APP_LAYER=not-the-app\n' >.env
cat >app/.env <<'ENV'
# Synthetic settings
APP_LAYER=base
APP_HOST=file
APP_EMPTY=default
APP_BARE=$APP_HOST
APP_COPY="${APP_HOST}/${APP_LAYER}" # before overrides
APP_LITERAL='${HOME} $(touch executed) `touch executed`'
ENV
printf 'APP_LAYER=app-local\r\n' >app/.env.local
cat >app/books/.env <<'ENV'
APP_COPY=${APP_COPY}/${APP_LAYER}
APP_LAYER=catalog
ENV
printf 'APP_LAYER=reports\nAPP_HOST=service\n' >app/views/.env
cat >app/views/.env.local <<'ENV'
APP_LAYER=reports-local
APP_ONLY=token:${secret:Token}
ENV
printf '[catalog]\nToken="fixture-catalog"\n[reports]\nToken="fixture-reports"\nEmpty=""\n' >app/secrets.user.toml
source bin/settings
command=run
export APP_HOST=shell APP_EMPTY='' SENKETSU_ENV_SERVICE_REPORTS__APP_HOST=specific
probe() {
    (settings_exec "$tmp/native" "$1") >out 2>diag || { printf 'Native probe failed: %s\n' "$1" >&2; exit 1; }
    [[ ! -s out && ! -s diag && ! -e executed ]]
}
reject() {
    if settings_load app catalog >out 2>diag; then printf '%s\n' 'Unsafe settings accepted' >&2; exit 1; fi
    [[ ! -s out && ! -e executed ]]
    grep -q '^senketsu settings: ' diag
    if grep -q 'fixture-' diag; then printf '%s\n' 'Settings leaked in diagnostic' >&2; exit 1; fi
}
probe plain
{
    set -x
    settings_load app catalog
    (settings_exec "$tmp/native" initial)
    set +x
} >out 2>diag
[[ ! -s out && ! -v APP_LAYER && ! -v SENKETSU_SECRET_SERVICE_CATALOG__Token ]]
if grep -q 'fixture-' diag; then exit 1; fi
probe initial
command='test' reject
SENKETSU_SECURITY_PROFILE=external reject
SENKETSU_TARGET=aws reject
SENKETSU_DATA_MODE=managed reject
SENKETSU_BIND_ALL=1 reject
SENKETSU_PREVIEW_HOST=example.invalid reject
SENKETSU_RUNTIME=invalid reject
for key in PATH PORT LD_PRELOAD DYLD_INSERT_LIBRARIES NODE_OPTIONS BASH_ENV PYTHONPATH RUBYOPT \
    ENCORE_MODE SENKETSU_DEV SENKETSU_DB_BOOKS SENKETSU_SECRET_SERVICE_REPORTS__Token 'APP_BAD[0]'; do
    printf '%s=fixture-forbidden\n' "$key" >app/books/.env.local
    reject
done
while IFS= read -r value; do
    printf 'APP_INVALID=fixture-%s\nAPP_FUTURE=later\n' "$value" >app/books/.env.local
    APP_SHELL_ONLY=fixture-host reject
    grep -q 'catalog/.env.local:1' diag
done <<'ENV'
${HOME}
${APP_SHELL_ONLY}
$APP_FUTURE
${secret:Empty}
$(touch executed)
`touch executed`
${APP_HOST:-fallback}
"unclosed
ENV
printf 'APP_INVALID=fixture-input\0APP_NEXT=two\n' >app/books/.env.local
reject
printf 'APP_INVALID=fixture-input\377\n' >app/books/.env.local
reject
printf 'APP_REPEAT=fixture-input\nAPP_REPEAT=again\n' >app/books/.env.local
reject
printf 'APP_LARGE=%065536d' 0 >app/books/.env.local
reject
rm app/books/.env.local
mkfifo app/books/.env.local
reject
rm app/books/.env.local
ln -s ../.env app/books/.env.local
reject
rm app/books/.env.local
mv app/books app/original
ln -s original app/books
reject
rm app/books
mv app/original app/books
chmod 644 app/secrets.user.toml
reject
chmod 600 app/secrets.user.toml
for table in '[bogus]\nToken="fixture-bogus"' '[catalog]\nMissing="fixture-undeclared"' \
    '[reports]\nToken="fixture-invalid' '[catalog]\nToken="fixture-one"\nToken="fixture-two"' \
    '[catalog]\nToken=42' '[catalog]\nToken="fixture-\\u0000"'; do
    printf '%b\n' "$table" >app/secrets.user.toml
    reject
done
probe initial
printf 'APP_LAYER=edited\n' >app/views/.env.local
printf '[catalog]\nToken="fixture-catalog"\n[reports]\nToken="fixture-edited"\nEmpty=""\n' >app/secrets.user.toml
probe initial
settings_load app catalog
probe edited
export SENKETSU_SECRET_SERVICE_REPORTS__Token=fixture-shell
settings_load app catalog
probe shell
unset SENKETSU_SECRET_SERVICE_REPORTS__Token
rm app/views/.env.local app/secrets.user.toml
settings_load app catalog
probe removed
rm app/senketsu.app.json
mv app/books app/catalog
mv app/views app/reports
settings_load app catalog
probe removed
printf 'Settings: local precedence, scoped native secrets, safe diagnostics and reload passed\n'
