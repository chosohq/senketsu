# Declarations, discovery and permission plans

## Modeling assumptions, limitations and effect abstractions

The unit of authority is a named service, not a file, a Blood layer or the
process hosting it. A catalog is trusted metadata, not evidence of runtime use.
Descriptions, arbitrary detail strings and input identifiers must be safe to
publish; the SDK does not recognize credentials hidden in free text. A use
requests one operation. A call, ownership or co-location is not itself a use.
Co-location can nevertheless give a process the union of its members' access.

The scope is the implemented subsets in docs/release.md:7, docs/release.md:8
and docs/release.md:17. Discovery covers direct forms in one package, not
general alias analysis. Policy checks declared intent, not live authorization.
Package plans describe bindings, not deployment or IAM. The library builder
is a local example, not a general image splitter. Route declaration checks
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
integration checks in tests/discovery.sh, tests/policy.sh and tests/workloads.sh
exercise those boundaries.

- DeclRun explores build, analysis, publication, provisioning and adoption,
  including failure, supplied bindings and changes on rebuild.
- DeclReview accepts confirmation attempts in either order before reviewing
  a database and a scoped secret. It tracks the remaining IDs, invocation
  effects, whether a report was emitted and its decision independently.
- DeclBuild explores a competing output-directory creation and stages each
  split or grouped image before composing or starting a task. File, network
  and credential classes stand for an image manifest, not Docker execution.
- Pure projections use selected edges from two services, including shared
  writes, separate secret scopes and a read-only user. They compare projected
  rows with independently specified sets. No two-service cutoff theorem or
  arbitrary graph-size guarantee is assumed.

An ordinary label has 1–63 lowercase ASCII letters, digits or hyphens, starts
with a letter and ends alphanumeric. A slug also excludes consecutive hyphens.
A component is a slug other than all or shared. A resource key includes kind
and name, plus service for secret and config. The action matrix is read and
write for database and cache; read, write, delete and list for bucket; publish
for topic; consume for subscription; read for secret and config; run for cron.
An ASCII identifier starts with a letter or underscore, followed by letters,
digits or underscores. Supported route methods are GET, POST, PUT, PATCH,
DELETE, HEAD and OPTIONS.

| Rule | Source | Safety contract |
| --- | --- | --- |
| declaration-app-name | sdk/catalog.blood:95 | The application name must be an ordinary label. |
| declaration-service-count | sdk/catalog.blood:95 | A catalog must contain 1–65535 services. |
| declaration-service-name | sdk/catalog.blood:101 | Service names must be components. |
| declaration-service-identity | sdk/catalog.blood:101 | No two services may have the same name, even in different domains or folders. |
| declaration-route-capacity | sdk/catalog.blood:104 | A service may declare at most 65536 routes, preserving distinct packed route IDs. |
| declaration-route-form | sdk/catalog.blood:106 | A declared route needs a supported HTTP method and an absolute path with no query, fragment, space or doubled slash. |
| declaration-route-identity | sdk/catalog.blood:111 | The same service cannot repeat a method and path even at different visibility levels. |
| declaration-public-identity | sdk/catalog.blood:115 | Public method and path pairs must be unique across services. |
| declaration-public-reservations | sdk/catalog.blood:114 | Public declarations may not claim /healthz, /readyz, /dev or its descendants. |
| declaration-public-patterns | sdk/catalog.blood:164 | Public routes must compile together without malformed patterns or ambiguous captures. |
| declaration-call-target | sdk/catalog.blood:123 | A service may call only a different declared service. |
| declaration-call-identity | sdk/catalog.blood:123 | Each caller may declare a target at most once. |
| declaration-call-direction | sdk/catalog.blood:89 | Call permission requires a direct edge from the requested caller to the target, never its reverse or a transitive path. |
| declaration-resource-kind | sdk/catalog.blood:147 | A resource must have a kind in the action matrix even if no service uses it. |
| declaration-resource-name | sdk/catalog.blood:63 | Resource names use ordinary labels except for topics allowing interior dots, databases using interior underscores instead of hyphens and excluding the senketsu_ prefix, and secret or config using 1–63 character ASCII identifiers. |
| declaration-resource-owner | sdk/catalog.blood:132 | Every resource must name a declared service as its owner. |
| declaration-resource-identity | sdk/catalog.blood:133 | Resource keys must be unique, so only secret and config names of the same kind can recur across owners. |
| declaration-owner-lookup | sdk/catalog.blood:82 | Catalog membership requires an exact owner, kind and name match, not merely a matching use. |
| declaration-subscription-topic | sdk/catalog.blood:138 | A subscription must name an existing topic in its detail, regardless of owner or declaration order. |
| declaration-cron-schedule | sdk/catalog.blood:144 | A cron detail must pass job schedule validation before the catalog is accepted. |
| declaration-use-service | sdk/catalog.blood:155 | A use must originate from a declared service. |
| declaration-use-action | sdk/catalog.blood:37 | Each declared action must be valid for its resource kind under the action matrix. |
| declaration-use-resolution | sdk/catalog.blood:153 | Uses must resolve a declared key, with secret and config confined to the using service. |
| declaration-use-identity | sdk/catalog.blood:155 | No service may repeat a use of the same kind, name and action. |
| declaration-source-isolation | bin/senketsu:161 | Static discovery must not run the application or pass managed database, cache or secret variables into analysis. |
| declaration-source-package | bin/discover.mjs:158 | Discovery requires a local package directory, a package manifest and successful frozen compiler checks and symbol resolution. |
| declaration-source-manifest | bin/discover.mjs:68 | The source manifest must be a single duplicate-free JSON document of at most 1 MiB containing only an app slug and a nonempty service list. |
| declaration-source-services | bin/discover.mjs:78 | Manifest services admit only a unique component name, a root and optional distinct calls to other declared services. |
| declaration-source-roots | bin/discover.mjs:82 | Service roots must be real, existing, package-relative directories with no alias, overlap or nesting. |
| declaration-source-attribution | bin/discover.mjs:162 | Only non-test references inside the selected package participate and each tracked declaration or use needs an owning service directory. |
| declaration-source-bindings | bin/discover.mjs:104 | Tracked resources require typed top-level zero-argument bindings with a single supported direct constructor and unique literal options. |
| declaration-source-names | bin/discover.mjs:151 | Discovery validates literal names by resource kind, using slugs for cache, bucket, subscription and job. |
| declaration-source-migrations | bin/discover.mjs:145 | A supplied migrations path must identify an existing canonical directory within the selected package. |
| declaration-source-private-secret | bin/discover.mjs:137 | A secret binding must name its enclosing service. |
| declaration-source-job | bin/discover.mjs:139 | A discovered job requires a slash-prefixed path and nonempty schedule preserved as its cron detail. |
| declaration-source-topic | bin/discover.mjs:115 | Topic detail must preserve JSON versus raw encoding and standard versus confirmed delivery. |
| declaration-source-subscription | bin/discover.mjs:186 | A subscription must resolve a topic binding and carry that topic's logical name. |
| declaration-source-identity | bin/discover.mjs:179 | Distinct declarations with the same normalized resource key must fail with both declaration sites. |
| declaration-source-named | bin/discover.mjs:184 | A named database binding must resolve to an existing logical database, never create a second resource. |
| declaration-source-direct-use | bin/discover.mjs:209 | Only compiler-attributed direct tracked calls grant access; indirect, unattributed, interpolated or unsupported uses must fail. |
| declaration-source-operation | bin/discover.mjs:6 | A tracked method grants exactly its mapped actions at the caller, distinguishing database reader from writer, cache dual access and all four bucket operations. |
| declaration-source-scoped-use | bin/discover.mjs:212 | Secret, subscription and cron operations must remain in the owning service. |
| declaration-source-sites | bin/discover.mjs:216 | Repeated sites collapse to one logical use while optional location evidence retains operation, binding and site. |
| declaration-source-calls | bin/discover.mjs:231 | Service lookup requires a literal resolve call with the enclosing caller and a declared target; indirect lookup is rejected. |
| declaration-source-agreement | bin/discover.mjs:244 | Source checks require order-independent equality of app, services, calls, resource keys and owners, topic, subscription and cron details, and uses. |
| declaration-source-gate | bin/senketsu:243 | With source checking enabled, failure must block plan publication, infrastructure startup and adoption of a rebuilt plan. |
| declaration-local-manifest | bin/resources.jq:11 | The runner accepts one plan with a valid app and resource array and extracts only valid managed database and cache names. |
| declaration-local-keys | bin/resources.jq:15 | Managed keys must be unique after kind prefixing, uppercasing and hyphen-to-underscore conversion, independent of declaration order. |
| declaration-local-provision | bin/senketsu:352 | A supplied nonempty URL suppresses provisioning for that managed key and PostgreSQL template databases must never be provisioned. |
| declaration-local-test-keys | bin/senketsu:349 | Test catalogs cannot claim the SDK test database or cache variable. |
| declaration-local-reload | bin/senketsu:398 | A rebuilt app must not inherit old managed bindings if the app name or database and cache manifest changed. |
| declaration-policy-input | bin/policy.jq:7 | Policy, catalog and optional baseline must each be a single readable JSON document without duplicate keys. |
| declaration-policy-catalog | bin/policy.jq:89 | Policy independently checks catalog identity, service bounds and uniqueness, resource keys, owners, subscription references and explicit, well-formed unique uses. |
| declaration-policy-schema | bin/policy.jq:93 | Policy must match the catalog app and contain only app, a required rules array and optional workloads. |
| declaration-policy-rules | bin/policy.jq:52 | Rules require unique label IDs, valid kind and action, optional existing target name and only supported fields, effects and scope. |
| declaration-policy-allow | bin/policy.jq:55 | An allow list must contain distinct declared services and an empty list permits none. |
| declaration-policy-placement | bin/policy.jq:39 | Workloads default to separate service identities or must form a complete, disjoint partition into uniquely named, nonempty groups. |
| declaration-policy-permissions | bin/policy.jq:67 | Each workload receives precisely the deduplicated union of member uses with actual owners retained, never implicit access from ownership or calls. |
| declaration-policy-selectors | bin/policy.jq:74 | Every rule matching kind, action and optional name applies independently, including matches across same-named local scopes. |
| declaration-policy-findings | bin/policy.jq:78 | Default rules report only disallowed declaring services with the actual resource owner and default to deny. |
| declaration-policy-inheritance | bin/policy.jq:83 | Workload rules check every member against every effective permission, including undeclared inherited access. |
| declaration-policy-report | tests/policy.sh:72 | Policy reports must be order-independent and omit descriptions and non-subscription resource details. |
| declaration-policy-baseline | bin/policy.jq:126 | A baseline must be a successful matching-app v1 report with no pending removals and consistent recomputed graph, permissions and findings. |
| declaration-policy-diff | bin/policy.jq:136 | A baseline compares added and removed services, resources, uses, rules, workloads and permissions; without one there is no diff. |
| declaration-policy-removals | bin/policy.jq:145 | Losing a database, cache, bucket, topic, subscription or scoped secret key requires confirmation even without uses; unscoped owner transfers, cron and config do not. |
| declaration-policy-retarget | bin/policy.jq:146 | Changing a retained subscription's topic also requires removal confirmation. |
| declaration-policy-confirmations | bin/policy.jq:149 | Each confirmation must select one distinct stateful removal from this baseline and clear only that ID. |
| declaration-policy-verdict | bin/policy.jq:153 | A valid review fails on any deny or pending removal; warnings alone pass and confirmations never override a deny. |
| declaration-policy-failure | policy/README.md:15 | Invalid invocation, compilation or input must fail without a decision report, distinct from a reported denial. |
| declaration-policy-offline | policy/README.md:3 | Reviewing permissions or confirming a removal must not deploy, start services, alter IAM or delete data. |
| declaration-package-input | bin/package:36 | Each required packaging input must be one duplicate-free JSON document no larger than 1 MiB. |
| declaration-package-mode | bin/package:19 | Only development or preview is accepted, with optional AWS or GCP mappings limited to plan mode. |
| declaration-package-catalog | bin/package.jq:25 | Packaging validates the app slug, service components and calls, resource names, keys, owners, topic references and explicit use edges, excluding PostgreSQL template names. |
| declaration-package-owner | bin/package.jq:41 | In addition to scoped secret and config resolution, only the owning service may consume a subscription or run a cron job. |
| declaration-package-placement | bin/package.jq:70 | The closed topology must place each declared service exactly once in a nonempty, slug-named group. |
| declaration-package-workers | bin/package.jq:73 | Worker names must be distinct components per known service and workers must be placed with that service. |
| declaration-package-gateways | bin/package.jq:77 | A gateway requires an explicit known host, cannot shadow another service and is hosted only by the assigned workload. |
| declaration-package-origins | bin/package.jq:52 | Each gateway needs a concrete canonical first HTTP or HTTPS origin, with lowercase hosts, valid ports and no path, userinfo or query. |
| declaration-package-origin-identity | bin/package.jq:54 | Origins must be globally distinct after default-port normalization, including at most one noncanonical wildcard. |
| declaration-package-config | bin/package.jq:60 | Each supplied setting must be an integer from 0 through 2147483647 with explicit config access for that service. |
| declaration-package-preview | bin/package.jq:83 | Preview needs a named, non-development overlay limited to config overrides and replacement origins of existing gateways, validated even when inactive. |
| declaration-package-overlay | bin/package.jq:87 | Only preview applies the overrides and emits ephemeral metadata; untouched config and gateway origins remain unchanged. |
| declaration-package-discovery | bin/package.jq:124 | Only direct call targets appear, split into colocated services or remote workload URLs on port 9400 with normalized service keys. |
| declaration-package-service-grants | bin/package.jq:126 | Every hosted service receives exactly its declared actions; missing uses, calls and ownership grant nothing. |
| declaration-package-union | bin/package.jq:116 | Workload grants are the deduplicated member union, retaining secret and config scopes and distinct actions. |
| declaration-package-runtime | bin/package.jq:129 | Runtime config is filtered by placement and environment names by grants, with secret and storage variables only for self-hosting. |
| declaration-package-reader | bin/package.jq:133 | Read-only database users get only a reader key, writers default to the writer key and a mixed workload retains both when separate members need them. |
| declaration-package-cloud-identity | bin/package.jq:148 | Cloud mappings reject ambiguous same-named service secrets, even with separate workloads. |
| declaration-package-provider-id | bin/package.jq:107 | Cloud plans require a supported bindings map and a valid target-specific identifier for each granted bridge resource. |
| declaration-package-provider-scope | bin/package.jq:105 | Only used bucket, topic, subscription and secret identifiers enter each cloud bridge map; local maps stay empty. |
| declaration-package-output | tests/workloads.sh:133 | Plans expose binding identifiers and variable names, not environment values, unrelated provider entries or sensitive resource details. |
| declaration-package-build | bin/package:55 | Only the exact library catalog, reader edge and catalog.index worker with page size 1–100 and nonreserved workload names may be built. |
| declaration-package-directory | bin/package:53 | Packaging must not reuse an existing output path or symlink. |
| declaration-package-artifacts | bin/package:81 | Each image gets only its workload runtime plan and only a catalog host gets migration SQL; build contexts exclude checkout files and runtime credentials. |
| declaration-package-network | deploy/workloads/compose.jq:27 | Only the reader edge publishes a loopback port and split readers receive neither the private SQL network nor the database binding. |
| declaration-package-migration | deploy/workloads/compose.jq:15 | Among application tasks only migration receives the database administrator binding; serving, scheduling and indexing use the restricted role. |
