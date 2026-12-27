FROM gcr.io/distroless/base-debian12:nonroot@sha256:7f0c72cd138b442ae0deeb69c08b1acf5525439ba251a49ad93c320a061567e5
WORKDIR /app
COPY --chmod=0555 library .
COPY --chmod=0444 runtime.json catalog.json ./
COPY --chmod=0555 migrations/ migrations/
USER 65532:65532
ENTRYPOINT ["/app/library"]
