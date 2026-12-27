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

Use the [two-service alerts app](../../examples/alerts/main.blood) for a complete example. Keep credentials out of the config document. A declaration contains only metadata:

```blood
fn mail_key() -> senketsu.Secret {
    senketsu.Secret { name: "Key", service: "mail" }
}

fn webhook() -> senketsu.OptionalSecret {
    senketsu.OptionalSecret {
        name: "Webhook", scope: .Shared, description: "Alert destination",
        tags: ["team:mail"], required_in: "production | name(stage)",
    }
}
```

Add `mail_key().resource()` and `webhook().resource()` to `Catalog.resources`. A private key belongs to exactly one service. Another service may declare an independent key of the same name. `.Shared` and `.Global` omit `service` and reserve their name across the app. Include `ResourceUse { kind: "secret", action: "read", ... }` for each reader. A global key is available to every service even without a use. These are SDK checks, **not** isolation from arbitrary code with raw access to the process environment.

Provide `senketsu.SecretSource.Environment` alongside `std.sys.Host` and keep one store for the lifetime of the process. Pass only the service reader to application code. For a packaged process use `workload.secrets(plan)?` with the loaded `Workload` rather than the whole plan. For an unpackaged process:

```blood
let store = plan.secrets(senketsu.SecretTarget.current()?)?
defer store.close()
let mail = store.service("mail")?
let key = mail_key().read(mail)?
let destination = webhook().value(mail)?
```

`Secret.read` requires a value. Only explicit `.Local` and `.Test` targets default an absent required key to `""`. `OptionalSecret.value` returns `None` when unset, `Some` for a configured empty string. A deployment requirement is a **presence** check, not a nonempty or UTF-8 check. Check nonempty yourself if needed. Both APIs decode UTF-8 on first read, return `std.Redacted<str>` values, and report typed `SecretError` failures without logging contents. Handle failures at the call boundary rather than trapping the process. Never log `.expose()`. A successful result, including absence, stays fixed until a new store is created; failed reads are retryable. Returned snapshots are owned, not references into a rotating backing buffer.

For a non-server reader of a mounted directory, provide `senketsu.SecretSource.Directory(root)` instead for both creation and reads. Files use the exact variable names, with no trimming. Keep the directory trusted. A missing file is absent; links, nonregular files and files over 64 KiB fail. No fallback between sources or scopes. Automatic server admission uses environment bindings.

### Deployment selectors

`required_in` defaults to `"none"` and is valid only on `OptionalSecret`. Use `senketsu.env.PRODUCTION`, `DEVELOPMENT`, `PREVIEW`, `LOCAL`, `TEST`, `DEPLOYED`, `ALL`, `NONE` (each qualified with `senketsu.env.`), or a literal. These are the newer [documented Encore selectors](https://encore.dev/docs/rs/primitives/secrets#requiring-optional-secrets-in-specific-environments-required_in), not part of the [2.0.6 required-only API](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/secrets.rs).

* `production`, `development`, `preview`, `local`, `test` are distinct. `deployed` selects the first three. `type(production, development)` is a union of canonical types. `prod`, `dev` and `ephemeral` are not selector aliases. Workload metadata `ephemeral` maps to `preview`.
* `name(stage, qa)` matches exact names. `name(glob:'pr-??', glob:'eu-*')` uses `?` for one Unicode scalar and `*` for any number. Names are case-sensitive. Quote names containing punctuation.
* From strongest to weakest: prefix complement `~`, left-associative difference `~`, intersection `&`, union `|` or `,`. Parentheses override precedence, e.g. `deployed & (production, name(stage)) ~ name(sandbox)`. Both sides must parse. The parser bounds inputs at 4096 bytes and recursion at 64 expression frames.
* `SecretTarget { environment: .Development, name: "stage" }.matches(expression)?` uses the same Blood parser as discovery and startup. An unknown name (`""`) conservatively includes possible matches; the optional second argument lists already-covered exact names. Default environment is production. For unpackaged launches supply `SENKETSU_ENV_TYPE` and `SENKETSU_ENV_NAME` (a service-style slug). The runner explicitly selects local/test for loopback development. Naming a nonlocal target `local` does not make it local.

`configure` validates declarations even for `plan`, then checks selected optional keys before serving; `Workload.load` checks the hosted slice. In local and unit test mode `required_in` informs missing-key checks but does not change `None` reads. See [local files and offline checks](../../docs/settings.md#service-secrets).

### Tests and compatibility

Create `let store = plan.test_secrets()?` and `defer store.close()` **inside each unit test**. `store.service("mail")?.set_secret(webhook(), "synthetic")?` and byte slices such as `b"synthetic"` override either handle before its next scoped read. Test readers and their scoped tasks share overrides only within that store; held results do not change. Use `plan.secrets(SecretTarget { environment: .Test })` for a system process: like all non-unit stores it refuses per-test mutation. The unit store is explicit; there is no process-global test ID, environment mutation or destructor that must run on a trap.

Existing low-level `Secret.value()` still reads its own environment variable on each call and remains strict by default. Only explicit `value(.Local)` or `value(.Test)` defaults absence to empty; no process variable changes that behavior. `Secret.optional()` still distinguishes unset and empty. These raw APIs do not share a store's cache or overrides. Use `Secret.read(reader)` when adopting scoped reads or testing handlers. Typed config reload, managed vault storage and platform sync are separate from this API.
