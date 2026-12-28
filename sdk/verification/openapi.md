# Native OpenAPI projections

These finite decisions complement, rather than replace, the 22 `tools-openapi-*`
rules. The models call the document reader, strict compatibility validator and
emitter on a two-route service, three named models, one inherited parameter,
two query fields, and the input variations below. The final model uses the
checked-in server policy that `tests/codegen.sh` regenerates and byte-compares.
Exhaustion covers these inputs, not all schemas, paths, filesystems or wire data.
The command, compiler, HTTP listeners, gateway and recording/export flow have
separate scenario tests. No public specification or automatic publication is
implied by a successful client projection.

| Rule | Source | Guarantee |
| --- | --- | --- |
| openapi-document | sdk/internal/openapi/document.blood:99 | Keep the file, original source, sorted mappings and ordered arrays across four suffixes, two input encodings and plan versus spec selection. |
| openapi-unique | sdk/internal/openapi/document.blood:44 | Decoded duplicates, collisions after YAML conversion and trailing documents fail; siblings may reuse a key. |
| openapi-depth | sdk/internal/openapi/document.blood:33 | Both frontends count the path to a scalar or empty mapping; accept depth 32 and refuse 33. |
| openapi-retention | sdk/internal/openapi/compatibility.blood:133 | A stricter projection may reject servers, security or other extensions without deleting them from the reusable document. |
| openapi-diagnostics | sdk/internal/openapi/operations.blood:162 | Both formats identify invalid operation names by the same escaped document pointer. |
| openapi-authority | sdk/internal/openapi/compatibility.blood:55 | Both compatibility profiles require the right service, verb, original route, uniqueness and a boolean public flag even for a private route. |
| openapi-references | sdk/internal/openapi/models.blood:105 | Follow validated component edges from signatures; reject cycles, unknown, nonlocal and subproperty references rather than emitting dangling types. |
| openapi-emission | sdk/internal/openapi/client.blood:141 | Hidden or noninvertible operations contribute no symbols; warn only for omitted routes, retain exactly reachable models and emit only the namespace for an empty surface. |
| openapi-arguments | sdk/internal/openapi/client.blood:79 | Reordered public captures do not reorder method arguments or query fields. Missing, extra, mixed or repeated bindings prevent emission. |
| openapi-marks | sdk/internal/openapi/compatibility.blood:90 | Cross five path and operation annotations under a marked root. Reject malformed marks even under an inherited true, and preserve explicit false. |
| openapi-ambiguity | sdk/internal/openapi/operations.blood:116 | A second JSON schema differing in type or sensitivity makes the response ambiguous; an identical one does not. |
| openapi-copies | sdk/export/recording.blood:130 | For each direction safe copies preserve permitted titles and mask nested pins; duplicates, unknown fields and malformed data are withheld without altering the input. |
