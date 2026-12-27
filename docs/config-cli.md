# Inspect and edit typed configuration

Run `bin/senketsu config` (alias `configs`) from a trusted checkout after
`bin/senketsu setup`. Every command needs `--settings ROOT`, the same checkout
directory used for `run --settings ROOT`. Senketsu builds the selected app's
plan and the local Blood config tool; it doesn't launch services or contact
a daemon. As with [local settings](settings.md), this requires self-hosted
loopback development, without a preview host or runtime binding.

These commands use **declared typed configs**, not CLI preferences, `.env`,
legacy file-only configs, or secret values. Don't store credentials in config
files or pass them as arguments. Use `bin/senketsu secret` for secrets.

## Inspect

```sh
bin/senketsu config list --settings examples/shop
bin/senketsu config show orders.checkout --settings examples/shop --json
bin/senketsu config show orders.checkout --env-type production --env eu --no-user --settings examples/shop
bin/senketsu config schema orders.checkout --settings examples/shop
```

`list` (`ls`) reports local validity and source files, including invalid and
unresolved declarations. `--json` returns `configs` with each `config`, `valid`
flag and `files`. Use `SERVICE.NAME` for a private config; a bare name also
works when unambiguous. Private files live in the manifest's service directory
(or `ROOT/SERVICE` without a manifest). Shared and global files live at `ROOT`.

`show` prints the effective wire value, surviving fields' source file and
one-based line and column, and omitted top-level fields that default in code.
It doesn't execute application defaults or resolve secret handles. In JSON,
each `origins` entry has a JSON Pointer and a zero-based `layer` into `layers`.
Arrays are single values. An invalid config exits nonzero, with diagnostics
instead of the value.

File order is `NAME.config.toml`, `NAME.TYPE.config.toml`,
`NAME.@ENV.config.toml`, then `NAME.user.config.toml`. Any layer may instead
use `.json`; both formats at the same layer are an error. Objects merge by
field, arrays and scalars replace, and JSON `null` removes a field. Each file
must be a valid partial layer and the result must validate in full.

`--env-type` accepts `local` (default), `test`, `development`, `preview` or
`production`. `--env` selects a named overlay (a lowercase environment slug).
By default local and test also use names `local` and `test`; deployed types
use no name. `--user` and `--no-user` explicitly include or exclude the local
override, included by default only for local. These switches select files to
inspect; they do not change a running or deployed environment.

## Validate

```sh
bin/senketsu config validate --settings examples/shop --json
bin/senketsu config validate flags orders.checkout --env-type test --settings examples/shop
bin/senketsu config validate orders.checkout --value-file examples/shop/proposed.toml --layer --settings examples/shop
```

`validate` (also `check`) checks all declarations or the names supplied.
With no environment flags it checks each of the five types (user overrides for
local) and every named overlay. A name alone doesn't encode its deployed type:
it must resolve for at least one of development, preview or production. Any
environment flag selects one target with the same defaults as `show`.
`--value-file` checks a standalone checkout TOML or JSON file against exactly
one declaration, without environment flags or other layers. `--layer` allows
missing required fields in that file, not invalid values. Errors exit nonzero;
`--json` returns `valid`, `checked` and `diagnostics`.

## Edit

```sh
bin/senketsu config set orders.checkout max_items 100 --settings examples/shop
bin/senketsu config set orders.checkout promo.code 123 --string --base --settings examples/shop
bin/senketsu config unset orders.checkout max_items --settings examples/shop
```

Select one layer: `--user` (default), `--base`, `--env-type TYPE`, or
`--env NAME`. User overrides must be untracked and ignored by Git
(`*.user.config.*`). A new file follows the base format or defaults to TOML.
Values are JSON when parseable and strings otherwise; `--string` always stores
the literal. Use a dotted path, `rules[0].id` for an existing array, or a
JSON Pointer such as `/labels/a~1b` for special keys. `unset` removes the
entry so lower layers can apply. Use it rather than `null` in TOML.

The command validates the edited **layer** before replacing the file, so
you can build up required fields incrementally. Run `validate` to check the
complete result. Files must be regular, UTF-8, at most 256 KiB each; each
config request is limited to 32 MiB including JSON framing. Replacements use
a private sibling file, a final content check and a rename. Don't concurrently
modify the checkout from another writer; links apply per file, not as one
transaction.

## Editor links

`schema NAME` prints JSON Schema. `schema NAME --url` writes the current
schema under the checkout's `.senketsu/schemas/` and prints its local `file:`
URL. `link [NAMES...]` updates that cache and adds or refreshes `#:schema` in
TOML or the root `"$schema"` property in JSON. New files created by `set`
also get a link. `link --check` reports stale links or schemas and exits
nonzero without changing either. Re-link after moving the checkout or changing
the declaration. These URLs are machine-local; review them before committing.
