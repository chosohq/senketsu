# Security, peers and cloud boundaries

## Modeling assumptions, limitations and effects

The contracts below are Senketsu decisions, not proofs of the compiler, OpenSSL,
HAProxy, provider SDKs, IAM or a deployment. Assume trusted operator settings and
bindings, a private loopback namespace and socket directory, and single-hop HTTP
clients. A protocol marker, request field or trace is **not** caller identity.
The peer proxies supply certificate verification and a leaf fingerprint; the
model can check how these results are used, not whether a certificate is genuine.

The finite inputs cross representative names, paths, byte boundaries, status
codes and wire shapes; exhaustion does not cover every possible string or
serialization. Profile and cloud decisions exercise SDK code using a test
environment and injected in-memory HTTP replies. Peer dispatch composes the
real pin, header, route and trace operations in a model rather than opening a
listener. Native result codes, buffer ownership and erasure, provider replies,
deadlines, cancellation and durable writes are effects. Go adapter and storefront
transitions are protocol models, not execution of those binaries. Assume atomic SQL commit, fenced SQL
settlement and atomic provider create-if-absent; publication, receipt storage
and acknowledgment are separate effects. A lost reply may follow a successful
write. Duplicates, stale claims, failure and restart matter; eventual delivery,
exactly-once processing, real-time bounds, memory erasure and live URL acceptance
are not established by finite exploration. See docs/release.md:10–19 and :35–47.

Bridge admission tracks sixteen occupied slots, one distinguished provider
operation and interchangeable other requests. Object and relay schedules use
two contenders for one key or delivery; body lengths and opaque receipts may be
represented by a size class or distinct identity. The relay distinguishes a
rejected publish, a successful publish with a lost reply, and a confirmed one.
Retries and restarts represent ordering windows, not an unbounded workload.
Transport checks concern the configured hop, not credential lookup or DNS.

The bridge reads operator-controlled maps at startup. Its selected scope is
shared by all callers in that namespace, not an identity claim or live IAM
policy. Model decoded JSON tokens (including equal keys expressed by different
escapes), file errors and valid/invalid document shapes separately from grant
compilation. The storefront allowlists are transcribed from deploy/roles/grants.json.
The test-only shared object fixture assumes distinct opaque names for distinct
keys, a trusted open root, atomic hard-link creation and successful cleanup
operations. Neither its address function nor its queue is a cloud provider.

Database and Redis binding checks, profiled file storage, generic routing and
request-field limits, broker leases and telemetry formatting belong to their
respective inventories. Here the worker is included because it implements the
documented cloud delivery contract, not to specify application business policy.

| Rule | Source | Safety contract |
| --- | --- | --- |
| boundary-profile-selection | sdk/profile.blood:39 | Only local and external validate; an absent profile defaults to local, whereas invalid bytes or names must not select local behavior. |
| boundary-target-selection | sdk/profile.blood:15 | Resolve only self-hosted, aws or gcp, defaulting only an absent target to self-hosted. |
| boundary-cloud-profile | sdk/profile.blood:41 | An AWS or GCP deployment requires the external security profile. |
| boundary-data-mode | sdk/profile.blood:28 | An explicit data mode must be mtls or managed, and managed requires external security. |
| boundary-external-flags | sdk/profile.blood:47 | External security rejects any present developer, SQL or bind-all flag other than literal zero. |
| boundary-provider-origin | sdk/profile.blood:54 | External service discovery accepts only literal HTTP 127.0.0.1 origins with a canonical decimal port from 1024 through 65535. |
| boundary-digest-lifetime | sdk/security/openssl.blood:55 | A digest is returned only after successful creation, update and full 32-byte finalization, releasing every allocated context on success or failure. |
| boundary-secret-comparison | sdk/security/openssl.blood:73 | Accept a secret only after two successful full-input digests of the required size compare equal using the fixed-size native comparison. |
| boundary-comparison-cleanup | sdk/security/openssl.blood:65 | Both temporary digest buffers must be cleansed before a comparison result or failure returns. |
| boundary-peer-configuration | sdk/peers/peers.blood:21 | Private routes require a valid catalog, a known destination and only known caller services in the pin set. |
| boundary-peer-pins | sdk/peers/peers.blood:32 | Each pin is exactly 64 lowercase hex digits and unique across all bindings; distinct pins may identify one service during rotation. |
| boundary-peer-socket | sdk/peers/peers.blood:86 | Listen only under validated external security on a fresh absolute owner-only Unix socket, removing only a successfully bound path on normal teardown. |
| boundary-peer-transport | sdk/peers/README.md:21 | The peer proxies require trusted client and destination certificates with the configured server name, replacing caller-supplied identity with the verified leaf pin. |
| boundary-peer-header | sdk/peers/peers.blood:43 | A missing, malformed or duplicate fingerprint header yields 401 even when other identity headers look valid. |
| boundary-peer-authorization | sdk/peers/peers.blood:68 | Only a pinned caller with a directed call edge may reach route matching; all other well-formed pins yield 403 without dispatch or telemetry. |
| boundary-peer-destination | sdk/peers/peers.blood:58 | Even an authorized caller can dispatch only matching methods and routes of the selected service, including its private routes. |
| boundary-peer-context | sdk/peers/peers.blood:71 | Each dispatched peer request starts an independent context joined to its valid trace parent and passes the verified caller separately from request fields. |
| boundary-peer-resolution | sdk/peers/client.blood:19 | Peer resolution requires a permitted call, valid external settings, a configured provider and an empty or safe absolute prefix without a trailing slash. |
| boundary-peer-path | sdk/peers/client.blood:30 | The joined path stays under the resolved prefix using unreserved ASCII and single slashes, with no dot segments, escaped path or absolute URL. |
| boundary-peer-forwarding | sdk/peers/peers_tests.blood:124 | A peer call sends its child trace and context fields only to the resolved provider, without asserting a fingerprint or following redirects. |
| boundary-cloud-names | sdk/cloud/README.md:43 | Before transport, restrict each logical name component to its kind-specific ASCII grammar and 1–63 bytes; only topics permit internal periods, and secrets use identifier syntax. |
| boundary-cloud-queue | sdk/cloud/messages.blood:52 | A qualified subscription requires a separately validated topic and undotted local name. It retains the full logical key for pull and settlement, never falling back to its suffix. |
| boundary-bridge-queue | providers/bridge/proxy/proxy.go:88 | Reject bare and qualified aliases or repeated physical queues in one bridge; distinct qualified keys route only to the explicitly granted queue. |
| boundary-cloud-destination | sdk/cloud/protocol.blood:66 | Send a marked JSON POST only to the fixed loopback bridge route for kind, logical name and action; keys, data and receipts stay in the body. |
| boundary-cloud-single-hop | sdk/cloud/README.md:28 | No redirect, transport error or ambiguous write may cause automatic replay, alternate provider access or local fallback. |
| boundary-cloud-budget | sdk/cloud/protocol.blood:71 | Each request sets a 30-second total deadline and limits even error responses to the operation payload allowance plus 1024 bytes. |
| boundary-cloud-errors | sdk/cloud/protocol.blood:76 | Only a valid 200 envelope succeeds; map known statuses and transport failures to typed errors without exposing upstream data, treating other statuses as bad responses. |
| boundary-cloud-cleanup | sdk/cloud/protocol.blood:80 | Zeroize every received body on exit and the encoded data of secret or signed-link replies after use, including decode failures. |
| boundary-cloud-base64 | sdk/cloud/protocol.blood:93 | Decode only standard padded base64 within both encoded and decoded size limits. |
| boundary-cloud-keys | sdk/cloud/storage.blood:27 | Keys are relative UTF-8 paths of at most 1024 bytes without control characters, backslashes, empty or dot segments; only prefixes may be empty or end in one slash. |
| boundary-cloud-object | sdk/cloud/storage.blood:42 | Get, put and delete preserve the exact key and binary contents as applicable; reads and writes through the bridge are limited to 4 MiB. |
| boundary-cloud-create | providers/bridge/awsprovider/bucket.go:77 | Only create-only puts set a single provider-side absence precondition, using S3 If-None-Match star or GCS generation zero, never a read followed by an unconditional write. |
| boundary-cloud-conflict | providers/bridge/awsprovider/errors_test.go:51 | A failed create precondition reports Exists; a temporary write conflict or uncertain outcome must not be mistaken for an existing object or success. |
| boundary-cloud-page-request | sdk/cloud/storage.blood:90 | Request a single page with the supplied prefix and opaque cursor of at most 16 KiB and 1–1000 entries, defaulting to 100. |
| boundary-cloud-page-result | sdk/cloud/storage.blood:97 | Reject excessive page counts, cursors over 16 KiB and invalid or out-of-prefix keys instead of returning partial results. |
| boundary-cloud-secret | sdk/cloud/storage.blood:104 | Return at most 64 KiB of secret data as a redacted value, preserving binary bytes and rejecting invalid UTF-8 for text reads. |
| boundary-cloud-sign-request | sdk/cloud/storage.blood:66 | Signing requires a valid object key and lifetime of 1–604800 seconds, defaulting to 3600, with distinct upload and download actions. |
| boundary-cloud-sign-result | sdk/cloud/storage.blood:71 | Expose only a redacted, parseable HTTPS link of at most 16 KiB with a query and no fragment. |
| boundary-cloud-publish | sdk/cloud/messages.blood:41 | A publication sends one typed JSON value with a 256 KiB limit including any context envelope and succeeds only with a nonempty ID of at most 16 KiB. |
| boundary-cloud-envelope | sdk/cloud/messages.blood:69 | Only opted-in messages use validated context; opted-in pull accepts legacy data but never treats an invalid reserved envelope as legacy. |
| boundary-cloud-delivery | sdk/cloud/messages.blood:62 | A delivery requires nonempty ID and token each at most 16 KiB and at most 256 KiB of decodable typed UTF-8 JSON; malformed deliveries are not acknowledged. |
| boundary-cloud-settlement | sdk/cloud/messages.blood:82 | Ack and retry use the original subscription and opaque token for that delivery, never its message ID or another delivery’s receipt. |
| boundary-bridge-startup | providers/bridge/cmd/bridge/main.go:38 | Validate bindings and any requested scope before initializing the selected AWS or GCP adapter, then open only the IPv4 loopback listener. |
| boundary-bridge-bindings | providers/bridge/proxy/proxy.go:56 | Require a valid binding document of at most 1 MiB and at least one cloud binding, rejecting unknown or malformed groups and ignoring database, cache and dead-letter outputs only after document validation. |
| boundary-bridge-targets | providers/bridge/proxy/proxy.go:70 | Every cloud binding requires a valid logical name and a nonempty physical identifier of at most 2048 bytes free of whitespace and controls. |
| boundary-bridge-origin | providers/bridge/proxy/proxy.go:178 | Require the literal bridge authority and no browser origin; only exact GET health is exempt from marked POST admission and it never contacts a provider. |
| boundary-bridge-dispatch | providers/bridge/proxy/proxy.go:196 | Dispatch only exact versioned routes for supported kind-action pairs and bound logical names permitted by the active scope, substituting the configured physical identifier. |
| boundary-bridge-sign-grant | providers/bridge/proxy/scope.go:114 | Each signing direction requires the exact matching physical bucket binding at load and dispatch plus its own action grant when scoped. |
| boundary-scope-settings | providers/bridge/proxy/scope.go:35 | Preserve binding-only mode only when both scope settings are absent; otherwise require api or worker and a nonempty grants path, with no fallback or sensitive startup errors. |
| boundary-scope-documents | providers/bridge/proxy/scope.go:139 | Both bindings and grants must be readable single UTF-8 JSON documents of at most 1 MiB that decode to the expected map shape. |
| boundary-scope-unique-keys | providers/bridge/proxy/scope.go:156 | Reject duplicate decoded keys within any object, including nested or ignored groups, without forbidding equal names in separate objects. |
| boundary-scope-roles | providers/bridge/proxy/scope.go:64 | Require the selected role and validate every supplied role, including unselected ones, accepting only nonempty api and worker grant maps. |
| boundary-scope-resources | providers/bridge/proxy/scope.go:86 | Every grant must belong to a supported nonempty kind group with valid logical names and nonempty lists of actions supported on that kind. |
| boundary-scope-unique-actions | providers/bridge/proxy/scope.go:97 | Reject duplicate grants per role, kind and logical name after normalizing bucket create to put, including either order of create and put. |
| boundary-scope-aliases | providers/bridge/proxy/scope.go:54 | Scoped bindings must have distinct physical targets within each kind even for ungranted names, without conflating separate kinds. |
| boundary-scope-required-bindings | providers/bridge/proxy/scope.go:76 | Every selected operation must resolve to its binding at startup, including signing opt-ins; resources exclusive to another role may be unbound. |
| boundary-scope-snapshot | deploy/roles/README.md:22 | A running bridge uses only its startup role and grants; neither request metadata nor later configuration edits change that scope before restart. |
| boundary-scope-denial | providers/bridge/proxy/proxy.go:197 | Reject ungranted operations with an empty 403 before slot admission, request decoding or any provider effect, including under overload. |
| boundary-scope-create | providers/bridge/proxy/proxy.go:231 | A create grant authorizes only valid bucket put requests with if_absent true; omission or false yields 403 without provider dispatch, while put permits replacement. |
| boundary-scope-api | deploy/roles/grants.json:2 | The storefront API bridge may only get ReportsKey and invoices objects, even when extra names and signing bindings exist. |
| boundary-scope-worker | deploy/roles/grants.json:6 | The storefront worker bridge may only publish order-placed, pull or settle issue-receipt and get or conditionally create invoices objects. |
| boundary-fixture-target | providers/bridge/testdata/emulator/main.go:36 | The emulator acts only on the exact fixture target for the requested kind after applying the same bridge scope as the shipped binary. |
| boundary-fixture-secret | providers/bridge/testdata/emulator/main.go:103 | The worker emulator never loads or serves the fixture secret; API and legacy emulators require a readable nonempty key at startup. |
| boundary-fixture-address | providers/bridge/testdata/emulator/objects.go:56 | Shared fixture reads and writes use the same root-relative opaque address per full key, preserving distinct nested keys across processes and distinguishing missing from failed reads. |
| boundary-fixture-create | providers/bridge/testdata/emulator/objects.go:38 | Fixture puts require if_absent and competing creates publish at most one complete value per address, with conflict rather than overwrite for later writers. |
| boundary-fixture-cleanup | providers/bridge/testdata/emulator/objects.go:33 | A failed stage or close cannot publish partial fixture data, and every opened temporary file is removed on normal, conflicting or failed return. |
| boundary-bridge-capacity | providers/bridge/proxy/proxy.go:201 | At most 16 calls may occupy slots; reject excess requests without dispatch and release every acquired slot on all exits. |
| boundary-bridge-body | providers/bridge/proxy/proxy.go:209 | Before dispatch decode one non-null request with no unknown fields or trailing values, bounded by 6 MiB for object uploads, 352 KiB for publish and 128 KiB otherwise. |
| boundary-bridge-input | providers/bridge/proxy/proxy.go:121 | Even direct bridge calls must satisfy key or prefix rules, cursor and token limits of 16 KiB, list limits of 0–1000 and nonempty settlement tokens. |
| boundary-bridge-data | providers/bridge/proxy/proxy.go:142 | Only object uploads and publish admit data, requiring strict standard base64 without line breaks and at most 4 MiB for uploads or 1 to 262144 bytes for publish. |
| boundary-bridge-sign-input | providers/bridge/proxy/proxy.go:114 | A signing request contains only a valid key and lifetime of 1–604800 seconds, and non-signing actions reject nonzero lifetimes. |
| boundary-bridge-deadline | providers/bridge/proxy/proxy.go:235 | Provider calls inherit cancellation with an eight-second maximum context deadline and the context is canceled on return. |
| boundary-bridge-response | providers/bridge/proxy/proxy.go:238 | Return non-cacheable JSON with a non-null items array on success or status alone on failure, mapping invalid, forbidden, missing, exists, precondition failure and other errors to 400, 403, 404, 409, 412 and 503. |
| boundary-bridge-drain | providers/bridge/cmd/bridge/main.go:72 | On interrupt or termination stop accepting work and request a bounded twelve-second shutdown, propagating failure rather than reporting a clean drain. |
| boundary-provider-egress | providers/bridge/awsprovider/provider.go:58 | Use standard provider API endpoints without redirects or arbitrary endpoint overrides, limiting AWS non-HTTPS exceptions to the listed metadata addresses. |
| boundary-provider-resources | providers/bridge/gcpprovider/provider.go:116 | Reject malformed physical bucket names, noncanonical SQS queue URLs and GCP resource paths not matching the requested kind before remote dispatch. |
| boundary-provider-diagnostics | providers/bridge/gcpprovider/provider_test.go:317 | Disable provider logging and convert credential, transport and API errors to sanitized bridge failures with no partial response, raw credentials or diagnostics. |
| boundary-provider-read | providers/bridge/awsprovider/bucket.go:65 | Reject declared or actual object reads above 4 MiB, including missing lengths, and never return partial bytes on read failure. |
| boundary-provider-page | providers/bridge/awsprovider/bucket.go:143 | Reject overfull or malformed provider pages, unrepresentable sizes and oversized continuation tokens; decode S3 URL keys and require a token when truncated. |
| boundary-provider-secret | providers/bridge/gcpprovider/provider.go:136 | Read only current AWS or latest GCP secret data without cache or fallback, rejecting oversized or ambiguous values and mismatching nonzero GCP checksums. |
| boundary-provider-sign-method | providers/bridge/awsprovider/bucket.go:112 | Sign exactly the bound bucket and key for the requested lifetime with GET for download and PUT for upload, without performing object I/O. |
| boundary-provider-sign-identity | providers/bridge/gcpprovider/storage.go:186 | GCS signing requires a configured valid service-account email, V4 IAM signBlob for that account, a valid 1–1024 byte result and matching expiry. |
| boundary-provider-sign-host | providers/bridge/contract/contract.go:42 | Return only links of at most 16 KiB under the expected HTTPS authority for regional S3 or storage.googleapis.com. |
| boundary-provider-publish | providers/bridge/awsprovider/messaging.go:17 | Send one nonempty bounded base64 payload unchanged to the bound SNS or Pub/Sub topic, accepting one nonempty ID of at most 100 AWS bytes or 16 KiB on GCP. |
| boundary-provider-poll | providers/bridge/gcpprovider/pubsub.go:30 | Short-poll for one message, requesting zero SQS wait or immediate Pub/Sub return with at most two seconds, without extending an earlier deadline. |
| boundary-provider-empty | providers/bridge/awsprovider/messaging.go:41 | Only an empty successful provider poll becomes 404 and no delivery; a missing remote subscription or timeout remains a failure. |
| boundary-provider-delivery | providers/bridge/awsprovider/messaging.go:52 | Forward only a single well-formed delivery with bounded base64 data and nonempty ID and receipt, enforcing AWS 100 and 1024 byte bounds or GCP 16 KiB each. |
| boundary-provider-settlement | providers/bridge/gcpprovider/pubsub.go:58 | Only a valid receipt may delete or acknowledge a message; retry instead sets its visibility or acknowledgment deadline to zero. |
| boundary-worker-placement | examples/storefront/cloud.blood:84 | Start a cloud relay only for a validated cloud target with migrated access for the selected worker mode; the isolated self-hosted worker consumes locally and neither isolated nor cloud APIs consume receipts. |
| boundary-outbox-commit | examples/storefront/orders.blood:117 | Commit the order and SQL delivery together, exposing neither to the relay on rollback. |
| boundary-outbox-settlement | examples/storefront/cloud.blood:22 | A relay may acknowledge a claim only after a successful publish; publication failure requests SQL retry, and stale workers cannot remove a reclaimed delivery. |
| boundary-worker-receipt | examples/storefront/cloud.blood:33 | Only positive IDs reach receipt storage, using create-only writes keyed by order ID so duplicate or conflicting delivery never replaces stored bytes. |
| boundary-worker-settlement | examples/storefront/cloud.blood:54 | Acknowledge only after a confirmed write or byte-identical conflict read; storage failure or mismatch requests cloud retry instead. |
| boundary-worker-context | tests/multiworker.sh:48 | Preserve the publish-to-relay-to-delivery parent chain and opted-in metadata across retries without including payload data in structural logs. |
| boundary-worker-drain | examples/storefront/cloud.blood:89 | Check for stop before each claim and pull, finish active work before closing the pool and back off 500 ms after an idle iteration. |
