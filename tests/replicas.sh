#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"

export BLOOD_TOOLCHAIN=local BLOOD_NO_VERDICT_CACHE=1
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
[[ $("$blood" --version) == 'blood 0.0.25 '* ]] || { echo 'Run bin/senketsu setup first' >&2; exit 1; }

network='' primary='' standby=''
cleanup() {
    for node in "$standby" "$primary"; do
        if [[ -n $node ]]; then docker rm -fv "$node" >/dev/null || true; fi
    done
    if [[ -n $network ]]; then docker network rm "$network" >/dev/null; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ready() {
    local deadline=$((SECONDS + 45))
    until [[ $(docker exec "$1" psql -U postgres -d books -Atc "SELECT pg_is_in_recovery() FROM books WHERE title = 'Catalog'" 2>/dev/null) == "$2" ]]; do
        [[ $(docker inspect -f '{{.State.Running}}' "$1") == true ]] || { echo 'PostgreSQL stopped unexpectedly' >&2; exit 1; }
        (( SECONDS < deadline )) || { echo 'PostgreSQL did not reach the required recovery state' >&2; exit 1; }
        sleep .25
    done
}

network=$(docker network create "senketsu-replicas-$$-$RANDOM")
admin=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
reader=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
image=postgres:17-alpine
primary=$(POSTGRES_PASSWORD="$admin" docker run -d --network "$network" --network-alias primary \
    -p 127.0.0.1::5432 -e POSTGRES_PASSWORD -e POSTGRES_DB=books "$image")
deadline=$((SECONDS + 45))
until docker exec "$primary" pg_isready -q -h 127.0.0.1 -U postgres -d books; do
    (( SECONDS < deadline )) || { echo 'PostgreSQL primary did not start' >&2; exit 1; }
    sleep .25
done
docker exec -u postgres "$primary" sh -ec 'echo "host replication postgres all scram-sha-256" >> "$PGDATA/pg_hba.conf"'
docker exec -i "$primary" psql -U postgres -d books -v ON_ERROR_STOP=1 -q <<SQL
SELECT pg_reload_conf();
CREATE DATABASE _sdk_test;
CREATE TABLE public.books (id integer PRIMARY KEY, title text);
INSERT INTO public.books VALUES (1, 'Initial');
CREATE ROLE books_reader LOGIN PASSWORD '$reader';
ALTER ROLE books_reader IN DATABASE books SET default_transaction_read_only = on;
GRANT SELECT ON public.books TO books_reader;
CREATE FUNCTION public.fail_once() RETURNS int LANGUAGE plpgsql AS \$\$
BEGIN
    RAISE LOG 'senketsu-read-attempt';
    RAISE EXCEPTION 'fixture failure' USING ERRCODE = '08006';
END
\$\$;
SQL
standby=$(PGPASSWORD="$admin" docker run -d --network "$network" -p 127.0.0.1::5432 \
    -e PGPASSWORD -u postgres --entrypoint sh "$image" -ec '
        chmod 700 "$PGDATA"
        pg_basebackup -h primary -U postgres -w -D "$PGDATA" -R -X stream -c fast
        exec postgres -D "$PGDATA"
    ')
deadline=$((SECONDS + 45))
until [[ $(docker exec "$standby" psql -U postgres -d books -Atc "SELECT status FROM pg_stat_wal_receiver" 2>/dev/null) == streaming ]]; do
    (( SECONDS < deadline )) || { echo 'PostgreSQL standby did not start streaming' >&2; exit 1; }
    sleep .25
done
docker exec "$primary" psql -U postgres -d books -v ON_ERROR_STOP=1 -qc "UPDATE books SET title = 'Catalog'"
ready "$standby" t
one=$(docker port "$primary" 5432/tcp)
two=$(docker port "$standby" 5432/tcp)
[[ $one =~ ^127\.0\.0\.1:[0-9]+$ && $two =~ ^127\.0\.0\.1:[0-9]+$ ]]
export SENKETSU_REPLICA_BASE="postgres://books_reader:$reader@$one/books?sslmode=disable"
export SENKETSU_REPLICA_STANDBY="postgres://books_reader:$reader@$two/books?sslmode=disable"
export SENKETSU_REPLICA_ADMIN="postgres://postgres:$admin@$one/books?sslmode=disable"
SENKETSU_REPLICA_STAGE=standby SENKETSU_DB_SDK_TEST="postgres://postgres:$admin@$one/_sdk_test?sslmode=disable" \
    "$blood" --frozen test sdk/database --timeout 30
[[ $(docker logs "$standby" 2>&1 | grep -c 'LOG:  senketsu-read-attempt') == 1 ]]
if docker logs "$primary" 2>&1 | grep -F 'LOG:  senketsu-read-attempt'; then exit 1; fi
docker stop --time 10 "$primary" >/dev/null
docker exec -u postgres "$standby" sh -ec 'pg_ctl -D "$PGDATA" -w -t 30 promote'
ready "$standby" f
SENKETSU_REPLICA_STAGE=promoted "$blood" --frozen test -k 'postgres replicas disposable' --timeout 30
echo 'PostgreSQL replica selection, failover and promotion passed'
