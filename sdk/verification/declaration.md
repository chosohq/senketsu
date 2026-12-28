# Declarations, discovery and permission plans

## Modeling assumptions, limitations and effect abstractions

The unit of authority is a named service, not a file, a Blood layer or the
process hosting it. A catalog is trusted metadata, not evidence of runtime use.
Descriptions, arbitrary detail strings and input identifiers must be safe to
publish; the SDK does not recognize credentials hidden in free text. A use
requests one operation. A call, ownership or co-location is not itself a use.
Co-location can nevertheless give a process the union of its members' access.

The scope is the implemented subsets in docs/release.md:7, docs/release.md:8
and docs/release.md:17. Discovery covers direct forms in local workspace
members and their local dependencies, not downloaded code or general alias
analysis. Policy checks declared intent, not live authorization.
Package plans describe bindings, not deployment or IAM. Native images require
explicit entries; packaging does not rewrite monolithic code. Route declaration checks
belong here; request path normalization, dispatch, job execution and database
authorization are separate concerns.

Model domains use representative names, operation classes, graph edits and
placements, including invalid candidates. Compiler symbols, filesystem
identity, process results and build artifacts are effect boundaries. A finite
model of their transitions cannot establish parser correctness, real network
isolation, artifact authenticity or cloud behavior. Input files and compiler
outputs are assumed stable during one invocation. The table inventories
contracts, not passing checks.

The catalog cases call Blood's actual validation and lookup functions, including
the real service and route count limits. The CLI cases model the decisions in
Bash, JavaScript and jq in Blood. They do **not** execute those programs. They
reuse SDK predicates for overlapping rules; for instance offline catalog
checks strip schedules, and policy ignores service calls. JSON streams are
represented by document and field paths, source analysis by typed symbols,
literal forms and site evidence, and filesystem resolution by canonical names
and presence. Syntax and provider identifiers use representative partitions,
not all possible strings. Exact exploration means every state of these finite
models, not equivalence of the modeled CLI to its implementation. The separate
integration checks in tests/discovery.sh, tests/policy.sh, tests/images.sh and tests/workloads.sh
exercise those boundaries.

- DeclRun explores build, analysis, publication, provisioning and adoption,
  including failure, supplied bindings and changes on rebuild.
- DeclReview accepts confirmation attempts in either order before reviewing
  a database and a scoped secret. It tracks the remaining IDs, invocation
  effects, whether a report was emitted and its decision independently.
- DeclBuild explores a competing output-directory creation and stages each
  split or grouped image before composing or starting a task. File, network
  and credential classes stand for an image manifest, not Docker execution.
- DeclImages models two workloads with shared or distinct programs, build
  failures and competing output creation. It assumes fresh tag nonces, atomic
  no-replace publication and successful cleanup of recorded images. A process
  crash or failed Docker cleanup may leave images behind. The generated local
  Compose networks are not a production security boundary. Mounted images
  use the same staged publication protocol. File classes and an allowlist of
  placement fields model the build context; Compose pins stand for digests
  of the corresponding exported bytes. This does not inspect arbitrary code
  embedded by an application or prove Docker's layer contents.
- Pure projections use selected edges from two services, including shared
  writes, separate secret scopes and a read-only user. They compare projected
  rows with independently specified sets. No two-service cutoff theorem or
  arbitrary graph-size guarantee is assumed.

An ordinary label has 1–63 lowercase ASCII letters, digits or hyphens, starts
with a letter and ends alphanumeric. A slug also excludes consecutive hyphens.
A component is a slug other than all or shared. A resource key includes kind
and name, plus service for secret and config or resolved topic for subscriptions.
Two topics, two services, duplicated local names, swapped owners, missing or
repeated edges, and removal of either topic exercise subscription identity.
The models check Blood's catalog and workload code directly; compiler bindings,
jq projections and operator selections are finite decisions, tested separately
against the same executable fixture in tests/subscriptions.sh. The action matrix is read and
write for database, ClickHouse and cache; read, write, delete and list for bucket; publish
for topic; consume for subscription; read for secret and config; run for cron.
An ASCII identifier starts with a letter or underscore, followed by letters,
digits or underscores. Supported route methods are GET, POST, PUT, PATCH,
DELETE, HEAD and OPTIONS.

The resource graph models exercise the native catalog, service lookup layer
and SDK constructors, including a reader in another service, owner changes,
wrong kinds, missing edges, option drift and sibling subscriptions. The
compiler provides resolved names and operation candidates. Literal shapes,
source/catalog agreement and package environment keys are finite decision
models, not a parser or shell proof. [Named scenarios](../../tests/named.sh)
exercise actual Blood packages, PostgreSQL, Redis, ClickHouse and object files.
The graph describes required access; SQL and Redis roles, filesystem access,
network identities and broker connections must still be isolated externally.

| Rule | Source | Safety contract |
| --- | --- | --- |
| declaration-app-name | sdk/catalog.blood:127 | The application name must be an ordinary label. |
| declaration-service-count | sdk/catalog.blood:127 | A catalog must contain 1–65535 services. |
| declaration-service-name | sdk/catalog.blood:133 | Service names must be components. |
| declaration-service-identity | sdk/catalog.blood:133 | No two services may have the same name, even in different domains or folders. |
| declaration-route-capacity | sdk/catalog.blood:136 | A service may declare at most 65536 routes, preserving distinct packed route IDs. |
| declaration-route-form | sdk/catalog.blood:139 | A declared route needs a supported HTTP method and an absolute path with no query, fragment, space or doubled slash. |
| declaration-route-identity | sdk/catalog.blood:144 | The same service cannot repeat a method and path even at different visibility levels. |
| declaration-public-identity | sdk/catalog.blood:148 | Public method and path pairs must be unique across services. |
| declaration-public-reservations | sdk/catalog.blood:147 | Public declarations may not claim /healthz, /readyz, /dev or its descendants. |
| declaration-public-patterns | sdk/catalog.blood:222 | Public routes must compile together without malformed patterns or ambiguous captures. |
| declaration-call-target | sdk/catalog.blood:156 | A service may call only a different declared service. |
| declaration-call-identity | sdk/catalog.blood:156 | Each caller may declare a target at most once. |
| declaration-call-direction | sdk/catalog.blood:118 | Call permission requires a direct edge from the requested caller to the target, never its reverse or a transitive path. |
| declaration-resource-kind | sdk/catalog.blood:198 | A resource must have a kind in the action matrix even if no service uses it. |
| declaration-resource-name | sdk/catalog.blood:83 | Resource names use ordinary labels except for topics allowing interior dots, databases using interior underscores instead of hyphens and excluding the senketsu_ prefix, and secret or config using 1–63 character ASCII identifiers. |
| declaration-resource-owner | sdk/catalog.blood:182 | Each resource names a declared service except explicitly shared and global secrets, which have no private owner. |
| declaration-resource-identity | sdk/catalog.blood:183 | Resource keys must be unique; service-scoped secret and config names can recur across owners. |
| declaration-owner-lookup | sdk/catalog.blood:111 | Catalog membership requires an exact owner, kind and name match, not merely a matching use. |
| declaration-subscription-topic | sdk/catalog.blood:188 | A subscription must name an existing topic in its detail, regardless of owner or declaration order. |
| declaration-subscription-identity | sdk/catalog.blood:179 | Different topics may use the same local name; no topic can repeat a name, even across services. |
| declaration-subscription-lookup | sdk/catalog.blood:106 | Membership requires the owning service and exact topic for a shared name. An unambiguous short lookup remains valid. |
| declaration-subscription-consume | sdk/catalog.blood:203 | Consumption must name the owning service's exact declared queue and may not repeat the same grant. |
| declaration-cron-schedule | sdk/catalog.blood:195 | A cron detail must pass job schedule validation before the catalog is accepted. |
| declaration-use-service | sdk/catalog.blood:210 | A use must originate from a declared service. |
| declaration-use-action | sdk/catalog.blood:53 | Each declared action must be valid for its resource kind under the action matrix. |
| declaration-use-resolution | sdk/catalog.blood:207 | Uses must resolve a declared key; private secret and config uses are confined to their service. |
| declaration-use-identity | sdk/catalog.blood:210 | No service may repeat a use of the same kind, name and action. |
| declaration-source-isolation | bin/senketsu:219 | Static discovery must not run the application or pass managed database, cache or secret variables into analysis. |
| declaration-source-package | bin/discover.mjs:100 | Discovery needs successful frozen checks, resolved symbols and at least one local production workspace member other than the SDK at or below the selected root. |
| declaration-source-dependencies | bin/discover.mjs:103 | Analysis includes the transitive closure of local production dependencies, not unrelated workspace apps, downloaded packages, test-only members or the SDK. |
| declaration-source-manifest | bin/discover.mjs:114 | Each app or member service manifest must be a canonical local file containing a single duplicate-free JSON object no larger than 1 MiB. |
| declaration-source-app-schema | bin/discover.mjs:127 | The app manifest accepts only an app slug and optional services array and the combined app and member declarations must include at least one service. |
| declaration-source-services | bin/discover.mjs:130 | Both service forms require component names and distinct calls to other declared services, with only app-level entries specifying a root. |
| declaration-source-components | bin/discover.mjs:149 | Member service files add only their own selected member root to the shared service namespace; duplicate names must identify both sites. |
| declaration-source-roots | bin/discover.mjs:134 | Service roots must be real canonical directories within the app, containing or contained by a selected member, with no alias, overlap or nesting. |
| declaration-source-attribution | bin/discover.mjs:384 | Tracked operations require an owning service subtree; importing a local library grants it neither ownership nor permissions. |
| declaration-source-tests | bin/discover.mjs:80 | Inline tests, tests.blood, *_tests.blood and *_spec.blood cannot add production resource uses. |
| declaration-source-helpers | bin/discover.mjs:375 | A private operation helper is excluded only if it has direct callers and all are tests; exported, mixed-use and unused helpers remain analyzed. |
| declaration-source-bindings | bin/discover.mjs:211 | Tracked resources require typed top-level zero-argument bindings with a single supported direct constructor and unique literal options. |
| declaration-source-names | bin/discover.mjs:291 | Discovery validates literal names by resource kind, using slugs for cache, bucket, subscription and job. |
| declaration-source-migrations | bin/discover.mjs:277 | A supplied migrations path must identify an existing canonical directory within the selected app root. |
| declaration-source-private-secret | bin/discover.mjs:188 | A private secret binding must name its enclosing service. |
| declaration-source-job | bin/discover.mjs:272 | A discovered job requires a slash-prefixed path and nonempty schedule preserved as its cron detail. |
| declaration-source-topic | bin/discover.mjs:237 | Topic detail must distinguish JSON, raw and Protobuf encoding and standard versus confirmed delivery. |
| declaration-source-subscription | bin/discover.mjs:366 | A subscription must resolve a topic binding and carry that topic's logical name. |
| declaration-source-identity | bin/discover.mjs:338 | Distinct declarations across packages with the same normalized resource key must fail with both declaration sites, including underscore and hyphen aliases. |
| declaration-source-queue-key | bin/discover.mjs:383 | Resolve a single topic edge before duplicate detection; references to the same topic collide regardless of spelling. Shared names produce distinct qualified consume edges and source sites. |
| declaration-source-named | bin/discover.mjs:356 | A named database binding must resolve to an exact logical database name and adopt its declaring owner, never creating a second resource. |
| declaration-source-shared-binding | bin/discover.mjs:229 | Unowned libraries may bind a named database, declare an app-wide secret or receive a restricted handle, but never declare a service-owned resource or acquire the handle themselves. |
| declaration-source-rename | tests/discovery.sh:186 | File and migration moves must preserve resource identity while a logical rename must update all references and resulting grants together. |
| declaration-source-symbols | bin/discover.mjs:389 | A qualified binding or same-namespace bare symbol must resolve to the exact compiler target without conflating equal short names across packages. |
| declaration-source-direct-use | bin/discover.mjs:399 | Only compiler-attributed direct tracked calls grant access; indirect, unattributed, interpolated or unsupported uses must fail. |
| declaration-source-operation | bin/discover.mjs:8 | A tracked method grants exactly its mapped actions at the caller, distinguishing database reader from writer, cache dual access and all four bucket operations. |
| declaration-source-consumer | bin/discover.mjs:22 | Subscription filter registration, inspection, release, replay and pause are consume uses only in the owning service; other resource kinds do not inherit them. |
| declaration-source-scoped-use | bin/discover.mjs:402 | Private secret, subscription and cron operations must remain in the owning service. |
| declaration-source-sites | bin/discover.mjs:406 | Repeated sites collapse to one logical use while optional location evidence retains operation, binding and site. |
| declaration-source-calls | bin/discover.mjs:420 | Every service lookup in a function must be a literal resolve call with the enclosing caller and a declared target; indirect references fail. |
| declaration-source-locations | bin/discover.mjs:473 | Location output must distinguish selected packages and service roots from dependencies and preserve binding service, resource owner and source line independently. |
| declaration-source-option-diagnostic | bin/discover.mjs:52 | Duplicate literal fields must fail discovery with the compiler location and first occurrence, without echoing source text. |
| declaration-source-drift-diagnostic | bin/discover.mjs:448 | Catalog mismatches must fail at the affected service, declaration or use site, or the app manifest for app, shape or excess-row errors. |
| declaration-source-agreement | bin/discover.mjs:441 | Source checks require order-independent equality of app, services, calls, resource keys and owners, topic, subscription and cron details, and uses. |
| declaration-source-gate | bin/senketsu:304 | With source checking enabled, failure must block plan publication, infrastructure startup and adoption of a rebuilt plan. |
| declaration-local-manifest | bin/resources.jq:11 | The runner accepts one plan with a valid app and resource array and extracts only valid managed database and cache names. |
| declaration-local-keys | bin/resources.jq:15 | Managed keys must be unique after kind prefixing, uppercasing and hyphen-to-underscore conversion, independent of declaration order. |
| declaration-local-provision | bin/senketsu:450 | A supplied nonempty URL suppresses provisioning for that managed key and PostgreSQL template databases must never be provisioned. |
| declaration-local-test-keys | bin/senketsu:447 | Test catalogs cannot claim the SDK test database or cache variable. |
| declaration-local-reload | bin/senketsu:517 | A rebuilt app must not inherit old managed bindings if the app name or database and cache manifest changed. |
| declaration-policy-input | bin/policy.jq:11 | Policy, catalog and optional baseline must each be a single readable JSON document without duplicate keys. |
| declaration-policy-catalog | bin/policy.jq:94 | Policy independently checks catalog identity, service bounds and uniqueness, resource keys, owners, subscription references and explicit, well-formed unique uses. |
| declaration-policy-schema | bin/policy.jq:98 | Policy must match the catalog app and contain only app, a required rules array and optional workloads. |
| declaration-policy-rules | bin/policy.jq:57 | Rules require unique label IDs, valid kind and action, optional existing target name and only supported fields, effects and scope. |
| declaration-policy-allow | bin/policy.jq:60 | An allow list must contain distinct declared services and an empty list permits none. |
| declaration-policy-placement | bin/policy.jq:44 | Workloads default to separate service identities or must form a complete, disjoint partition into uniquely named, nonempty groups. |
| declaration-policy-permissions | bin/policy.jq:72 | Each workload receives the deduplicated union of member uses and global secrets, with actual owners retained, never implicit access from ownership or calls. |
| declaration-policy-selectors | bin/policy.jq:79 | Every rule matching kind, action and optional name applies independently, including matches across same-named local scopes. |
| declaration-policy-findings | bin/policy.jq:83 | Default rules report only disallowed declaring services with the actual resource owner and default to deny. |
| declaration-policy-inheritance | bin/policy.jq:88 | Workload rules check every member against every effective permission, including undeclared inherited access. |
| declaration-policy-report | tests/policy.sh:72 | Policy reports must be order-independent and omit descriptions and non-subscription resource details. |
| declaration-policy-baseline | bin/policy.jq:136 | A baseline must be a successful matching-app v1 report with no pending removals and consistent recomputed graph, permissions and findings. |
| declaration-policy-diff | bin/policy.jq:146 | A baseline compares added and removed services, resources, uses, rules, workloads and permissions; without one there is no diff. |
| declaration-policy-removals | bin/policy.jq:159 | Losing a database, cache, bucket, topic, subscription or scoped secret key requires confirmation even without uses; unscoped owner transfers, cron and config do not. |
| declaration-policy-retarget | bin/policy.jq:149 | Changing a retained subscription's topic also requires removal confirmation. |
| declaration-policy-subscription | bin/policy.jq:156 | A removal names only the missing pair using the baseline selector, even when another queue becomes unambiguous or changes owner. |
| declaration-policy-confirmations | bin/policy.jq:162 | Each confirmation must select one distinct stateful removal from this baseline and clear only that ID. |
| declaration-policy-verdict | bin/policy.jq:166 | A valid review fails on any deny or pending removal; warnings alone pass and confirmations never override a deny. |
| declaration-policy-failure | policy/README.md:15 | Invalid invocation, compilation or input must fail without a decision report, distinct from a reported denial. |
| declaration-policy-offline | policy/README.md:3 | Reviewing permissions or confirming a removal must not deploy, start services, alter IAM or delete data. |
| declaration-package-input | bin/package:54 | Each required packaging input must be one duplicate-free JSON document no larger than 1 MiB. |
| declaration-package-mode | bin/package:33 | Only development or preview is accepted; cloud mappings are optional for plan and explicit-entry builds, required for permissions and forbidden for the library demo. |
| declaration-package-catalog | bin/package.jq:25 | Packaging validates the app slug, service components and calls, resource names, keys, owners, topic references and explicit use edges, excluding PostgreSQL template names. |
| declaration-package-owner | bin/package.jq:43 | In addition to scoped secret and config resolution, only the owning service may consume a subscription or run a cron job. |
| declaration-package-subscription | bin/subscriptions.jq:4 | Service grants and the workload projection keep both same-named queues in a group; split, stale, mixed or ambiguous grants never confer a sibling's authority. |
| declaration-package-placement | bin/package.jq:72 | The closed topology must place each declared service exactly once in a nonempty, slug-named group. |
| declaration-package-workers | bin/package.jq:75 | Worker names must be distinct components per known service and workers must be placed with that service. |
| declaration-package-gateways | bin/package.jq:79 | A gateway requires an explicit known host, cannot shadow another service and is hosted only by the assigned workload. |
| declaration-package-origins | bin/package.jq:54 | Each gateway needs a concrete canonical first HTTP or HTTPS origin, with lowercase hosts, valid ports and no path, userinfo or query. |
| declaration-package-origin-identity | bin/package.jq:56 | Origins must be globally distinct after default-port normalization, including at most one noncanonical wildcard. |
| declaration-package-config | bin/package.jq:62 | Each supplied setting must be an integer from 0 through 2147483647 with explicit config access for that service. |
| declaration-package-preview | bin/package.jq:85 | Preview needs a named, non-development overlay limited to config overrides and replacement origins of existing gateways, validated even when inactive. |
| declaration-package-overlay | bin/package.jq:89 | Only preview applies the overrides and emits ephemeral metadata; untouched config and gateway origins remain unchanged. |
| declaration-package-discovery | bin/package.jq:135 | Only direct call targets appear, split into colocated services or remote workload URLs on port 9400 with normalized service keys. |
| declaration-package-service-grants | bin/package.jq:137 | Every hosted service receives exactly its declared actions; missing uses, calls and ownership grant nothing. |
| declaration-package-union | bin/package.jq:125 | Workload grants are the deduplicated member union plus global secrets, retaining secret and config scopes and distinct actions. |
| declaration-package-runtime | bin/package.jq:140 | Runtime config is filtered by placement and environment names by grants, with secret and storage variables only for self-hosting. |
| declaration-package-reader | bin/package.jq:149 | Read-only database users get only a reader key, writers default to the writer key and a mixed workload retains both when separate members need them. |
| declaration-package-cloud-identity | bin/package.jq:171 | Cloud mappings reject ambiguous same-named service secrets, even with separate workloads. |
| declaration-package-provider-id | bin/package.jq:109 | Cloud plans require a supported bindings map and a valid target-specific identifier for each granted bridge resource. |
| declaration-package-provider-scope | bin/package.jq:107 | Only used bucket, topic, subscription and secret identifiers enter each cloud bridge map; local maps stay empty. |
| declaration-package-output | tests/workloads.sh:133 | Plans expose binding identifiers and variable names, not environment values, unrelated provider entries or sensitive resource details. |
| declaration-package-build | bin/package:89 | Without explicit entries only the exact library catalog, reader edge and catalog.index worker with page size 1–100 and nonreserved workload names may be built. |
| declaration-package-directory | bin/package:77 | Packaging must not reuse an existing output path or symlink. |
| declaration-package-artifacts | bin/package:115 | Each image gets only its workload runtime plan and only a catalog host gets migration SQL; build contexts exclude checkout files and runtime credentials. |
| declaration-package-network | deploy/workloads/compose.jq:27 | Only the reader edge publishes a loopback port and split readers receive neither the private SQL network nor the database binding. |
| declaration-package-migration | deploy/workloads/compose.jq:15 | Among application tasks only migration receives the database administrator binding; serving, scheduling and indexing use the restricted role. |
| declaration-image-entry-map | bin/package:82 | Explicit entry maps must supply exactly one entry per planned workload, no extra keys and at most 128 workloads. |
| declaration-image-entry-name | bin/package:83 | An entry must be a string of at most 192 characters with at least two dot-separated ASCII identifier components. |
| declaration-image-environment | bin/package-images:4 | Native builds must strip managed database, cache and secret variables before invoking the build tools. |
| declaration-image-inputs | bin/package-images:5 | Native builds remove all three deployment selectors, the scope and the independent pin without removing build inputs. |
| declaration-image-compilation | bin/package-images:38 | Each distinct entry must compile successfully under the locked generic-CPU build before use and may be reused only for that same entry within one build. |
| declaration-image-context | bin/package-images:45 | Every workload must receive its selected executable and its own runtime projection (exported in both modes), not another group's files, checkout contents or launch credentials. |
| declaration-image-locks | bin/package-images:69 | Initial private data directories contain lock files in both namespaces for precisely the workload's granted buckets. |
| declaration-image-index | bin/package-images:73 | Every workload maps to its entry and its own application and group specific local tag even when entries are shared. |
| declaration-image-publish | bin/package-images:78 | Native image output can appear only after every image, index and Compose plan succeeds, and publication cannot replace a competing output path. |
| declaration-image-cleanup | bin/package-images:17 | A failed or interrupted native build must clean its private stage and request removal only of its recorded images. |
| declaration-image-runtime | deploy/workloads/Blood.Dockerfile:14 | Default native images run as the nonroot user with a read-only packaged runtime file selected by SENKETSU_RUNTIME. |
| declaration-image-mount-mode | bin/package:29 | Only explicit entry builds can opt into mounted bindings, with or without a supported provider pair. |
| declaration-image-mount-context | deploy/workloads/Blood.Dockerfile:8 | Mounted contexts include the program, initial data, launcher and static placement, never runtime JSON, its digest, checkout sources or launch credentials. |
| declaration-image-placement | bin/package-images:55 | Only the application and group, hosted service names, calls and uses, and hosted gateway and worker names enter the placement descriptor. |
| declaration-image-mount-compose | deploy/workloads/runtime.jq:27 | Mounted Compose services select their own exported file read-only without creating a missing host path and pass its matching checksum, never baking the pin into an image. |
| declaration-image-links | deploy/workloads/runtime.jq:6 | Each distinct direct cross-workload pair shares exactly one internal link and no unrelated workload joins it. |
| declaration-image-exposure | deploy/workloads/runtime.jq:24 | Only gateway workloads may publish an ephemeral loopback port; other workload host networks must be internal. |
| declaration-image-peers | deploy/workloads/runtime.jq:23 | Local Compose sets port 9400, all-interface binding and development off, adding only declared remote peer URLs and, for mounted deployments, the runtime checksum. |
| declaration-image-confinement | deploy/workloads/runtime.jq:18 | Local Compose uses only the indexed local image with no pulling, all capabilities dropped, no new privileges and a read-only root filesystem. |
| declaration-graph-format | sdk/catalog.blood:124 | Explicit catalogs remain valid; a source graph requires version 1 and a nonempty application root. |
| declaration-graph-literal | bin/discover.mjs:221 | Only a direct typed named constructor in a binding may select a literal; a computed value, wrapper or option chain never reconfigures a reference. |
| declaration-graph-clickhouse | sdk/catalog.blood:174 | ClickHouse names use the native database name rules with internal hyphens or underscores, reserved prefixes and normalized duplicate checks independent of PostgreSQL. Lookup is exact. |
| declaration-graph-edges | sdk/catalog.blood:54 | Only read and write apply to ClickHouse; an exact declared kind and name, known caller and nonrepeated action are required. |
| declaration-graph-options | sdk/resource_bindings.blood:78 | Reject port zero, port on another kind, unrelated bucket options and invalid public URLs before binding. |
| declaration-graph-owner | sdk/resource_bindings.blood:105 | A service with a use resolves that kind and exact name to the sole declaring owner even after a move. No lookup for a missing service, resource or grant, or a duplicate declaration. |
| declaration-graph-bucket | sdk/resource_bindings.blood:176 | Named buckets retain the declaration's versioning, retention, storage class and public URL, with private unversioned defaults. |
| declaration-graph-analytics | sdk/resource_bindings.blood:186 | Named ClickHouse access inherits only the declared loopback port or its SDK default, never a second migration owner. |
| declaration-graph-topic | bin/discover.mjs:357 | A named topic must agree with its declaration's ordering, encoding and resolved payload type before granting publication or subscription. |
| declaration-graph-subscription | sdk/resource_bindings.blood:119 | A consume edge resolves only its own topic binding, never another same-name queue or a new publish grant. |
| declaration-graph-operations | sdk/resource_bindings.blood:33 | Source operations must cover all and only the declared bucket, cache and checked PostgreSQL reader grants, rejecting duplicates, unsupported operations and wrong-service substitutions. |
| declaration-graph-queries | bin/discover.mjs:10 | Direct queries and prepared queries are reads. Exec and available write builders (prepare_exec and insert) grant writes at the receiver, not at configuration or execution. Cache readers grant no writes, and unsupported methods fail closed. |
| declaration-graph-recheck | bin/check-source:12 | Source-backed plans, policy, permission previews and packaging must recheck the canonical graph before projecting it, including owner options, operation evidence and uses. Explicit source selection also checks legacy input. |
| declaration-graph-credentials | bin/package.jq:145 | A source-backed service gets only required PostgreSQL and Redis reader, primary or writer variable names; grouping retains the union. |
