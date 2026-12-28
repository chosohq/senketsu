# Optional object operations

The SDK decisions call `CloudBucket` with a fresh HTTP stub per input.
They check the recorded request as well as the result. Inputs partition
identifiers, byte and count limits at their boundaries, request variants,
producer traces and malformed or failed replies. `put_stream` is a buffered
legacy put, not an optional grant or multipart transport.

Bridge and adapter decisions model [the Go contract](../../providers/bridge/contract/objects.go)
in Blood. They use decoded fields, bounded lengths, representative encoded
keys and synthetic provider replies, not live clients. For uploads, model
base64 spelling and payload length separately. For replacement, two
custom fields take absent or distinct nonempty values. Assume the base
[boundary](boundary.md) checks, one bound bucket and atomic provider
conditions. The metadata schedule allows one competing content change,
deletion or metadata edit before or after inspection, failed effects and
lost replies. A content revision is not a write identity: S3 may reuse a
tag, while GCS separately fences metadata updates. The model does not
establish provider behavior, IAM, retention, version availability, Go
equivalence or liveness. The adapter tests exercise the official clients
with in-memory transports.
Sparse patch models distinguish absence, explicit empty values and replacements.
They cover the SDK payload, the two existing action grants required to change
serving headers, and a single inspected S3 or GCS image. They do not model
out-of-band writes or actual cloud header normalization.

| Rule | Source | Safety contract |
| --- | --- | --- |
| objects-version-id | sdk/cloud/objects.blood:65 | Historical reads, attributes and permanent deletes require a valid key and a nonempty version of up to 1024 ASCII token bytes; send the exact version once, without live fallback. |
| objects-selection | sdk/cloud/objects.blood:155 | Current and historical ranges carry offset and length, suffixes carry zero offset and the suffix flag; require 1–4194304 bytes and a signed 64-bit exclusive end before dispatch. |
| objects-read-result | sdk/cloud/objects.blood:163 | Bound encoded and decoded replies by the selection or 4 MiB for a whole version. Only whole reads can return empty bytes. |
| objects-attributes | sdk/cloud/objects.blood:121 | Return only complete attributes for the requested key and version, with representable size and time, consistent revision, safe headers and metadata. |
| objects-exists | sdk/cloud/objects.blood:143 | Probe attributes only; return true for validated attributes, false only on NotFound and propagate every other failure. |
| objects-history-request | sdk/cloud/objects.blood:196 | Request exactly one history page with a valid prefix, opaque cursor up to 16 KiB and 1–1000 entries, default 100. |
| objects-history-result | sdk/cloud/objects.blood:203 | Require a bounded history page, advancing or empty cursor, valid in-prefix keys, versions and signed-range sizes; preserve delete markers only at size zero. |
| objects-revision | sdk/cloud/objects.blood:75 | Match operations send exactly one S3 token of at most 128 bytes or a canonical positive signed 64-bit GCS generation with its provider prefix. HTTP 412 returns PreconditionFailed. |
| objects-headers | sdk/cloud/objects.blood:90 | Header and metadata values allow printable ASCII up to 512 bytes without outer spaces; uploads require a nonempty content type. |
| objects-metadata | sdk/cloud/objects.blood:99 | Metadata keys use [a-z0-9][a-z0-9_-]{0,62}, at most 32 pairs and at most 2048 combined key and value bytes, including on replacement. |
| objects-upload | sdk/cloud/objects.blood:240 | Dispatch at most 4 MiB once with exact bytes and headers, distinguishing create-only, unconditional and content-matched writes; omitted match headers use defaults. |
| objects-mutation-result | sdk/cloud/objects.blood:232 | Require a mutation receipt without a follow-up lookup. S3 versions may be empty; GCS version must equal the generation. Metadata edits must retain the matched content revision. |
| objects-stream-admission | sdk/cloud/objects.blood:259 | Reject invalid bucket, key or declared size above 4 MiB before consuming a producer or dispatching a put. |
| objects-stream-completion | sdk/cloud/objects.blood:265 | Publish exactly one ordinary put with ordered bytes and the requested create flag only after exact EOF; reject short, empty or excess chunks and propagate producer and transport failures without replay. |
| objects-bindings | providers/bridge/proxy/proxy.go:78 | Each optional action binding must name the same logical and physical bucket at load; a selected grant without its matching binding fails startup. |
| objects-grants | providers/bridge/proxy/scope.go:122 | Require each action’s own matching opt-in even in binding-only mode, plus its exact bucket grant when scoped. Legacy or neighboring actions confer no access. |
| objects-document | providers/bridge/proxy/proxy.go:270 | Bucket JSON requires UTF-8, unique bounded field names, at most 32 fields per object and depth two below the root; reject null, arrays and duplicate decoded fields. |
| objects-options | providers/bridge/contract/objects.go:160 | Admit only the action’s required selectors and headers. Reject misplaced options even on legacy bucket routes and separate metadata-only changes from uploads. |
| objects-bridge-upload | providers/bridge/proxy/proxy.go:211 | Attribute uploads require explicit strict base64 data, up to 4 MiB decoded and 6 MiB on the wire; other optional requests retain the 128 KiB cap and cannot carry a payload. |
| objects-range-header | providers/bridge/contract/objects.go:222 | Reject negative, empty, oversized or overflowing selections and nonzero suffix offsets; issue one inclusive byte interval or suffix. |
| objects-range-integrity | providers/bridge/contract/objects.go:250 | Accept only a 206 with the canonical clipped interval, exact body and matching known length, or an unselected 200 without Content-Range and a complete bounded body. |
| objects-provider-version | providers/bridge/gcpprovider/storage.go:36 | Select exactly the S3 version ID or canonical GCS generation on historical reads, metadata probes and deletes. Use HEAD or non-media GET for attributes and reject missing or mismatched read identities. |
| objects-provider-page | providers/bridge/awsprovider/bucket.go:182 | Validate the entire page, including decoded in-prefix keys on ordinary lists, combined S3 versions and zero-size markers or positive GCS generations, before exposing any items. |
| objects-provider-cursor | providers/bridge/awsprovider/bucket.go:209 | Preserve both S3 key and optional version markers in a prefix-checked history cursor, or the bounded opaque GCS token; reject nonadvancing continuations. |
| objects-provider-condition | providers/bridge/awsprovider/bucket.go:44 | Create with If-None-Match star or generation zero. Match live content with one quoted ETag or ifGenerationMatch, never a version selector, wildcard match or cross-provider revision; unconditional puts have neither condition. |
| objects-provider-receipt | providers/bridge/awsprovider/attributes.go:22 | Derive revisions only from quoted safe S3 ETags with an optional valid version or positive GCS generations for the requested key; reject incomplete or unsafe attribute replies. |
| objects-provider-errors | providers/bridge/proxy/proxy.go:164 | Map failed creates to Exists, missing or stale matches to PreconditionFailed, missing history to NotFound and unsatisfiable ranges to Invalid. Ambiguous conflicts remain Unavailable with no replay or diagnostics. |
| objects-copy-eligibility | providers/bridge/awsprovider/attributes.go:62 | Before self-copy reject multipart tags, sizes above 4 MiB, incompatible encryption, lock modes and active legal holds. |
| objects-copy-match | providers/bridge/awsprovider/attributes.go:85 | S3 metadata replacement conditions the HEAD and both sides of the self-copy on the same live ETag and requires a matching copy receipt. |
| objects-patch-match | providers/bridge/gcpprovider/storage.go:197 | GCS metadata replacement checks live generation on inspection and patch, fences the observed positive metageneration and rejects a changed result generation. |
| objects-map-replacement | providers/bridge/gcpprovider/storage.go:170 | On a successful metadata edit replace rather than merge the custom map, including clearing omitted keys, preserving content, type, cache policy and content revision. |
| objects-attrs-stream | sdk/cloud/objects.blood:281 | Validate attributes and mutually exclusive conditions before pulling a stream; dispatch only exact input under the chosen action with all serving headers and final metadata. |
| objects-attrs-patch | sdk/cloud/objects.blood:311 | Refuse invalid sparse edits before sending; encode absent, cleared and set fields distinctly alongside the required revision and validate the receipt. |
| objects-attrs-scope | providers/bridge/proxy/proxy.go:235 | Only a matched metadata edit can carry a patch; any serving header, even a clear, also requires the same bucket's conditional put binding and grant. |
| objects-attrs-apply | providers/bridge/awsprovider/attributes.go:68 | Model S3 self-copy and GCS patch projection: omitted fields survive, supplied metadata replaces instead of merging and clearing a type restores octet-stream. |
