#!/bin/sh
set -eu
umask 077
cd /run/managed
invalid_host() { echo 'Invalid PostgreSQL DNS name' >&2; exit 1; }
case "$SENKETSU_PG_HOST" in
    *[!A-Za-z0-9.-]*|*..*|[-.]*|*[-.]|*.-*|*-.*) invalid_host ;;
    *[A-Za-z]*) ;;
    *) invalid_host ;;
esac
case "$PGUSER" in
    senketsu_app|senketsu_owner) ;;
    *) exit 1 ;;
esac
if [ "$(wc -c </run/secrets/password)" != 64 ] || ! grep -Eq '^[a-f0-9]{64}$' /run/secrets/password; then
    echo 'Invalid PostgreSQL password file' >&2
    exit 1
fi
{
    printf '"%s" "' "$PGUSER"
    cat /run/secrets/password
    printf '"\n'
} >identity
cat >pgbouncer.ini <<EOF
[databases]
orders = host=$SENKETSU_PG_HOST port=5432 dbname=orders

[pgbouncer]
listen_addr = 127.0.0.1
listen_port = 6432
unix_socket_dir =
auth_type = trust
auth_file = /run/managed/identity
pool_mode = session
max_client_conn = 32
default_pool_size = 16
server_reset_query = DISCARD ALL
server_connect_timeout = 5
server_login_retry = 2
query_wait_timeout = 10
server_tls_sslmode = verify-full
server_tls_protocols = tlsv1.2,tlsv1.3
server_tls_ca_file = /run/secrets/pg-ca
EOF
exec pgbouncer /run/managed/pgbouncer.ini
