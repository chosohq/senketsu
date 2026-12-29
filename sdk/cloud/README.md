# Blood handles for the provider bridge

Use logical resource names from the application catalog. The bridge resolves
them to physical resources, holds the provider identity, and handles remote
TLS and signing. The Blood SDK never takes a cloud endpoint or credentials.
These handles do not provision infrastructure, switch the existing
[local storage](../storage/README.md) or [PostgreSQL broker](../broker/README.md)
implementations, or fall back to them if the bridge is down.

## Wiring

Each operation `needs { http.Client } fails { senketsu.CloudError }`. At the
program root, use the Blood 0.0.25 `http` dependency and a dedicated single-hop
client. This example expects an existing `reports` binding:

```blood
provide {
    std.sys.Host, http.LiteralLookup,
    http.ClientFetch(http.ClientFetchConfig { allow_http: true, allow_private_ips: true }),
} {
    let reports = senketsu.CloudBucket { name: "reports" }
    reports.put("daily/42", b"ready", true)?
    let bytes = reports.get("daily/42")?
    let page = reports.list("daily/")?
}
```

The SDK posts JSON only to `http://127.0.0.1:9410/v1/{kind}/{name}/{action}`.
`http.Client.Host` blocks private addresses and plain HTTP by default. Scope
the more permissive `ClientFetch` above **only** to bridge calls. Do not add
redirect, retry, authentication or request/response logging middleware. The
SDK rejects redirects and does not retry. The 30-second total deadline and
per-operation response limits apply even to an unsuccessful request.

The loopback hop is **plaintext**. Run only trusted processes in the same
network namespace as the bridge; never expose port 9410. The
`X-Senketsu-Provider: 1` header is a protocol marker, not authentication.
Keep bindings least-privileged and don't let users choose resource names.
Base64 is a wire encoding, not protection.

## Operations and limits

Names are case-sensitive, at most 63 ASCII bytes per component. Buckets, subscriptions and
topics start with a lowercase letter, end with a lowercase letter or digit,
and allow lowercase letters, digits and internal hyphens. Topics also allow
internal periods. A secret name matches `[A-Za-z_][A-Za-z0-9_]{0,62}`.

- `bucket.put(key, bytes, if_absent)` accepts up to **4 MiB**. Omit the last
  argument for overwrite, or pass `true` for create-only (`.Exists` on
  conflict). `get(key)` returns a `Vec<u8>` with the same limit;
  `delete(key)` removes the live object. `put_stream(key, size, if_absent) { ... }`
  accepts a chunk producer for the **same** put operation. Return
  `Option<Vec<u8>>`, one nonempty chunk at a time, then `.None`. The SDK
  buffers the declared size (at most 4 MiB) and sends one request only after
  exact completion. Short, excess or empty chunks fail with `.Invalid`;
  producer errors propagate without dispatch. This is not streaming transport.
- `bucket.list(prefix, cursor, limit)` returns a `CloudPage` with `items`
  (`key`, `size` in bytes) and `cursor`. Defaults: `""`, `""`, `100`.
  Pass the opaque cursor with the same prefix until it is empty. Limits are
  1–1,000 entries per call and 16 KiB per cursor. Keys are nonempty relative
  UTF-8 paths up to 1,024 bytes, without control characters, backslashes, or
  empty, `.` or `..` segments. A prefix may be empty or end with `/`.
- `senketsu.CloudSecret { name: "ReportsKey" }` reads a binding by name,
  not by the local environment's service or scope. `get()` returns UTF-8
  as `std.Redacted<str>`; `get_bytes()` returns `std.Redacted<Vec<u8>>`.
  Limit: **64 KiB**. Expose the value only at the point of use. Redaction
  protects display, not copies in process memory.

## Object attributes, conditions and versions

These operations are **off by default**, including in binding-only mode.
For each action, the operator must add a [matching bridge binding](../../providers/bridge/README.md#optional-object-operations)
and, when using role grants, the exact action in the role's bucket grant.
Existing `get`, `put`, `create`, `delete` and `list` permissions do **not**
enable these operations. Use version IDs and revisions returned for the
same provider, bucket and key. Treat keys, metadata, tokens and cursors as
sensitive; do not put them in diagnostics or use metadata for secrets.

```blood
let files = senketsu.CloudBucket { name: "files" }
let headers = senketsu.CloudHeaders { content_type: "text/plain", cache_control: "private" }
headers.metadata.insert("owner", "billing")
let first = files.put_with_attrs("daily/42", b"abcdef", headers, true)?
let middle = files.get_range("daily/42", 1, 3)?
let info = files.attrs("daily/42")?
let edited = files.replace_metadata_if_match("daily/42", Map.new(), first.revision)?
let latest = files.put_if_match("daily/42", b"updated", first.revision, headers)?
```

`middle` is `bcd`. The metadata replacement clears the **entire** custom
map, not the content or its type. It does not advance `revision`; changing
the bytes invalidates the old comparison. `revision` is a content condition,
not a unique write ID. It uses the provider's ETag on S3 and generation on
Cloud Storage, **not** a local bucket token or Cloud Storage metageneration.
Identical data can reuse an S3 ETag. A concurrent metadata edit can be
overwritten by another writer with the same content revision on S3. See
[S3 restrictions](../../providers/bridge/awsprovider/README.md#object-conditions)
and [Cloud Storage behavior](../../providers/bridge/gcpprovider/README.md#object-conditions).

| `CloudBucket` operation | Required action | Behavior |
| --- | --- | --- |
| `attrs(key)`, `exists(key)` | `attrs` | Metadata only. `exists` returns false only on `.NotFound`; in particular `.Forbidden` is not absence. |
| `attrs_version(key, version)` | `attrs-version` | Metadata of the exact version. |
| `get_range(key, offset, length)`, `get_suffix(key, length)` | `get-range` | Byte offsets start at zero. Ends beyond EOF are clipped. Empty or unsatisfiable selections fail. |
| `get_version(key, version)`, `get_version_range(key, version, offset, length)`, `get_version_suffix(key, version, length)` | `get-version` | Read exact historical bytes, never fall back to the live key. |
| `list_versions(prefix, cursor, limit)` | `list-versions` | Same defaults and limits as `list`. `CloudVersionPage.items` contains `key`, `size`, `version` and `delete_marker`. Resume with `page.cursor` and the same prefix. S3 markers have zero size and no body. Page order is not a timeline. |
| `delete_version(key, version)` | `delete-version` | Permanently removes that version. Removing an S3 marker can expose older data. |
| `put_with_attrs(key, bytes, headers, true)` | `create-with-attrs` | Atomic create-only upload, `.Exists` on failed create precondition. |
| `put_with_attrs(key, bytes, headers)` | `put-with-attrs` | Unconditional replacement, including metadata. |
| `put_if_match(key, bytes, revision, headers)` | `put-if-match` | Replace if the live content revision matches. Omitted headers use defaults, not the old headers. |
| `put_stream_with_attrs(key, size, headers, if_absent) { … }` | `create-with-attrs` or `put-with-attrs` | Validate headers before reading any chunks, then send the complete body once. |
| `put_stream_if_match(key, size, revision, headers) { … }` | `put-if-match` | Same exact-length producer contract, conditioned on the given live revision. |
| `replace_metadata_if_match(key, metadata, revision)` | `replace-metadata-if-match` | Replace the custom map on matching live content. An empty map clears it. |
| `delete_if_match(key, revision)` | `delete-if-match` | Conditionally delete the live key, not a specific archive. |

`CloudObjectAttrs` contains `key`, total `size`, `modified` (Unix seconds),
`content_type`, `cache_control`, `metadata`, `version` and `revision`. Writes
above, except deletes, return `CloudRevision { revision, version }` from the
mutation itself, without a follow-up lookup of the live key. S3 can return
an empty `version` on unversioned buckets. Historical availability depends
on provider versioning and retention; the SDK does not configure either.

`CloudHeaders` defaults to `application/octet-stream`, an empty cache
directive and empty `Map<str, str>`. Content type and cache control use
printable ASCII up to 512 bytes each, without outer spaces. Range lengths are 1–4,194,304 bytes; the exclusive
end must fit a signed 64-bit integer. Full reads and writes retain the 4 MiB
limit. Ignored or inconsistent provider ranges fail rather than returning a
different part of the object.

Custom keys match `[a-z0-9][a-z0-9_-]*`. Values use printable ASCII including
outer spaces and can be empty. `headers.with_metadata([("a-b_c9", " x ")])`
adds pairs, replacing earlier values for the same names. The SDK counts the
final keys and values in bytes: 2,048 for S3, 8,192 for GCS. The revision
prefix identifies the provider for matched writes and attribute reads. For
unconditional uploads and creates the portable limit is 2,048 unless you
declare `senketsu.CloudBucket { name: "files", provider: .Some(.Gcs) }`.
The provider field checks metadata operations against the expected family;
it does not select a new endpoint or authorize a different bucket.

**Adapter compatibility:** `CloudObjectProvider.decode_mutation(action, body)`
decodes the four native attribute-write actions after authorization. Pass the
operator-bound provider and action, not a value from the JSON body. The
decoder rejects duplicate decoded names, unknown fields, malformed payloads
and mismatched conditions. It does not supply authentication or cloud I/O.
The [existing Go bridge](../../providers/bridge/contract/objects.go) still
restricts keys to `[a-z]([a-z0-9-]{0,61}[a-z0-9])?`, 32 pairs and 2,048
bytes total, with 512-byte values and no outer spaces. It will refuse valid
native forms such as `a-b_c9`. The SDK transmits the exact map, surfaces
that refusal and never retries with rewritten keys or a different backend.

## Messages

For a type `Order` deriving `std.Json`, publish to a topic and poll a
separately bound subscription. `process_order` below is application code
that returns `true` only after committing an idempotent effect:

```blood
let orders = senketsu.CloudTopic<Order> { name: "orders.created" }
let published_id = orders.publish(order)?
let work = senketsu.CloudSubscription<Order> { name: "issue-receipt" }
if work.pull()? is .Some(msg) {
    if process_order(msg.id, msg.data) { msg.ack()? } else { msg.retry()? }
}
```

`publish` returns a provider ID (`str`); serialized JSON is limited to
**256 KiB** before base64. `pull()` requests one message without long polling.
`.None` means no delivery (HTTP 404); back off before polling again. A
`CloudSubscription.name` is always a local name without periods. For a repeated name, use `senketsu.CloudSubscription<Order> { name: "notify", topic: .Some("orders.created") }` to address the exact `orders.created.notify` bridge key. Omit `topic` for an existing unique binding. Keep distinct physical targets and do not mix a bare key with its qualified form.

`CloudMessage<T>` keeps the original subscription and opaque receipt private.
Call `ack()` or `retry()` once per delivery. A malformed payload fails without
acknowledgment; configure provider-side redelivery and dead-letter handling.
Expect duplicates. There is no cross-resource transaction, ordered delivery
guarantee, or implicit retry of an ambiguous write.

For trace continuity across workers, `topic.publish_with_context(event, ctx.message())?` wraps the payload in a JSON object with `senketsu_context` and `data`. The **entire envelope** must fit 256 KiB. Deploy consumers using `sub.pull(true)?` first: they accept either the new envelope or a plain legacy payload without the reserved `senketsu_context` field. Plain `publish`/`pull` do not opt in. The returned `msg.meta` has the same [field and attribute contract](../broker/README.md#filters-and-context) as the local broker. Attributes inside this envelope do not configure provider-side subscription filters.

## Signed links

`bucket.signed_download_url(key)` and `bucket.signed_upload_url(key, ttl_seconds)` return `std.Redacted<str>` for an HTTPS GET or PUT. The default is 3,600 seconds; permitted lifetimes are 1–604,800 seconds. Credentials can expire sooner. The URL itself conveys access, including the right to replace an object on PUT if the signer can do so. Expose it only to the intended recipient; never include it in logs or telemetry. Direct transfers do not pass through the bridge or inherit its body limit or conditional writes.

Signing is off by default. In the bridge's **operator-controlled bindings** add an explicit `sign-download` or `sign-upload` group (or both), mapping each allowed logical bucket name to its exact physical name, identical to `bucket`. The standard Terraform output does not opt in. Use distinct identities for different trust boundaries. Everyone in this network namespace can access the enabled operations.

- S3 uses the official presigner with the bridge's credentials, a regional S3 endpoint and host-only signed headers. Grant only the object operations needed by the signer.
- Cloud Storage uses the official V4 signer and IAM Credentials `signBlob`, never a downloaded private key. Set `SENKETSU_GCS_SIGNER` (Helm: `identity.signer`) to a dedicated signer service-account email. Enable IAM Credentials and grant the bridge `iam.serviceAccounts.signBlob` **only on that signer**, whose access must be strictly limited to the intended objects. Treat that permission as the ability to act as the signer. Do not use a privileged or shared signer.

## Failures and tests

HTTP 200 must contain the bridge JSON envelope. Statuses 400, 403, 404, 409,
412 and 503 become `.Invalid`, `.Forbidden`, `.NotFound`, `.Exists`,
`.PreconditionFailed` and `.Unavailable` respectively, except for `pull()`
above. A stale or missing content match is `.PreconditionFailed`, not
`.Exists`. An unavailable response after a write can mean the mutation
succeeded; inspect state instead of automatically replaying it. Transport failures
also return `.Unavailable`. Other statuses and malformed envelopes return
`.BadResponse`. Local validation may return `.InvalidName`, `.Invalid`,
`.TooLarge` or `.InvalidEncoding`. Errors contain no response body, receipt
or provider diagnostics.

Run `BLOOD_NO_VERDICT_CACHE=1 blood --frozen test --engine native sdk/cloud/`
after `blood pkg fetch`. No credentials or network access are required for
those tests. `blood --frozen test examples/fixtures/object_metadata_tests.blood`
also exercises the SDK over loopback with a native test adapter backed by a
temporary versioned file bucket, not a live provider.
