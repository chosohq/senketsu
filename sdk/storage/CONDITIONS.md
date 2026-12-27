# Local object conditions

`Bucket` and `bucket.profiled()` have two different comparisons. Use the token returned by the same storage profile:

| Token | Use | When it changes |
| --- | --- | --- |
| `attrs.revision` | `upload_if_match`, `delete_if_match`, `replace_metadata_if_match`, `download_range_if_match`, `UploadCondition.Match` | Every successful write, including metadata or retention edits and identical-byte uploads. |
| `attrs.etag` | `upload_if_etag`, `delete_if_etag`, `replace_metadata_if_etag`, `download_if_etag`, `download_range_if_etag`, `UploadCondition.MatchEtag` | Only when the bytes differ. Returning to earlier bytes also restores the earlier ETag. |

Use a revision to prevent lost metadata updates. Use an ETag when metadata changes should not block a content operation. ETags are content digests, not proof of object identity, authorization, or a unique write generation.

```blood
let files = senketsu.Bucket { name: "files", versioned: true }
let first = files.upload_if_absent("report", b"abcdef")?
let tags: Map<str, str> = Map.new()
tags.insert("owner", "billing")
let edited = files.replace_metadata_if_match("report", tags, first.revision)?
let middle = files.download_range_if_etag("report", 1, 3, first.etag)?
let latest = files.upload_with("report", b"updated",
    metadata: tags, condition: .MatchEtag { etag: first.etag.clone() })?
```

`middle` is `bcd`. The metadata edit replaces the entire map and preserves the content type and bytes. An upload replaces both attributes and content; omitted metadata is empty and the default content type is `application/octet-stream`. A stale or missing target fails conditional mutations with `PreconditionFailed`. Reads of absent objects return `NotFound`. A false condition is checked before reading a body or changing history.

On versioned buckets, `attrs_version(key, revision)`, `download_version(key, revision)` and `download_version_range(key, revision, offset, length)` select the exact current or archived revision, including after a logical delete. They reject a non-versioned handle or malformed revision with `InvalidRevision`. Header and partial reads do not verify the full body. Use the same versioning setting on every handle for a bucket.

## Streaming publication

`upload_stream(key, size, options) { ... }` pulls `Option<Vec<u8>>` from the callback. Return one nonempty chunk per call and `None` at EOF. The exact byte count is mandatory; early EOF, empty chunks and excess data fail with `InvalidSize`. Callback failures abort the upload. Memory use is proportional to the largest chunk plus the header.

```blood
let chunks: Vec<Vec<u8>> = [std.bytes.of_str("def"), std.bytes.of_str("abc")]
let saved = files.upload_stream("new", 6, senketsu.UploadOptions { condition: .Absent }) {
    if chunks.is_empty() { .None } else { .Some(chunks.pop()?) }
}?
```

The producer runs without the bucket lock. The local store hashes and stages bytes in one pass, then checks the live precondition under the exclusive lock, completes the header and publishes by durable rename. Concurrent writers can therefore invalidate an in-flight upload. A failed input or staging write does not publish a partial object. A process killed before cleanup can leave a hidden staging file, not a listed object. A directory flush error after rename can mean the new object is already visible. This is single-host filesystem coordination; keep the volume and parent directories private and stable.

## Retention, lifecycle and URLs

- Declare `object_retention: true` to set `UploadOptions.retain_until` or call `extend_retention(key, until)`. Deadlines are positive Unix **seconds** representable by the Blood wall clock. A hold is stored in the object header. Metadata changes preserve it; shortening, deleting or overwriting a held object fails with `Retained`. Changing handle settings cannot clear the hold.
- Existing write methods do not require a clock. After expiry, explicitly call `release_expired_retention(key, current_revision)` before deleting or overwriting. Extension and release additionally need `std.sys.Clock`; supply a trusted clock. Both update the revision but not the ETag. Upgrade all writers before using holds: older SDKs ignore the new field. These checks are not provider-enforced immutability or protection against direct filesystem access.
- `bucket.parse_lifecycle(json)` parses a JSON array of `LifecycleRule`; `bucket.validate_lifecycle(rules)` checks typed rules. Both take optional `LifecycleOptions` (`automatic_tiering`, `retention_days`). They validate day/count limits, transition order, deletion timing, versioning and retention constraints. For example, `[{"move_to_infrequent_after_days":30,"move_to_cold_after_days":60}]` is valid; `29` for the first transition is not. This validates declarations only; there is no lifecycle scheduler or automatic bucket-wide retention.
- `public_url(key)` fails with `PrivateBucket` by default. An explicitly configured `public_base_url: .Some("https://cdn.example/files")` enables escaped URL construction only. It neither publishes local files nor signs URLs. Cloud handles are separate.
