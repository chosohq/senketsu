#!/bin/bash
set -euo pipefail
umask 077
if [[ ${1:-} == health ]]; then
    key=senketsu:sessions:orders:ready
    exec 3<>/dev/tcp/127.0.0.1/6380
    printf "*2\r\n\$5\r\nHELLO\r\n\$1\r\n3\r\n" >&3
    printf "*2\r\n\$3\r\nGET\r\n\$%s\r\n%s\r\n" "${#key}" "$key" >&3
    while IFS= read -rt 4 -u 3 response; do
        [[ $response == $'_\r' ]] && exit 0
        [[ $response != -* ]] || exit 1
    done
    exit 1
fi
host=$SENKETSU_REDIS_HOST
invalid_host() { echo 'Invalid Redis endpoint for selected mode' >&2; exit 1; }
case $SENKETSU_REDIS_MODE in
    acl)
        [[ $host =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*[a-zA-Z0-9]$ && $host =~ [a-zA-Z] &&
            $host != *..* && $host != *.-* && $host != *-.* ]] || invalid_host
        port=6379
        username='auth_username: {inline_string: senketsu_app}'
        sni="sni: \"$host\""
        san=DNS
        pattern='^[a-f0-9]{64}$'
        size=64 ;;
    memorystore)
        octet='(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])'
        [[ $host =~ ^$octet(\.$octet){3}$ ]] || invalid_host
        port=6378
        username=
        sni=
        san=IP_ADDRESS
        pattern='^[a-f0-9]{8}-([a-f0-9]{4}-){3}[a-f0-9]{12}$'
        size=36 ;;
    *) echo 'Expected acl or memorystore' >&2; exit 1 ;;
esac
if [[ $(wc -c </run/secrets/redis-password) != "$size" ]] || ! grep -Eq "$pattern" /run/secrets/redis-password; then
    echo 'Invalid Redis password file' >&2
    exit 1
fi
cat >/run/managed/redis.yaml <<EOF
overload_manager:
  resource_monitors:
    - name: envoy.resource_monitors.global_downstream_max_connections
      typed_config:
        "@type": type.googleapis.com/envoy.extensions.resource_monitors.downstream_connections.v3.DownstreamConnectionsConfig
        max_active_downstream_connections: 32
static_resources:
  listeners:
    - name: loopback
      address:
        socket_address: {address: 127.0.0.1, port_value: 6380}
      filter_chains:
        - filters:
            - name: envoy.filters.network.redis_proxy
              typed_config:
                "@type": type.googleapis.com/envoy.extensions.filters.network.redis_proxy.v3.RedisProxy
                stat_prefix: cache
                protocol_version: RESP3
                settings: {op_timeout: 3s}
                prefix_routes:
                  catch_all_route: {cluster: sessions}
  clusters:
    - name: sessions
      type: LOGICAL_DNS
      dns_lookup_family: V4_ONLY
      connect_timeout: 3s
      load_assignment:
        cluster_name: sessions
        endpoints:
          - lb_endpoints:
              - endpoint:
                  address:
                    socket_address: {address: "$host", port_value: $port}
      typed_extension_protocol_options:
        envoy.filters.network.redis_proxy:
          "@type": type.googleapis.com/envoy.extensions.filters.network.redis_proxy.v3.RedisProtocolOptions
          $username
          auth_password: {filename: /run/secrets/redis-password}
      transport_socket:
        name: envoy.transport_sockets.tls
        typed_config:
          "@type": type.googleapis.com/envoy.extensions.transport_sockets.tls.v3.UpstreamTlsContext
          $sni
          common_tls_context:
            tls_params: {tls_minimum_protocol_version: TLSv1_2}
            validation_context:
              trusted_ca: {filename: /run/secrets/redis-ca}
              match_typed_subject_alt_names:
                - san_type: $san
                  matcher: {exact: "$host"}
EOF
exec envoy -c /run/managed/redis.yaml --disable-hot-restart --concurrency 1 -l warning
