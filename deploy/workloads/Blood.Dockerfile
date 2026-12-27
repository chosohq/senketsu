FROM gcr.io/distroless/base-debian12:nonroot@sha256:7f0c72cd138b442ae0deeb69c08b1acf5525439ba251a49ad93c320a061567e5 AS base
WORKDIR /app
COPY --chmod=0555 app /app/app
COPY --chown=65532:65532 data/ /data/
USER 65532:65532
ENV SENKETSU_RUNTIME=/app/runtime.json

FROM base AS mounted
COPY --chmod=0555 launcher /app/launcher
COPY --chmod=0444 placement.json /app/placement.json
ENTRYPOINT ["/app/launcher"]

FROM base AS baked
COPY --chmod=0444 runtime.json /app/runtime.json
ENTRYPOINT ["/app/app"]
