# OpenSSL digest bindings

The [boundary rules](boundary.md) cover complete digests, comparison and
cleanup. Here the effects previously hidden by the adapter are separate:
allocation, method lookup, initialization, update, context method lookup,
advertised size, final status and written length. The stream model includes
an empty update, a nonempty update and caller abandonment after initialization.
Either the initializer or its caller owns a context, never both. The one-shot
model varies each provider status independently of the length it reports,
including a failure that reports 32. Sizes represent short, exact and long
results. Comparison returns zero or nonzero.

The byte matrix runs the real library on a finite set of distinct synthetic
strings and keeps only their indices and match decisions. These rules do not
prove OpenSSL, the ABI, memory erasure, timing or collision resistance. Assume
valid Blood slices, synchronous calls, borrowed methods, the OpenSSL 3 output
bounds and the documented effects of free and cleanse. See also the
[native scenarios](../security/openssl_tests.blood).

| Rule | Source | Safety contract |
| --- | --- | --- |
| digest-context-start | sdk/security/openssl.blood:31 | Hand off only an initialized context. Release allocated contexts exactly once, including missing methods, failed initialization and caller abandonment. |
| digest-output-size | sdk/security/openssl.blood:42 | Skip empty updates, stop on failed updates and require a context method advertising 32 bytes before finalizing. Only a successful 32-byte write yields a result. |
| digest-comparison-exit | sdk/security/openssl.blood:69 | A missing method or first digest failure short-circuits further work. Compare exactly 32 bytes only after both full successes and cleanse both 64-byte buffers on every exit. |
| digest-input-bytes | sdk/security/openssl.blood:72 | Match only identical full inputs in the byte matrix, including empty strings, embedded zeroes, suffixes and UTF-8. |
