# Typed configuration in a local Blood app

The [configs example](../../examples/configs/README.md) is a runnable
HTTP service and worker. This guide describes the installed application
CLI and `senketsu.config`, not the older [storefront settings
adapter](../storage/CONFIG.md). They do not share a watcher or a cache.

## Declare a value

Put a typed, zero-argument binding in the service's Blood package. The
compiler identifies the SDK symbols and callers. Discovery reads the
binding, its return type and literal options from those definitions.
Keep the constructor in that binding and call methods on the binding
directly. Pass a snapshot or a bound handle to other code instead of
passing the declaration around.

```blood
@derive(std.Json)
pub struct Checkout {
    pub max_items: u32 = 50,
    pub timeout: senketsu.config.Duration,
    pub promo: Option<str>,
    pub api_key: senketsu.secrets.Secret,
}

pub fn payment_key() -> senketsu.secrets.Secret {
    senketsu.secrets.Secret.new("PaymentKey").description("Authorizes payments")
}

pub fn checkout() -> senketsu.config.Config<Checkout> {
    senketsu.config.Config.new<Checkout>("checkout")
        .min("max_items", 1u32).max("max_items", 500u32)
        .secret("api_key", "PaymentKey").tag("team", "orders")
}
```

Add `checkout.config.toml` in that service's directory:

```toml
timeout = "1m30s"
```

`max_items` comes from the Blood field default. `promo` is absent.
`api_key` is a handle, not a value to put in that file. The field and
the standalone declaration refer to the same process secret.

* The default scope belongs to the containing service. Two services can
  own different `checkout` values. Use `orders.checkout` to disambiguate.
* `.shared()` puts the files in the app root. Only services that read
  the config are granted it. A read grants the referenced secrets too.
* `.global()` puts the files in the app root and grants every service
  access without recording a per-service read. `name()` alone never
  grants access. Every declaration of a name must agree on its scope.
  Secrets must be declared separately, with exactly the config's scope.
* Tags and source locations are available to [policy](../../docs/local-policies.md).
  Use `senketsu discover ROOT --locations` to inspect the reader graph.
  Origins in `config show` refer to value files, not source declarations.

Use owned `std.Json` values. Discovery lowers booleans, strings, integer
types through 64 bits, `f32`/`f64`, `std.json.Value`, collections with
string map keys, `Option` fields, derived structs and enums, nested
types, type parameters, renames, defaults, flattening and transparent
structs. The wire shape is **Blood's** derived JSON, not a Rust memory
layout. Unknown fields are errors. Use `min`/`max`, `min_len`/`max_len`,
`min_items`/`max_items`, `pattern` and `secret` with literal serialized
field paths. Unsupported shapes fail during discovery, including a
nullable root or a secret below a collection, enum or recursive path.
`senketsu.config.Duration` accepts decimal sequences in `ns`, `us`, `µs`,
`ms`, `s`, `m` and `h`; config files have a signed 64-bit nanosecond
ceiling. JSON serialization truncates to whole microseconds.

## Resolve, validate and edit

Run the following commands inside a selected application with the installed
binary on `PATH`. Each layer can be TOML or JSON, never both. Merge order
is base, type, exact name, user. For example:

```text
checkout.config.toml
checkout.local.config.json
checkout.@local.config.toml
checkout.user.config.toml
```

Object members merge recursively, arrays replace, and a JSON null member
deletes the key from all lower layers. Each layer must be valid even when
overridden. Missing required fields are allowed in partial objects but not
in array elements. The complete value is checked after merging.

| Command | Meaning |
| --- | --- |
| `senketsu config list --json` | Local layer files and per-config validity; listing an invalid value still succeeds. |
| `senketsu config show checkout --json` | Current resolved value, layers, positions and omitted defaultable fields. Validity controls the exit status. |
| `senketsu config show checkout --env west` | Local type, name `west`, user enabled. A name does not select its type. |
| `senketsu config show checkout --env-type production` | Production type, no implicit name, no user file. `--user` or `--no-user` overrides the default. |
| `senketsu config validate` | Check all five unnamed types, then named overlays across development, preview and production. Use explicit selectors for a single target. Diagnostics, not just per-key validity, determine success. |
| `senketsu config validate checkout --value-file trial.json --layer` | Check one partial file; omit `--layer` to require a full value. Do not combine with environment flags. |
| `senketsu config schema checkout` | Print the value schema. `--url` prints the daemon's loopback editor URL; `.value.json` selects whole-value checking. |
| `senketsu config link --check` | Report whether links need updating. Omit `--check` to update directives. |
| `senketsu config set checkout max_items 20` | Edit the user layer. Use `--base`, `--env-type TYPE` or `--env NAME` for other layers. Parse as JSON when possible; `--string` forces text. |
| `senketsu config unset checkout /max_items` | Remove from this layer so the lower value or code default applies. Dotted paths, indexes and JSON pointers are accepted. |

Edits check the changed layer before a sibling-file replacement. No holes
in arrays or nulls in TOML. A successful edit can **still** leave a
merged value invalid, for example after removing its only required field.
Check diagnostics after the write. Keep `*.user.config.*`, `.env.local`,
`secrets.user.toml` and `secrets.test.user.toml` out of version control.

## Runtime and subscriptions

Call `senketsu.initialize()` once at startup. Provide
`senketsu.config.Runtime.Local(process)` around the service's work. Under
Blood's structured concurrency, fork `senketsu.config.Runtime.watch(stop)`
inside that scope. One task polls the process live file every 500 ms;
the process continues to use its startup schema and grants. See
[main](../../examples/configs/configs/main.blood) and
[worker](../../examples/configs/configs/dispatch/main.blood) for shutdown,
task joining and subscriber setup.

`checkout().get()` returns an owned snapshot. Hold it through a request.
For shared reads, keep `checkout().bind()`, call `handle.get()` for a
`std.sync.Shared<Checkout>`, `release()` each snapshot and `close()` the
handle when finished. `subscribe()` records the current revision before a
task starts. `changed()` takes the next observed value; `on_change(stop)`
runs the callback loop. There is no initial callback. Fast changes may
coalesce. Never assume a transaction across declarations or processes.

Three views matter during a bad edit:

1. The CLI shows today's files, including their errors.
2. Run remembers the latest merge **and** the last valid value for each
   declaration. Only the good vector goes to the private live file. A
   broken checkout setting cannot block a valid flag.
3. A running process accepts only changes valid for its own startup
   schema. A new process gets the last valid value or, if none exists,
   the latest merge. Malformed text can leave a valid lower value. An
   invalid merged value fails initialization before readiness. Repairing
   a cold failure permits the next request to start it.

`--watch=false` disables code replacement, not value changes. Malformed
source or dotenv files suspend value updates until parsing recovers.
`status --json` separates config diagnostics, structural errors and
unit state. A failed main replacement can leave a previous build serving
while a new worker runs.

## Environment, secrets and test isolation

Precedence is app `.env`, app `.env.local`, service `.env`, service
`.env.local`, then the client's environment. Expansion uses earlier
lines in the **same directory**, not the shell or parent directory.
`${secret:PaymentKey}` requires an applicable declaration. A missing
credential omits the assignment. Runtime control variables are reserved.

`senketsu secret set orders.PaymentKey` reads a hidden prompt or stdin.
Use the bare name for app-wide secrets, or `--service orders PaymentKey`
for the service's own. The local file has `[orders]` and `[shared]` tables
and is written with mode 0600. `secret list --user --missing` checks key
presence, not whether the value is empty. `secret list --json` includes
declaration locations and presence, never values. Filter by name,
`--service` or `--app`. `secret unset orders.PaymentKey` removes the
stored key even after its declaration has gone. An unset local secret
reads as an empty string; an
`Option<senketsu.secrets.Secret>` field is absent if not configured at
startup. Values never go in discovery, config output or the live file.
Do not print a resolved secret or the launch environment. The local
gzip/base64 envelope is **not encryption** and grants are SDK selection
rules, not physical isolation between local processes.

Rotation marks the service stale; it does not replace the values held by
active processes. Restart to adopt the new generation. A fresh one-off
sees the new values immediately:

* `exec -- PROGRAM ...` uses `local@local` with user overrides. It leases
  Run for discovery but does not subscribe to live values.
* `test -s orders -- PROGRAM ...` uses `test@test`, never user config
  overrides. Test credentials overlay Run in order `secrets.test.toml`,
  then `secrets.test.user.toml`. Only service-targeted Test receives
  resolved secret templates in its command environment.
* Both refuse invalid current config. For isolated Blood test overrides,
  provide `senketsu.config.Runtime.ServiceTest` inside `Runtime.Local`.
  `senketsu.testing.set_config` checks a whole replacement immediately.
  `senketsu.testing.set_secret` replaces bytes by name for that test,
  including scoped forks. Neither writes a file or notifies other readers.

The reference is Encore Rust v2.0.6. The newer `config check` spelling,
`OptionalSecret`, `required_in` and `EnvSet` are not stable declarations.
This local development flow does not fetch platform credentials, enforce
cloud deployment requirements or package a release.
