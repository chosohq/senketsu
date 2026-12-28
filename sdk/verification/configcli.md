# Typed config commands

The [command guide](../../docs/config-cli.md) and
[scenarios](../../tests/config-cli.test.mjs) cover the local developer CLI.
The resolution, source mapping, standalone validation, edit and link models run
the production Blood decisions. They use a required bounded integer, optional
text, an array and a secret binding, with representative JSON and TOML files.
Exhaustion is over the specified masks, input classes and failures, not every
schema, parse tree, string, app size or possible edit.

The other models describe the Bash/Bun decisions, not equivalence proofs for
those programs. Filesystem, Git, process and editor effects are observations:
assume trusted ancestors, stable reads, serialized CLI writers and cleanup.
They do not establish crash durability, independence from arbitrary concurrent
filesystem changes, or editor support. The [environment rules](environment.md)
cover the shared local, folder, encoding and regular-file checks.

| Rule | Source | Contract |
| --- | --- | --- |
| configcli-local | bin/config:5 | Commands require local development, explicit checkout settings and no preview or runtime host. |
| configcli-owner | bin/config.mjs:59 | Only typed declarations are selectable; qualification disambiguates service owners and app-wide keys address the root. |
| configcli-selectors | bin/config.mjs:50 | A write selects exactly one base, type, named or user layer, defaulting to user; conflicting selectors fail. |
| configcli-list | sdk/storage/config_cli.blood:109 | List classifies local resolution and returns file names without any wire values. |
| configcli-layers | sdk/storage/config_cli.blood:86 | Base, type, name and enabled user files merge in order regardless of directory order; unmatched files are excluded. |
| configcli-invalid | sdk/storage/config_cli.blood:100 | Invalid lower layers, duplicate active formats and incomplete merged values suppress output, even when overlaid. |
| configcli-origins | sdk/storage/config_cli_sources.blood:123 | Provenance names the winning layer and one-based source line for each surviving leaf, not removed ones. |
| configcli-broad | sdk/storage/config_cli.blood:120 | Broad validation checks all five types, local user files and named overlays; focused validation excludes inactive layers. |
| configcli-named | sdk/storage/config_cli.blood:128 | A named overlay of unknown type is viable if any deployed type resolves it, not merely a local or test type. |
| configcli-file | sdk/storage/config_cli.blood:146 | Standalone validation requires one file, accepts a partial layer only when requested and still checks supplied fields. |
| configcli-secret | sdk/storage/config_cli.blood:69 | Rejected secret inputs never appear in list, show, validate or edit results or diagnostics. |
| configcli-path | sdk/storage/config_cli_edit.blood:3 | Edits decode nested keys, nonnegative indices and escaped pointer segments but reject malformed and metadata paths. |
| configcli-set | sdk/storage/config_cli_edit.blood:229 | Set interprets JSON or a literal string, rejecting type and constraint failures before returning any replacement. |
| configcli-json | sdk/storage/config_cli_edit.blood:30 | JSON edits replace only the requested span, append at the end of an array and refuse gaps or invalid traversal. |
| configcli-toml | sdk/storage/config_cli_edit.blood:185 | TOML edits preserve surrounding comments and unrelated entries, accept valid nested replacements and reject unrepresentable nulls. |
| configcli-table | sdk/storage/config_cli_edit.blood:119 | Replacing or appending an array of tables item retains siblings; gaps or scalar replacements fail. |
| configcli-unset | sdk/storage/config_cli_edit.blood:220 | Removing an override reveals the lower layer; absent paths are no-ops in both formats. |
| configcli-link | sdk/storage/config_cli_edit.blood:199 | A local schema link is idempotent and leaves the parsed value unchanged; invalid files do not yield a replacement. |
| configcli-schema | bin/config.mjs:145 | Plain schema inspection is read-only and cache publication requires a canonical directory; stale URLs serve the updated declaration after refresh. |
| configcli-check | bin/config.mjs:196 | Link checks report stale schemas or annotations without writing; a clean check succeeds. |
| configcli-lock | bin/config:17 | Writers serialize on a dedicated owned lock, not the checkout root held by live applications; symlinked or mismatched locks are refused. |
| configcli-write | bin/config.mjs:126 | Publication requires validation, safe user-file policy, a synced candidate and an unchanged original before replacement. |
