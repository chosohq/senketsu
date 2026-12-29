# Private OpenAPI clients

These decisions run the service-document projection and the SDK helpers over
finite examples. They check the generated source, not compiler correctness or
all possible identifiers. Wire decisions use in-memory HTTP, explicit
origins, two metadata generations and a fixed context. The independent
`openapicheck.main` checkout compiles the emitted module and tests it against
loopback HTTP peers; transport timing and task scheduling are not proved by
these models. The strict four checkout modes retain their own inventory.

| Rule | Source | Guarantee |
| --- | --- | --- |
| openapiclient-modules | sdk/internal/openapi/private_client.blood:20 | Sort outputs by normalized service and entry, refuse ambiguous and invalid module names. |
| openapiclient-identity | sdk/internal/openapi/private_operations.blood:152 | Reject duplicate IDs, equivalent templates, missing bindings and unsupported locations before returning source. |
| openapiclient-refs | sdk/internal/openapi/projection.blood:242 | Resolve internal schema and nested pointers, reject missing, external, unnamed cycles and alias-only cycles. |
| openapiclient-recursion | sdk/internal/openapi/private_client.blood:42 | Heap-indirect bare cycles including alias edges; avoid boxing unrelated, vector and map references. |
| openapiclient-compose | sdk/internal/openapi/projection.blood:142 | Later fields win without losing requiredness. Unmergeable and cyclic allOf degrade to a JSON value. |
| openapiclient-union | sdk/internal/openapi/projection.blood:169 | Collapse a single non-null branch, preserve nullability and avoid guessing a multi-branch shape. |
| openapiclient-presence | sdk/internal/openapi/private_client.blood:56 | Optional fields omit absence, required nullable fields serialize null, required non-null fields stay mandatory. |
| openapiclient-symbols | sdk/internal/openapi/projection.blood:20 | Reserve declared and generated names, escape keywords and preserve wire spelling despite collisions. |
| openapiclient-arguments | sdk/internal/openapi/private_operations.blood:134 | Put path arguments first, apply operation overrides, repeat query arrays, skip cookies and isolate optional setters. |
| openapiclient-media | sdk/internal/openapi/private_operations.blood:58 | Select JSON before raw uploads, SSE before JSON replies, lowest 2xx then default, otherwise no body. |
| openapiclient-target | sdk/routing/openapi.blood:147 | Escape segment and form data; reject unsafe paths and excessive encoded targets. |
| openapiclient-discovery | sdk/routing/openapi.blood:41 | Bind a generated edge to the actual app and caller, require a real service URL, and honor a supplied runtime catalog. |
| openapiclient-authority | sdk/routing/openapi.blood:73 | Enforce the caller edge and same-origin path prefix; a distinct override gets no service authority. |
| openapiclient-headers | sdk/routing/openapi.blood:162 | Typed headers supersede defaults; invalid and reserved framing fields fail before dispatch. |
| openapiclient-redirect | sdk/routing/openapi.blood:179 | Retain opt-in, prefix and hop bounds; apply method conversion, body and credential rules on each permitted redirect. |
| openapiclient-metadata | sdk/routing/openapi_types.blood:139 | Only the current generation can update status and repeated headers; rebinding clears old values. |
| openapiclient-status | sdk/routing/openapi_types.blood:84 | Map HTTP fallbacks, independent code and message overrides, lossy bytes, canonical empty reasons and non-error statuses. |
| openapiclient-codebook | sdk/routing/openapi_types.blood:68 | All sixteen wire error names (including uppercase) keep their code and default status independently of the actual HTTP error status. |
| openapiclient-errors | sdk/routing/openapi_types.blood:37 | Preserve code and message on explicit conversion, suppress only NotFound, retain failures otherwise. |
| openapiclient-transport | sdk/routing/openapi.blood:102 | Distinguish timeout, cancellation, invalid headers and unavailability without logging the query; retain a timed-out error status. |
| openapiclient-response | sdk/routing/openapi.blood:234 | Decode success independently of exact 2xx status, empty success as JSON null, preserve raw failures and report decoding faults. |
