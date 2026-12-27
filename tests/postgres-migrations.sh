#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"

export BLOOD_TOOLCHAIN=local BLOOD_NO_VERDICT_CACHE=1
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
[[ $("$blood" --version) == 'blood 0.0.25 '* ]] || { echo 'Run bin/senketsu setup first' >&2; exit 1; }

POSTGRES_PASSWORD=$(openssl rand -hex 24)
export POSTGRES_PASSWORD
container=$(docker run -d -p 127.0.0.1::5432 -e POSTGRES_PASSWORD -e POSTGRES_DB=_sdk_test postgres:17-alpine)
trap 'docker rm -fv "$container" >/dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ready() {
    local address deadline=$((SECONDS + 45))
    address=$(docker port "$container" 5432/tcp)
    [[ $address =~ ^127\.0\.0\.1:[0-9]+$ ]]
    until docker exec "$container" pg_isready -q -h 127.0.0.1 -U postgres -d _sdk_test; do
        (( SECONDS < deadline )) || { echo 'PostgreSQL did not become ready' >&2; exit 1; }
        sleep .5
    done
    export SENKETSU_DB_SDK_TEST="postgres://postgres:$POSTGRES_PASSWORD@$address/_sdk_test?sslmode=disable"
}

ready
SENKETSU_PG_MIGRATION_PHASE=install "$blood" --frozen test sdk/database/{database,migrations}_tests.blood --timeout 60
docker restart "$container" >/dev/null
ready
actual=$(docker exec "$container" psql -XAt -v ON_ERROR_STOP=1 -U postgres -d _sdk_test -c "
    SELECT version FROM senketsu_internal.migrations WHERE resource = 'pg_files';
    SELECT version FROM senketsu_internal.dirty_migrations WHERE resource = 'pg_files';
    SELECT id FROM public.senketsu_per_file;")
[[ $actual == $'2\n10\n2' ]]
SENKETSU_PG_MIGRATION_PHASE=recover "$blood" --frozen test -k 'postgres per-file restart' --timeout 60
echo 'PostgreSQL migration restart and recovery passed'
