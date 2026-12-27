# Opt-in local environment and secret files

These rules cover [local settings](../../docs/settings.md), not the SDK's
[typed JSON layers](settings.md). `service_env`, `Secret`, catalog and profile
checks run in Blood with synthetic inputs. The Bash and Bun decisions are
models, not executions of those programs. No host dotenv or secret files are
read. [Loader](../../tests/settings.sh) and [watch](../../tests/settings-watch.sh)
scenarios exercise the actual tools.

The models use two services, one shared spelling of a private key, four optional
layers, absent/empty/set overrides, representative syntax and boundary sizes.
Assignment lengths use ASCII lines; expanded values and stdin include multibyte
UTF-8. JSON objects represent parsed TOML tables, not a TOML grammar.
File types, ownership, canonical paths, parser results, Git, descriptor I/O and
process replacement are effect observations. Assume trusted ancestors, stable
inputs during a read, cooperating checkout writers and successful cleanup.
The two-writer model admits a separate edit before the final comparison, not
arbitrary races after it, crashes or disk durability. The watcher models observed
edits, not reliable event delivery or rollback after application startup.
Scoped variables in one app process are names, not an access-control boundary.

| Rule | Source | Contract |
| --- | --- | --- |
| environment-opt-in | bin/senketsu:122 | Only run opts into dotenv injection; an explicit root beats an inherited root and survives detach, while missing or option-like operands fail. |
| environment-local | bin/settings:8 | Loading local files, listing and editing require self-hosted loopback development, the default data mode and neither runtime nor preview host set. |
| environment-preflight | bin/senketsu:396 | Require a compiled and checked catalog before loading; secret operations neither consume stdin during preparation nor provision or launch an app. |
| environment-root | bin/settings.mjs:255 | The resolved root must be a real directory at or below the checkout, never a prefix sibling or symlink. |
| environment-catalog | bin/settings.mjs:50 | Require a valid app, unique nonreserved service slugs and well-named private or explicit app-wide secret declarations. |
| environment-mapping | bin/settings.mjs:78 | A matching manifest must bind each service exactly once to distinct, nonoverlapping relative directories; without one use optional service-name directories, not catalog metadata. |
| environment-file | bin/settings.mjs:21 | Only absence skips an optional file; reject unreadable files, symlinks, nonregular files, size changes, excessive size, NUL and malformed UTF-8. |
| environment-private | bin/settings.mjs:29 | Both user secret files need current ownership, one link and no group or other access. |
| environment-assignment | bin/settings.mjs:241 | Require a unique APP_ assignment per file and at most 8192 characters per assignment line; skip comments and blanks. |
| environment-interpolation | bin/settings.mjs:205 | Single quotes are literal; bare and double-quoted references expand once from earlier file values, never host, future or executable expressions. |
| environment-secret-reference | bin/settings.mjs:220 | Only a service layer can expand its own present TOML key, never a sibling, app-wide or shell secret. |
| environment-limits | bin/settings.mjs:245 | Bound each file's expanded values to 64 KiB and additional framed environment entries together to 256 KiB, excluding inherited entries. |
| environment-layers | bin/settings.mjs:295 | Apply app base then local, copying that result for each service's base then local without leaking service-only keys. |
| environment-shell | bin/settings.mjs:296 | Scoped shell values beat app shell values, both beat file values even when empty, and shell-only app keys are not projected. |
| environment-service-name | sdk/storage/settings.blood:80 | Reject invalid service slugs and names outside the bounded uppercase APP_ grammar before lookup. |
| environment-service-lookup | sdk/storage/settings.blood:86 | Read the exact tagged override then the app key only on absence; preserve empty and return the selected variable's encoding error without fallback. |
| environment-service-redaction | sdk/storage/settings.blood:86 | Both lookup paths return redacted values whose ordinary formatting conceals the selected text. |
| environment-secret-table | bin/settings.mjs:111 | Accept only valid TOML service or shared tables containing declared case-sensitive secret names and NUL-free strings. |
| environment-secret-binding | bin/settings.mjs:288 | Project file secrets only to their declared scope, preserving exact shell bindings, empty strings and absence. |
| environment-secret-cli | bin/senketsu:101 | Require the exact list or set operands with a nonempty root; accept only the missing filter on list and no value argument on set. |
| environment-list | bin/settings.mjs:132 | Report identities, optional selector metadata and environment, file or missing source in that order; missing-only omits every configured key. |
| environment-missing | bin/settings.mjs:139 | After emitting the list, missing-only exits 1 for any missing applicable declarations, otherwise 0; ordinary listing succeeds even with missing declarations. |
| environment-set | bin/senketsu:402 | Edit only a declared target on noninteractive input and, in Git checkouts, only if ignored and untracked. |
| environment-stdin | bin/settings.mjs:151 | Accept up to 64 KiB of NUL-free UTF-8, including empty input, removing exactly one final LF or CRLF. |
| environment-edit | bin/settings.mjs:172 | Edit just the target quoted assignment or insert it, preserving sibling entries and comments; reject complex edits, failed round trips and oversize results. |
| environment-lock | bin/senketsu:407 | Serialize competing checkout writers through the read and replacement so successful disjoint edits survive in either order. |
| environment-atomic | bin/settings.mjs:189 | Publish only a complete private staged write after sync and source recheck; failures discard staging without replacing the destination. |
| environment-export | bin/settings:22 | Only a fully received, successful candidate reaches the app child by NUL-delimited assignments; no partial export to the runner or its other children. |
| environment-errors | bin/settings.mjs:307 | Diagnostics use fixed locations and reasons or a generic failure, never input values or raw parser exceptions. |
| environment-watch-inputs | bin/senketsu:382 | With a settings root, watch dotenv layers and user TOML by path, inode and change time, excluding pruned directories and unrelated files. |
| environment-watch | bin/senketsu:535 | Settings-only changes reuse a clean binary; failed builds and loads retain pending source work for the next observed change. |
| environment-reload | bin/senketsu:547 | A rejected load preserves the running app and settings; valid changes replace the snapshot from scratch, including deletions. |
