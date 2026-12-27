# Local app settings

Opt in with `bin/senketsu run [--redact] --settings ROOT [--watch | --detach [--port N]]`. For example, with the storefront:

```sh
bin/senketsu run --settings examples/storefront --watch
```

The root is an existing directory inside the checkout, relative to its top level or absolute. Use the same root as `SENKETSU_SOURCES` for a [discovered app](../codegen/discovery/README.md). The loader matches service roots from `senketsu.app.json` and `senketsu.service.json` to the compiled catalog. For an explicit catalog without a manifest, the service directories are optional `<root>/<service-name>` subdirectories. The catalog's `folder` field is dashboard metadata, not a filesystem path. `--detach` passes the selected root to the session through `SENKETSU_SETTINGS_ROOT`.

Without opt-in, no settings files are loaded by the runner. Only local loopback `run` injects them into a process, not `plan`, dashboard builds, tests, preview, packaged workloads or deployment. The app receives settings at launch; the runner doesn't export them into the shell, compiler or provisioning commands. Use synthetic data only.

## Environment layers

Each service starts with the app's `.env`, then `.env.local`, then its own `.env` and `.env.local`. Later files override earlier ones. Exported shell values win last, even when empty. For example:

| File under the settings root | Contents |
| --- | --- |
| `.env` | `APP_COLOUR=blue` |
| `.env.local` | `APP_COLOUR=green` |
| `reports/.env` | `APP_LABEL="reports-${APP_COLOUR}"` |
| `reports/.env.local` | `APP_COLOUR=red` |

The local runner starts one Blood process for the app. Read the app value with `std.sys.Env.var("APP_COLOUR")` (`green`) and the effective service value with `std.sys.Env.var("SENKETSU_ENV_SERVICE_REPORTS__APP_COLOUR")` (`red`). The same scoped key ending in `__APP_LABEL` holds `reports-green`. Other services get `green`, not the reports override or label. For `sales-west`, use `SALES_WEST` in the variable name. These separate names prevent accidental collisions; **they are not access controls** between services in one process.

An exported `APP_COLOUR` overrides that assignment in all services; an exported `SENKETSU_ENV_SERVICE_REPORTS__APP_COLOUR` wins specifically for reports. Only keys assigned in files are projected into service variables. Neither shell setting changes the expansion of `APP_LABEL`.

In Blood, prefer `senketsu.service_env("reports", "APP_LABEL")?`. This looks up the service override first, then the app value, and returns `Option<std.Redacted<str>>`. An empty override wins; malformed UTF-8 is an error. Only call `.expose()` at the point of use, since values can contain secrets.

- Use one `APP_NAME=value` per line. Names must match `APP_[A-Z][A-Z0-9_]{0,58}`; no direct process, loader, SDK, database or port settings. A duplicate in one file is an error.
- Blank lines and `#` comments are allowed. Use single quotes for literal text. Unquoted and double-quoted values expand `$APP_NAME` and `${APP_NAME}` once, using only earlier assignments in that service's layers. No shell, command substitution, multiline dotenv strings, escape sequences or host-environment expansion. Unknown references fail the load.
- Keep credentials out of dotenv files. Keep `.env.local` out of source control, including in subdirectories; verify your repository's ignore rules.

## Service secrets

Use an app-root `secrets.user.toml` owned by your user, mode `0600`. It is plaintext. For the example storefront's `reports` service:

```toml
[reports]
ReportsKey = "synthetic-example-only"
```

Alternatively, set a value over stdin. Use the same `SENKETSU_ENTRY` and settings root for all commands:

```sh
bin/senketsu secret list --settings examples/storefront --missing
printf '%s\n' 'synthetic-example-only' | bin/senketsu secret set reports.ReportsKey --settings examples/storefront
bin/senketsu secret list --settings examples/storefront
```

These commands compile the local catalog without starting the app. `list` reports the service, name and source (`environment`, `file` or `missing`), never the value. `--missing` lists **all** unconfigured declarations and exits with status 1 if any are missing, 0 if none are missing. It doesn't infer which are optional. `set` accepts UTF-8 from a pipe or file, removes one final line ending, and permits empty input. It validates the declaration, requires the destination to be ignored and untracked in Git checkouts, and replaces the file atomically. Concurrent CLI writes in one checkout are serialized. Use simple `[service]` tables and one quoted assignment per line for automatic edits. Edit more complex TOML manually. Never put real credentials in command arguments or shell history.

The catalog must declare a private `secret` with that exact service and case-sensitive name. Another service can declare its own `ReportsKey` without sharing this value. Blood's `senketsu.Secret { service: "reports", name: "ReportsKey" }` reads `SENKETSU_SECRET_SERVICE_REPORTS__ReportsKey`. An exported variable with that exact name takes precedence. Missing keys stay unset, distinct from explicit empty strings. The application chooses whether to accept either; see [SDK secret semantics](../sdk/storage/CONFIG.md#secrets). For example, the storefront rejects a configured empty `ReportsKey`.

A service dotenv value can reference its own earlier TOML assignment as `${secret:ReportsKey}`. This syntax cannot read shell secrets, another service's table, or an undeclared key. Like other file references, it expands **before** shell overrides; prefer `Secret` for redaction and to honor shell-provided credentials. Treat interpolated variables as sensitive. There is no shared/global file fallback, secret sync, test-secret fallback or credential storage service.

## Reload and verification

With `--watch`, an environment or secret edit automatically restarts the local app process without rebuilding the binary. The loader resolves the files from scratch, so deleting an assignment restores the lower layer or removes the variable. A rejected settings load leaves the previous process running. Application-level startup failures after the restart are not rolled back. Restart the session for changes to the invoking shell. This is separate from [typed JSON configuration](../sdk/storage/CONFIG.md), whose `LiveConfig.reload()` validates a new snapshot without replacing the process.

Keep the checkout and directory ancestors trusted. Use regular UTF-8 files without NUL bytes, not links. Each settings file and its expanded values are limited to 64 KiB, dotenv assignment lines to 8,192 characters, and the combined additional environment to 256 KiB. Publish edits by atomic replacement. Errors report a location or category, never the input values.

Run `bin/senketsu setup`, `bash tests/settings.sh` and `bash tests/settings-watch.sh` with Bun 1.5.0. The tests compile Blood fixtures in temporary checkouts and exercise the launch helper, precedence, service secrets, safe edits, startup failures and replacement snapshots without a database or cloud account.
