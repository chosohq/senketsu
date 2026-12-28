FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c
RUN apt-get update && apt-get install -y --no-install-recommends libssl3 ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --chmod=0555 .senketsu/app /app/storefront
COPY examples/storefront/checkout.json examples/storefront/
COPY examples/storefront/migrations/ examples/storefront/migrations/
RUN install -d -m 0700 -o 65532 -g 65532 /data
USER 65532:65532
ENV SENKETSU_STORAGE=/data SENKETSU_BIND_ALL=1 PORT=9400
EXPOSE 9400
ENTRYPOINT ["/app/storefront"]
