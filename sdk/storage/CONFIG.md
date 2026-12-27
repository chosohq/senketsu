# Typed configuration and scoped secrets

Use `Config<T>.get()` or `.get_validated(...)` for a required single JSON file. For layered settings, open a `ConfigLayers` source **before serving requests**. Propagate startup errors instead of falling back to unvalidated settings.

```blood
@derive(std.Json, std.Eq)
@std.Json(deny_unknown_fields)
pub struct Limits {
    pub maximum: u64 = 100,
    pub burst: u64 = 5,
}

@derive(std.Json)
@std.Json(deny_unknown_fields)
pub struct LimitsPatch {
    pub maximum: Option<u64>,
    pub burst: Option<u64>,
}

priv fn invalid_patch(p: LimitsPatch) -> Option<str> {
    if p.maximum == .Some(0) { return .Some("maximum") }
    .None
}

priv fn invalid_limits(s: Limits) -> Option<str> {
    if s.burst > s.maximum { return .Some("burst") }
    .None
}
```

```blood
let source = senketsu.ConfigLayers {
    directory: "services/shop",
    name: "limits",
    environment: .Local,
    environment_name: "west",
}
let live = source.open(invalid_patch, invalid_limits)?
let before = live.get()
```

`open` and `reload` need `std.sys.Fs` and fail with `ConfigError`. The two noncapturing functions name an invalid field or return `None`. The first accepts the partial wire type; use optional fields, including optional nested patch types, so layers can omit or delete individual keys. Validate constraints on supplied values here. The second checks the complete typed value, including required fields, defaults and cross-field rules. Use `@std.Json(deny_unknown_fields)` on both types and nested records to reject typos. Never put credentials or field values into a validator's error message.

## Resolution order

Choose the service directory for private settings or the application directory for app-wide settings. It must exist. For the example above, the SDK applies the following **optional** JSON objects, in order:

1. `limits.config.json`
2. `limits.local.config.json` (`local`, `test`, `development`, `preview` or `production`)
3. `limits.@west.config.json` (only with `environment_name`)
4. `limits.user.config.json` (only `.Local`); for `.Development`, `.Preview` and `.Production`, use `deployed_override` instead, an optional JSON **string** provided by the host. `.Test` uses neither. Supplying a deployed override in local or test mode is an error.

Objects merge recursively. Arrays and scalar values replace earlier values. A JSON `null` member removes the key, so decoding the final result restores its Blood field default, sets an absent `Option` to `None`, or fails if the key was required. A list is replaced intact, not interpreted as a list of patches. Each file is independently decoded as the patch type, even if a higher layer would hide the mistake. Errors identify the failing file or, for the combined document, `limits.<merged>`; offsets refer to that document.

Keep directories and ancestors trusted and stable. Config names follow the catalog's identifier rules; environment names start with a lowercase letter and use lowercase ASCII letters, digits or dashes (up to 63 bytes). Layers are limited to 256 KiB each and 1,024 members per patch object. File reads reject nonregular files and final-component symlinks. Only missing layers are skipped. Keep developer overrides out of version control and deployment images. The SDK does not parse TOML, discover manifests or fetch platform values.

## Reload

Call `live.reload()` from the owner when notified of an edit. It rereads from scratch, runs the same validation as startup and only then replaces the snapshot. It returns `true` on a change (`std.Eq`), `false` on an equivalent result. On error, handle `ConfigError` and continue using the last good value. The host decides when to check and which listeners to notify; this API does not start a watcher or change the CLI's process restart behavior.

`live.get()` returns an owned clone; `before` above remains usable across reloads. For a short read with no copy or disk access, borrow `live.current()` and finish that borrow before reloading. Reload requires exclusive access. Give workers owned snapshots; changes are not broadcast across processes. Publish files by atomic replacement and coordinate multi-file changes externally.

## Secrets

Resolve `Secret { service: "shop", name: "ApiKey" }` once at startup and retain its redacted result separately from live config. `value()` is strict, as are `value(.Development)`, `value(.Preview)` and `value(.Production)`. **Only** `value(.Local)` and `value(.Test)` turn a missing key into an empty redacted string; no process variable activates this behavior. Invalid names and encoding still fail. `optional()` is an extension that distinguishes unset (`None`) from configured empty (`Some`), in every mode. Reject empty strings separately if the application requires a nonempty credential.

Service, shared and global environment keys are disjoint; there is no fallback between them. In tests provide `std.sys.Env.Test` and override just the desired `secret.variable()?` with fake data. A new lookup reads the supplied environment again; there is no ambient cache. Interpolation of a `std.Redacted<str>` hides the value. Never log its exposed contents.
