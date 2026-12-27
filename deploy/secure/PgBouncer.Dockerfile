FROM alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2
RUN apk add --no-cache pgbouncer=1.25.1-r0 postgresql17-client
COPY --chmod=0444 pgbouncer.ini /etc/pgbouncer/pgbouncer.ini
USER 65532:65532
ENTRYPOINT ["/usr/bin/pgbouncer", "/etc/pgbouncer/pgbouncer.ini"]
