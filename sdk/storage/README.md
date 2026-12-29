# Local storage and settings

Use `provide { std.sys.Host }` at the application boundary for local data. For the [external profile](../../deploy/secure/README.md), provide `senketsu.OpenSsl` there too and use `bucket.profiled()` with the same operations. The external implementation stores SHA-256 objects under `SENKETSU_STORAGE/sha256`; the default local implementation keeps its BLAKE3 layout. Direct non-profiled operations are refused in external mode. These are separate data sets, not an implicit conversion. Use a private trusted volume for each environment.

## Objects

```blood
let bucket = senketsu.Bucket { name: "files" }
let saved = bucket.upload("images/logo", bytes)?
let objects = bucket.list("images/")?
let data = bucket.download(saved.key)?
```

`upload` takes `[u8]`; `download` returns `Vec<u8>`. `attrs(key)` and each entry of `list(prefix)` expose `key`, `size` (bytes), `revision`, `etag`, `content_type`, and `metadata`. Listing is sorted by key; `list("")` returns all live objects. Use `exists(key)` and `delete(key)` to check and remove a key.

`download_range(key, offset, length)` reads up to `length` bytes starting at zero-based `offset`, stopping at EOF. Zero length or a start at or beyond EOF fails with `InvalidRange`. Use `download_range_if_match(key, offset, length, revision)` to reject changes between reads. Partial reads fetch only the header and selected bytes; only full reads verify the whole-object digest.

`list_page(prefix, limit, .None)` returns an `ObjectPage` with `items` and `next_cursor`. Pass `next_cursor` to the next call with the same prefix until it is `None`. The limit is 1–1,000. The cursor is the last returned key, exclusive; it still works if that key is deleted. Each page reflects current storage, not a snapshot across calls.

`upload_if_absent(key, bytes)`, `upload_if_match(key, bytes, revision)`, and `delete_if_match(key, revision)` fail with `BucketError.PreconditionFailed` if the condition is false. For custom attributes, use `upload_with(key, bytes, senketsu.UploadOptions { content_type: "image/png", metadata: tags })`, where `tags` is a `Map<str, str>`. The encoded header is limited to 64 KiB. Set `versioned: true` consistently on a bucket to retain replaced and deleted revisions for `download_version(key, revision)`.

```blood
let options = (senketsu.UploadOptions { condition: .Match { revision: saved.revision.clone() } })
    .with_metadata([("owner", "first"), ("a-b_c9", " x y ")])
    .with_metadata([("owner", "last")])
let updated = bucket.upload_with(saved.key, bytes, options)?
```

`upload_with` and `upload_stream` validate the final map before hashing, staging or calling a producer. Repeated pairs use the last value, preserving other keys. Keys must match `[a-z0-9][a-z0-9_-]*`; values may be empty or contain any printable ASCII bytes (`0x20`–`0x7e`). Spaces are preserved, not trimmed. The [local limit](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/objects/validate.rs#L11-L25) is 8,192 bytes of keys and values combined before JSON escaping; use at most 2,048 for S3. Content types cannot contain ASCII controls. Invalid input returns `BucketError.InvalidMetadata` without replacing the object or creating a version. The profiled operations use the same checks.

Both metadata replacement methods enforce the map rules too. Older objects with previously accepted keys or values remain readable and can be corrected with a valid replacement. Duplicate names in a persisted JSON metadata object, including escaped equivalents, are corrupt records, not pair updates.

`replace_metadata_if_match(key, tags, revision)` atomically replaces the entire metadata map, returning new attributes. It preserves the content type, bytes and ETag, advances the revision, and fails with `PreconditionFailed` on a missing or changed object. It copies and verifies the body in 64 KiB chunks before publishing.

`Bucket.storage_class` defaults to `.Standard`. `UploadOptions.storage_class` can override it on a byte or stream upload. Read `attrs.effective_storage_class()` for the resulting class. These are local labels, not physical storage tiers. [Preview and explicitly apply lifecycle rules](CONDITIONS.md#local-lifecycle-execution) to change classes, expire live keys or clean up archived versions. Nothing runs on startup or on ordinary object access.

Bucket names start with a lowercase letter and use up to 63 lowercase letters, digits and dashes. Keys are UTF-8 up to 1,024 bytes; no absolute paths, backslashes, colons, ASCII control characters, or empty, `.` or `..` components. Operations require `std.sys.Fs` and `std.sys.Env` and fail with `BucketError`.

Use a private `SENKETSU_STORAGE` directory (default `.senketsu/storage`) on a local filesystem. Keep its parent directories trusted and stable; symlinks and `..` in the configured path are rejected. Keys are hashed into flat filenames, never used as paths. Bucket locks serialize mutations across processes. Header and bytes are flushed and renamed together; retained revisions use hard links and have no automatic expiry. Check [migration and rollback](CONDITIONS.md#migration-and-rollback) before enabling cleanup on existing data.

## Secrets

```blood
let key = senketsu.Secret { service: "billing", name: "ApiKey" }
let required = key.value()?
let optional = key.optional()?
```

The private example looks up `SENKETSU_SECRET_SERVICE_BILLING__ApiKey`. Use `scope: .Shared` or `scope: .Global` for `SENKETSU_SECRET_SHARED__ApiKey` or `SENKETSU_SECRET_GLOBAL__ApiKey`. These are separate environment namespaces, not access controls. Names are case-sensitive ASCII identifiers. Service names follow bucket naming, without consecutive or trailing dashes. `variable()` returns the exact environment key.

`optional()` returns `None` only for an unset variable; `value()` fails when unset. An explicitly empty string counts as set. Values are `std.Redacted<str>`: interpolation is redacted and there is no JSON encoder. Call `.expose()` only at the point of use. Requires `std.sys.Env`; failures are `SecretError`.

Those are low-level lookups. For validated per-service access, cached reads, optional deployment requirements and isolated unit overrides, use a [secret store](CONFIG.md#secrets).

## Typed JSON

```blood
@derive(std.Json)
pub struct Settings { pub limit: u64 }

let cfg: senketsu.Config<Settings> = senketsu.Config { path: "settings.json" }
let settings = cfg.get_validated() { s =>
    if s.limit == 0 { .Some("limit") } else { .None }
}?
```

`get()` decodes a fresh snapshot. `get_validated()` also checks application constraints; return the invalid field path or `None` on success. `ConfigError` includes the filename and, for JSON errors, a byte offset and the innermost field where available. Requires `std.sys.Fs`. Keep credentials out of the JSON file.
