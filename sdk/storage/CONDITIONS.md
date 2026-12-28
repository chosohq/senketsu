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
- Ordinary delete and upload do not consult a clock. After expiry call `release_expired_retention(key, current_revision)` before using them. Extension and release additionally need `std.sys.Clock`; supply a trusted clock. Both update the revision but not the ETag. Upgrade all writers before using holds: older SDKs ignore the field. These checks are not provider-enforced immutability or protection against direct filesystem access.
- `bucket.parse_lifecycle(json)` parses a JSON array of `LifecycleRule`; `bucket.validate_lifecycle(rules)` checks typed rules. Both take optional `LifecycleOptions` (`automatic_tiering`, `retention_days`). They validate day/count limits, transition order, deletion timing, versioning and retention constraints. For example, `[{"move_to_infrequent_after_days":30,"move_to_cold_after_days":60}]` is valid; `29` for the first transition is not. Parsing and validation never apply rules.
- `public_url(key)` and `public_response(key)` fail with `PrivateBucket` by default. An explicitly configured `public_base_url: .Some("https://cdn.example/files")` enables escaped URL construction and lets an application handler [return a verified object response](README.md#metadata-and-http-headers). It neither registers a public route nor signs URLs. Cloud handles are separate.

## Local lifecycle execution

There is no scheduler. Supply rules explicitly on each run. Start with a backup and a dry run:

```blood
let files = senketsu.Bucket { name: "files", versioned: true }
let rules = files.parse_lifecycle(r#"[{"prefix":"tmp/","move_to_infrequent_after_days":30,"move_to_cold_after_days":60,"delete_after_days":90,"delete_noncurrent_after_days":14,"keep_noncurrent_versions":2}]"#)?
let preview = files.preview_lifecycle(rules)?
let report = std.json.encode(preview.report)
```

Review `report` before calling **`files.apply_lifecycle(preview)?`**. That call can permanently delete data. It returns the `LifecycleReport` on success. Both methods need `std.sys.Fs`, `std.sys.Env` and `std.sys.Clock`; use `files.profiled()` with `OpenSsl` for the external local security profile. Neither method calls a cloud provider.

- The preview reads under a shared lock and creates no directories, locks or objects. The report lists `actions` and blocked `retained` actions. Each entry has `key`, the **input** `revision` and `kind`. Entries are ordered by key, current first, then newest archive first with revision as a tie breaker. Treat keys as sensitive. No body, custom metadata or current time enters the report.
- Apply takes the in-memory preview, not serialized instructions. Under the exclusive bucket lock it checks the bucket, versioning and root, validates the rules and recomputes the entire report against the current clock and files. A different report, including a changed revision or newly due action, fails with `PreconditionFailed` before any action. Preview again after a stale plan, error or restart. A fresh sweep with no newly eligible work has empty `actions`.
- Prefixes match the beginning of the key literally; `""` matches everything. `[]` does nothing. Days mean completed 86,400-second intervals, not calendar boundaries. Among eligible live actions `Expire` wins, then `MoveToCold`, then `MoveToInfrequent`. A class change verifies and republishes the body, keeping its age, ETag, content type, hold and metadata. It advances the revision. No rule moves data back to a warmer class.
- `StorageClass` is `.Standard`, `.Infrequent`, `.Cold` or `.Auto`. These labels do not change the disk, cost or retrieval latency. `.Auto` on the bucket or `automatic_tiering: true` forbids manual transitions. An individually `.Auto` object skips them. No automatic tier selection is simulated.
- On versioned buckets, both transition and expiry archive the prior revision. Expiry removes the live key, not its history. On unversioned buckets expiry is permanent. Only explicit noncurrent rules can permanently remove archives, including versions of deleted keys. Cleanup uses **time since archival**, not time since upload. With both limits, a version must be old enough **and** have at least `keep_noncurrent_versions` strictly newer archives for that key. With count alone, there is no age grace period. Overlapping rules use the largest age and count; ties at the cutoff are kept. A live action that will archive a revision counts as one newer version; that new archive is not itself pruned by the same run.
- Each version's `retain_until` blocks all lifecycle actions until the deadline, regardless of the handle's retention setting. Unlike ordinary writes, an explicit, clock-checked lifecycle expiry or cleanup can remove an expired hold's object **without** a separate release. `LifecycleOptions.retention_days` additionally protects against deletion before the upload age reaches the supplied minimum, including count-only cleanup. It is a per-run policy, **not** a persistent bucket-wide write restriction.

### Migration and rollback

No conversion or backfill is required from `3fe1777`. The length-prefixed JSON and body, hashed paths, locks and hard links are unchanged. Missing `storage_class` means Standard; Standard uploads omit the field. Other classes add an optional JSON string to the same 64 KiB header. A class change that cannot fit fails with `InvalidMetadata`. A `3fe1777` reader ignores the new field; its writes can discard it and reset object age. Stop lifecycle runs and all writers before downgrading. Do not mix writer versions or downgrade to code that ignores active holds.

Age uses the file's modification time. New metadata, retention and tier edits preserve that timestamp. Existing files use their last recorded modification, which for older writers can be a metadata edit. Archive age and ordering use POSIX status-change time (`ctime`), updated when the previous live hard link disappears. This requires a trusted, stable single-host filesystem supporting hard links, file times, locks and durable rename. Missing, inconsistent or future timestamps, a nonpositive or saturated wall clock, or a clock moving backward between preview and apply fail with `InvalidClock`. A wrong forward clock can still make objects due prematurely.

Rules include **existing** files. Copies, restores, direct file changes or clock corrections can alter timestamps and reorder history. Stop writers, preserve hard links, modification times and lock files when backing up, and check the new preview after a restore. Do not use count-based cleanup when archive ordering is no longer trustworthy. An interrupted publication can leave an extra hard link to the current revision; it is not a noncurrent version. A different file masquerading as that link fails the cleanup scan.

Scans read headers, not full bodies, and hold the bucket lock during the scan and, on apply, the writes. Budget memory for the directory listing, matching keys and report. A run is **not a transaction**: actions are applied one at a time, stopping at the first error. A failed directory sync may follow a visible rename or removal. Reopen and preview rather than assuming nothing changed. Disabling rules or rolling back the binary cannot recover an unversioned expiry or a pruned revision; restore an independent backup.
