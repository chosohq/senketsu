# OpenSSL 3 client bindings

The [ingress models](ingress.md) cover transport selection, identity, progress,
reuse and teardown. These rules cover the decisions inside the native adapter.
`PEM_read_bio` returns a label, header and decoded block without asking for a
password. Only certificate labels accepted by OpenSSL's X509_AUX reader are
eligible. Reject encrypted or malformed certificate headers before decoding.
`d2i_X509_AUX` advances a borrowed cursor; free the original allocation, not
that cursor. The store retains its own certificate reference.

The bundle matrix exercises the linked library on an isolated test root and
synthetic variants, not a system trust store. The ownership graphs model
failures of each acquisition and configuration step, zero to two PEM blocks,
and the fast and failed session paths. Assume synchronous OpenSSL 3 calls on
the calling thread, the documented allocation, ownership and output contracts,
valid Blood slices and a fresh SSL object with distinct memory BIOs. These
models do not verify OpenSSL, the ABI, cryptography, pointer liveness, all PEM
encodings, cancellation timing or actual network behavior. See also the
[binding tests](../security/client_tls_tests.blood) and `tests/graphql-wire.sh`.

| Rule | Source | Safety contract |
| --- | --- | --- |
| tlsnative-input | sdk/security/client_tls_native.blood:149 | Reject empty, over-limit or NUL-containing input before passing a name or PEM buffer to OpenSSL. |
| tlsnative-end | sdk/security/client_tls_native.blood:113 | Only a physical EOF with PEM no-start-line after at least one loaded root completes a trust store. |
| tlsnative-bundles | sdk/security/client_tls_native.blood:117 | Accept usable ordinary, legacy and trusted certificate blocks, skip unrelated labels, fail closed on malformed or encrypted certificates even after a valid root, and clear the error queue. |
| tlsnative-context | sdk/security/client_tls_native.blood:155 | Configure peer verification, the TLS floor and options before handoff. Release every context, root BIO, PEM buffer and decoded certificate reference exactly once on success and failure. |
| tlsnative-session | sdk/security/client_tls_native.blood:192 | Require an ALPN offer and either DNS SAN plus SNI or IP SAN without SNI. Release untransferred BIOs independently; only SSL frees the pair after attachment. |
| tlsnative-size | sdk/security/client_tls_native.blood:233 | Narrow only positive lengths representable by the signed OpenSSL I/O API. |
| tlsnative-error | sdk/security/client_tls_native.blood:212 | On nonpositive I/O results only WANT_READ waits for input, only ZERO_RETURN means authenticated EOF, and every other error stops the operation. |
