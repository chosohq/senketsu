# Local storage and settings

Use `provide { std.sys.Host }` at the application boundary. All three APIs use Blood's standard library only.

## Objects

```blood
let bucket = senketsu.Bucket { name: "files" }
let saved = bucket.upload("images/logo", bytes)?
let objects = bucket.list("images/")?
let data = bucket.download(saved.key)?
```

`upload` takes `[u8]`; `download` returns `Vec<u8>`. `attrs(key)` and each entry of `list(prefix)` expose `key`, `size` (bytes), `revision`, `etag`, `content_type`, and `metadata`. Listing is sorted by key; `list("")` returns all live objects. Use `exists(key)` and `delete(key)` to check and remove a key.

`upload_if_absent(key, bytes)`, `upload_if_match(key, bytes, revision)`, and `delete_if_match(key, revision)` fail with `BucketError.PreconditionFailed` if the condition is false. For custom attributes, use `upload_with(key, bytes, senketsu.UploadOptions { content_type: "image/png", metadata: tags })`, where `tags` is a `Map<str, str>`. The encoded header is limited to 64 KiB. Set `versioned: true` consistently on a bucket to retain replaced and deleted revisions for `download_version(key, revision)`.

Bucket names start with a lowercase letter and use up to 63 lowercase letters, digits and dashes. Keys are UTF-8 up to 1,024 bytes; no absolute paths, backslashes, colons, ASCII control characters, or empty, `.` or `..` components. Operations require `std.sys.Fs` and `std.sys.Env` and fail with `BucketError`.

Use a private `SENKETSU_STORAGE` directory (default `.senketsu/storage`) on a local filesystem. Keep its parent directories trusted and stable; symlinks and `..` in the configured path are rejected. Keys are hashed into flat filenames, never used as paths. Bucket locks serialize mutations across processes. Header and bytes are flushed and renamed together; retained revisions use hard links and have no automatic expiry.

## Secrets

```blood
let key = senketsu.Secret { service: "billing", name: "ApiKey" }
let required = key.value()?
let optional = key.optional()?
```

The private example looks up `SENKETSU_SECRET_SERVICE_BILLING__ApiKey`. Use `scope: .Shared` or `scope: .Global` for `SENKETSU_SECRET_SHARED__ApiKey` or `SENKETSU_SECRET_GLOBAL__ApiKey`. These are separate environment namespaces, not access controls. Names are case-sensitive ASCII identifiers. Service names follow bucket naming, without consecutive or trailing dashes. `variable()` returns the exact environment key.

`optional()` returns `None` only for an unset variable; `value()` fails when unset. An explicitly empty string counts as set. Values are `std.Redacted<str>`: interpolation is redacted and there is no JSON encoder. Call `.expose()` only at the point of use. Requires `std.sys.Env`; failures are `SecretError`.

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
