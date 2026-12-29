# Settings and secrets

Use synthetic environment entries and in-memory file snapshots. The caller owns the
directory and serializes reload; no assertion about synchronizing files or processes,
or how a caller handles an explicitly exposed secret.

Secret models cross five environment types, exact and unknown names, finite
glob and syntax classes, declared grants, configuration states and two isolated
test stores. They call the Blood parser, catalog, stores and readers. CLI
literal extraction, file overlays and package projection are decision models,
not proofs of the compiler, Bun, shell, TOML, jq, task scheduling or host I/O.
The native HTTP, parallel and CLI scenarios exercise those boundaries separately.

| Rule | Source | Contract |
| --- | --- | --- |
| settings-secret-name | sdk/storage/settings.blood:48 | Invalid service and secret identifiers cannot select environment entries. |
| settings-secret-scope | sdk/storage/settings.blood:57 | Private, shared and global keys remain distinct; lookups never fall back across scopes. |
| settings-secret-required | sdk/storage/settings.blood:90 | Missing required secrets fail except in explicitly local or test mode. |
| settings-secret-optional | sdk/storage/settings.blood:75 | Optional lookups distinguish unset from empty and reread current values. |
| settings-secret-encoding | sdk/storage/settings.blood:67 | Invalid encoding is not treated as absence or an empty secret. |
| settings-secret-redaction | sdk/storage/settings.blood:72 | Interpolated secret values never expose their contents. |
| settings-env-types | sdk/storage/envset.blood:102 | Five canonical type selectors match only the target type; deployed excludes local and test even when a name resembles a type. |
| settings-env-algebra | sdk/storage/envset.blood:145 | Difference associates left and binds above intersection, then union; complement, commas and parentheses compose without skipping invalid operands. |
| settings-env-names | sdk/storage/envset.blood:30 | Exact names do not expand patterns; star and question mark in glob arguments consume Unicode scalars, including zero scalars for star. |
| settings-env-unknown | sdk/storage/envset.blood:107 | Unknown names are conservative, except when known covered, type-excluded or an all-matching pattern is negated. |
| settings-env-syntax | sdk/storage/envset.blood:172 | Reject invalid selectors, malformed quoting, empty arguments, excess nesting or length and trailing input. |
| settings-secret-declaration | sdk/storage/secrets.blood:49 | Reject ambiguous app identities in either order, private owners on app declarations and malformed or misplaced selectors. |
| settings-secret-tags | sdk/storage/secrets.blood:40 | Tags have unique, bounded and nonreserved keys, restricted values and a count limit. |
| settings-secret-reader | sdk/storage/secrets.blood:241 | A registered reader needs a matching private owner and grant, a shared grant or a global declaration; handle requirements cannot drift. |
| settings-secret-admission | sdk/storage/secrets.blood:144 | Only selected deployed optional secrets must be present before use; empty and malformed bytes are present. |
| settings-secret-target | sdk/storage/secrets.blood:186 | The implicit target is production; local and test targets require explicit local loopback development. |
| settings-secret-startup | sdk/server.blood:42 | A matching missing optional secret rejects ordinary serving without printing a value, but not catalog inspection or a repaired launch. |
| settings-secret-workload | sdk/storage/secrets.blood:222 | Workload targets accept deployed types only, map ephemeral to preview and limit private and shared requirements to hosted readers. |
| settings-secret-snapshot | sdk/storage/secrets.blood:260 | Cache a successful lookup, including optional absence and explicit local defaults, across reads but not across restarts; retry strict failures. |
| settings-secret-source | sdk/storage/secrets.blood:110 | Missing, unreadable and invalid UTF-8 are distinct; failed file reads do not poison recovery. |
| settings-secret-override | sdk/storage/secrets.blood:252 | Both handle types accept test overrides only from an authorized unit store; system and normal stores reject mutations. |
| settings-secret-isolation | sdk/storage/secrets.blood:262 | A test override shadows a held base value, never a sibling test, and invalid bytes fail at read until replaced. |
| settings-secret-diagnostics | sdk/storage/secrets.blood:285 | Neither formatting a value or error nor encoding declarations exports loaded bytes. |
| settings-secret-literals | bin/discover.mjs:154 | Source bindings require literal options and known constants; only optional bindings accept selectors and only app scopes may cross service boundaries. |
| settings-secret-layers | bin/settings.mjs:265 | Test user files override committed placeholders, then local user files; empty values win, malformed inputs fail closed and ordinary runs exclude test files. |
| settings-secret-projection | bin/package.jq:128 | Only granted workloads receive shared keys, all workloads receive global keys, and private names retain the service prefix. |
| settings-secret-filter | bin/settings.mjs:124 | Missing-only reports include absent required and matching optional declarations only, never a present empty value. |
| settings-secret-run | bin/settings:9 | Local and test file loading must reject explicit target names or types belonging to a different environment; run never replaces an explicit selection. |
| settings-secret-transport | sdk/workloads/deployment.blood:204 | Alternate runtime metadata must select identical requirements through Deployment.load and Workload.load, including recovery when an absent value becomes present. |
| settings-file | sdk/storage/settings.blood:118 | Required typed files must read, decode and pass validation; invalid snapshots are not returned. |
| settings-layer-path | sdk/storage/config.blood:25 | Layer names and environment selection cannot escape their configured directory. |
| settings-overrides | sdk/storage/config.blood:32 | User overrides are local only; deployed overrides are refused in local and test modes. |
| settings-precedence | sdk/storage/config.blood:42 | Base, kind, named environment and allowed override apply in order; only missing optional files are skipped. |
| settings-layer-limit | sdk/storage/config.blood:131 | Linked, nonregular, oversized and malformed layers cannot be treated as missing. |
| settings-layer-validation | sdk/storage/config.blood:108 | Each layer must be a valid typed object even if a later override would mask it. |
| settings-merge | sdk/storage/config.blood:64 | Objects merge recursively, arrays and scalars replace, null deletes, duplicate or excess object members fail. |
| settings-final-validation | sdk/storage/config.blood:144 | The fully merged snapshot must decode and satisfy cross-field validation. |
| settings-reload | sdk/storage/config.blood:166 | Failed or equivalent reloads preserve the last valid snapshot; subsequent valid changes commit without altering owned copies. |
