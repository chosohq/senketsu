# Local object store

One trusted root, stable directory entries, cooperative locks and atomic rename. Revisions
are fresh and digests distinguish our two byte strings. A failed directory sync after
publication need not roll back the rename. Versioning is fixed per bucket. Time advances
across an explicit hold deadline. No claim about crash durability, digest strength,
cross-host locks, malicious filesystem changes, or enforcement outside the SDK.

Each contender takes three steps (acquire, check, publish or reject) for
one key. A held lock serializes check and publication. The ETag race starts
with existing bytes, the absent race with none. Other checks drive SDK
operations on MemFs with small edit histories, injected write faults,
two-chunk streams, three list keys and boundary partitions. The profile
model materializes the four SDK access outcomes at the native test root,
where Blood permits OpenSSL authority, before exploring them. OS-level
ordering, actual hard-link persistence and hashing are external effects.

| Rule | Source | Contract |
| --- | --- | --- |
| storage-create-race | sdk/storage/bucket.blood:316 | Two absent-only writers without an intervening delete cannot both win; the winning bytes stay visible. |
| storage-etag-race | sdk/storage/bucket.blood:198 | Two writers replacing the same matching content with distinct new bytes cannot both win. |
| storage-key | sdk/storage/bucket.blood:79 | Keys must satisfy the byte limit and reject path, control and component hazards. |
| storage-name | sdk/storage/bucket.blood:139 | Only valid bucket slugs select a bucket. |
| storage-flat | sdk/storage/bucket.blood:150 | Object paths are bucket-qualified opaque leaves, not caller paths. |
| storage-root | sdk/storage/bucket.blood:93 | Invalid roots and non-directory or symlink ancestors block access. |
| storage-file | sdk/storage/bucket.blood:165 | Locks and object files must be regular files opened without following symlinks. |
| storage-profile | sdk/security/bucket_hashes.blood:35 | External mode refuses plain handles and uses a separate SHA-256 namespace with profiled handles. |
| storage-header | sdk/storage/bucket.blood:171 | Invalid header length, body size, identity, tokens or deadlines are not trusted. |
| storage-metadata-limit | sdk/storage/bucket.blood:233 | Oversize encoded headers cannot be staged. |
| storage-full-read | sdk/storage/bucket.blood:227 | Complete body reads verify content before returning; partial reads make no such promise. |
| storage-range | sdk/storage/bucket.blood:221 | Nonempty ranges start inside the object and stop at EOF. |
| storage-read-guard | sdk/storage/bucket.blood:217 | Absence or a stale revision or ETag stops a conditional read before body access. |
| storage-condition | sdk/storage/bucket.blood:285 | Missing or stale condition targets reject mutations without changing live content or history. |
| storage-revision | sdk/storage/bucket.blood:377 | Every successful write, including metadata edits and identical bytes, advances the revision. |
| storage-etag | sdk/storage/bucket.blood:314 | Equal bytes preserve or restore the ETag independently of metadata and revision. |
| storage-metadata | sdk/storage/bucket.blood:384 | Metadata edits replace, not merge, and preserve bytes, content type and holds. |
| storage-copy | sdk/storage/bucket.blood:263 | Failed body verification during metadata copy cannot publish corrupt content. |
| storage-archive | sdk/storage/bucket.blood:300 | Versioned replace and delete retain the previous revision, even after logical deletion. |
| storage-version-read | sdk/storage/bucket.blood:407 | Version selection requires a versioned handle, valid token and exact current or archived revision. |
| storage-version-retry | sdk/storage/bucket.blood:277 | An interrupted archive is reusable only for the same file identity. |
| storage-stream-size | sdk/storage/conditions_stream.blood:24 | Only exact-length streams of nonempty chunks reach publication. |
| storage-stream-condition | sdk/storage/conditions_stream.blood:61 | A concurrent write during staging can invalidate the live condition. |
| storage-publish | sdk/storage/bucket.blood:298 | Callback, staging or archive failure leaves the old object intact; rename publishes header and body together. |
| storage-hold-input | sdk/storage/conditions.blood:29 | Only opted-in buckets accept representable positive retention deadlines. |
| storage-hold | sdk/storage/bucket.blood:294 | Retained objects cannot be overwritten or deleted, even after time passes or handle options change. |
| storage-extension | sdk/storage/conditions.blood:36 | Extension requires a valid future deadline and never shortens an existing hold. |
| storage-release | sdk/storage/conditions.blood:53 | Only explicit release at or past expiry with the current revision clears a hold. |
| storage-cursor | sdk/storage/bucket.blood:518 | Page limits are 1–1000 and cursor keys must be valid and in-prefix. |
| storage-page | sdk/storage/bucket.blood:495 | Pages contain sorted live matching keys strictly after the cursor even when that key was deleted. |
| storage-public-url | sdk/storage/conditions.blood:3 | Only explicit valid HTTPS bases yield links, with keys path-escaped. |
| storage-lifecycle-shape | sdk/storage/conditions.blood:87 | Lifecycle declarations reject unknown fields, empty actions, excess rules and out-of-range day or count values. |
| storage-lifecycle-tiers | sdk/storage/conditions.blood:104 | Automatic tiering excludes explicit tiers and infrequent transitions respect minimum spacing. |
| storage-lifecycle-delete | sdk/storage/conditions.blood:106 | Deletes follow tiers and respect retention for both current and noncurrent versions. |
| storage-lifecycle-version | sdk/storage/conditions.blood:109 | Noncurrent actions require versioning. |
