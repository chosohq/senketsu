# Typed application configuration

The models call the production catalog verifier, parser, resolver, editor,
launcher and process transitions. They exhaust finite partitions of two-service
graphs, four layers, small documents, numeric boundaries and two successive
revisions. Normal and adverse witnesses are required in each model. These are
not proofs about arbitrary app code, arbitrary schemas, the compiler, file
system races, native process scheduling, transport secrecy or availability.
The installed `namedcheck` cases exercise those interactions separately.

| Rule | Source | Contract |
| --- | --- | --- |
| appconfig-graph | sdk/cmd/launcher/catalog.blood:235 | A service declaration needs matching owner, directory, schema, binding and same-scope dependencies. |
| appconfig-reader | sdk/cmd/launcher/catalog.blood:249 | Shared grants are exactly the services with admitted read sites and matching uses. |
| appconfig-names | sdk/internal/appconfig/files.blood:27 | Config and secret identifiers accept letters and underscores but not path delimiters or leading digits. |
| appconfig-lookup | sdk/internal/appconfig/check.blood:86 | Exact app or qualified matches beat bare service matches; ambiguous and missing names fail. |
| appconfig-selectors | sdk/internal/appconfig/files.blood:52 | Type selects defaults independently of name and user flags. |
| appconfig-options | sdk/internal/appconfig/command.blood:16 | Stable commands enforce exclusive edit layers, standalone options and supported types. |
| appconfig-parse | sdk/internal/appconfig/parse.blood:200 | Retain key positions, strip the editor directive and refuse duplicate, malformed or nonfinite inputs. |
| appconfig-layers | sdk/internal/appconfig/files.blood:72 | Base, type, exact name and enabled user contribute in order with winning zero-based origins. |
| appconfig-patch | sdk/internal/appconfig/files.blood:245 | A null member deletes its lower value and winning origin, not its own layer mark. |
| appconfig-diagnostics | sdk/internal/appconfig/files.blood:285 | Invalid layers and unsupported files differ from a non-applying unknown-type diagnostic. |
| appconfig-bounds | sdk/internal/appconfig/value.blood:97 | Integer syntax and exact signed and unsigned bounds decide acceptance. |
| appconfig-item | sdk/internal/appconfig/validate.blood:154 | Layer array elements must be complete, unique when requested, and checked at escaped field paths. |
| appconfig-duration | sdk/internal/appconfig/value.blood:141 | Typed durations combine units and truncate to microseconds on output; config validation additionally caps nanoseconds. |
| appconfig-defaults | sdk/internal/appconfig/check.blood:74 | Omitted optional fields are reported without synthesizing a value or treating required or secret fields as defaults. |
| appconfig-edit | sdk/internal/appconfig/edit.blood:145 | An array path can replace an element or append at the end but cannot leave holes. |
| appconfig-link | sdk/internal/appconfig/edit.blood:151 | Linking a supported layer is value-preserving and idempotent; non-object JSON is not linked. |
| appconfig-schema | sdk/internal/appconfig/check.blood:126 | The partial editor omits required fields; both editor modes forbid supplied secret fields. |
| appconfig-check | sdk/internal/appconfig/check.blood:31 | Explicit targets are checked singly; default checks cover five types and deduplicate diagnostics across candidates for a named target. |
| appconfig-mask | sdk/internal/appconfig/files.blood:313 | Invalid secret values cannot escape in merged data, layer text, child origin paths or diagnostics. |
| appconfig-placeholder | sdk/internal/appconfig/secret_fields.blood:72 | Optional referenced handles depend on startup presence and never materialize an absent optional parent or overwrite null. |
| appconfig-override | sdk/internal/appconfig/secret_fields.blood:86 | Clean nested test replacements without dropping array positions or multi-key objects. |
| appconfig-dotenv | sdk/internal/appconfig/environment.blood:48 | Expansion is directory-local, literals survive and reserved runtime keys are not injected from files. |
| appconfig-secrets | sdk/internal/appconfig/environment.blood:209 | Only a matching table can satisfy a template; missing assignments are omitted, malformed values never echoed. |
| appconfig-secret-file | sdk/internal/appconfig/environment.blood:182 | Only strings in flat tables are accepted. Quoted dots remain literal and unset and empty remain distinct. |
| appconfig-grants | sdk/internal/appconfig/launch.blood:3 | Launch includes only declared credentials, carries configs with grants and distinguishes suite visibility. |
| appconfig-fit | sdk/internal/appconfig/run.blood:120 | Wildcard and first hosted service outrank other hosted services; empty hosts admit only wildcard. |
| appconfig-conflict | sdk/internal/appconfig/run.blood:148 | Prefer best fit independently of order; equal best configs fail, equal best secrets disappear. |
| appconfig-start | sdk/internal/appconfig/run.blood:192 | Only selected configs require decodable data and full startup-schema validation. |
| appconfig-good | sdk/internal/appconfig/run.blood:68 | Update and remove good values per key, retain invalid latest only for startup and publish independent healthy keys. |
| appconfig-apply | sdk/internal/appconfig/run.blood:235 | Only changed, selected, startup-valid values advance a process snapshot, with secret handles restored. |
| appconfig-revision | sdk/internal/appconfig/run.blood:237 | A reused revision is ignored, a different one may go backward and equal content does not notify. |
