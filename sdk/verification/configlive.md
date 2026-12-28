# Typed config delivery

Exact finite input cases exercise the production Blood catalog, codecs,
resolvers, snapshot operations and test scopes. The delivery model schedules
an arbitrary sequence of reads, valid and invalid edits, subscriptions,
notifications and shutdown over two values, one held view and one subscriber.
It abstracts a successful poll into an edit, and scheduler progress into a
notification step. It proves safety, not time-to-delivery, the filesystem,
thread scheduling, source parsing, transport or liveness. The source,
ignore and runner rows model the corresponding decisions, not execution
of Bun, Git or Bash. The live tests cover the real processes separately.

| Rule | Source | Guarantee |
| --- | --- | --- |
| configlive-declaration | bin/discover.mjs:155 | Only literal identifiers with a named type and an unambiguous owner can produce a config binding. |
| configlive-schema-source | bin/discover.mjs:197 | The declaration carries the derived schema and tags, not values or invented broad types. |
| configlive-identity | sdk/storage/config_declarations.blood:39 | Private names may repeat across services but not mix with shared or global scopes. |
| configlive-uses | bin/discover.mjs:403 | Only private and shared reads contribute reader edges; grants and scopes admit only the correct services. |
| configlive-secret-binding | sdk/storage/config_declarations.blood:22 | Secret fields require matching declaration, scope, presence contract and reader grants. |
| configlive-secret-read | sdk/storage/config_declarations.blood:94 | Bound required and optional keys use scoped secret readers; omission, empty and present are distinct. |
| configlive-secret-redaction | sdk/storage/config_declarations.blood:105 | Wire data, catalog, invalid updates, secret handle serialization and diagnostics do not contain credentials. |
| configlive-access | sdk/storage/config_runtime.blood:95 | A second holder of an app config must be authorized for the same declaration. |
| configlive-sources | bin/settings.mjs:298 | File readers are restricted to matching local or test targets; deployed sessions do not accept local file settings. |
| configlive-order | sdk/storage/config_files.blood:82 | Mixed formats follow base, type, name, personal or deployed precedence; no personal overrides in tests or deployments. |
| configlive-formats | sdk/storage/config_files.blood:63 | One format per layer, regular bounded files only, strict unique JSON or valid TOML. |
| configlive-editor | sdk/storage/config_files.blood:15 | Editor links cannot become application fields or bypass normal validation. |
| configlive-partial | sdk/storage/config_files.blood:56 | Invalid lower layers cannot be masked, and invalid merged values prevent startup. |
| configlive-defaults | sdk/storage/config_runtime.blood:106 | Absent fields use code defaults after merge, including deletions; required fields remain mandatory. |
| configlive-merge | sdk/storage/config_files.blood:46 | Recursive patches preserve untouched siblings, replace arrays and scalars, and delete null members. |
| configlive-unit | sdk/storage/config_runtime.blood:217 | Only unit readers allow typed or JSON replacements, validated immediately and never overlaid on prior state. |
| configlive-isolation | sdk/storage/config_runtime.blood:114 | Independent test cells and fresh test scopes cannot inherit each other's overrides. |
| configlive-snapshot | sdk/storage/config_runtime.blood:49 | A shared revision survives publication and owner teardown, unchanged for prior holders. |
| configlive-publication | sdk/storage/config_runtime.blood:201 | Invalid or equivalent candidates cannot change a revision; recovery publishes one complete candidate. |
| configlive-observation | sdk/storage/config_watch.blood:66 | Subscriptions see only subsequent revisions and consume the latest at most once, never after shutdown. |
| configlive-retention | sdk/storage/config_runtime.blood:61 | Across interleaved reads and edits, every held view belongs to a committed revision. |
| configlive-stamps | sdk/storage/config_watch.blood:17 | Changing files while reading a candidate cannot commit a torn revision. |
| configlive-restart | bin/senketsu:364 | Opted-in JSON config edits do not cause a rebuild; source and secret changes still trigger restart paths. |
| configlive-ignore | bin/scaffold:85 | Newly scaffolded and initialized applications ignore personal configuration in both formats. |
