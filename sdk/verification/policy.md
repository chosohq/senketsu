# Architectural policy in a local Run

The exact decision models exercise the native reader, typed checker, evaluator,
projected graph and launcher on fixed declarations, expressions and edits. The
finite topology has one topic, two subscriptions, three services, one optional
caller cycle, three named domains and the implied root. Positions, worker names,
keys and values are representative, not all strings, byte layouts or graphs.
The update model abstracts the compiler, subscription authority, a concurrent
edit during evaluation and a single Run generation. The installed `namedcheck.main`
policy mode checks the actual source spans, invalid inputs, edit stream, process
identities and ACKs. No proof of filesystem, scheduler, network, arbitrary CEL,
regular expressions, compiler correctness, unbounded liveness or external IAM.

| Rule | Source | Guarantee |
| --- | --- | --- |
| policy-dispatch | sdk/cmd/launcher/main.blood:13 | Only a selected local application enters the policy path, including the plural alias. |
| policy-document | sdk/internal/apppolicy/manifest.blood:96 | Permit comments and trailing commas only in the app, preserve source spans and reject duplicate structural keys. |
| policy-tags | bin/discovery/source.blood:178 | Resource tags use literal unique pairs within the shared portable key, value and count limits. |
| policy-domain | sdk/internal/apppolicy/model.blood:163 | Construct ancestry by exact parent identity, including root, refusing missing parents or sibling collisions. |
| policy-inheritance | sdk/internal/apppolicy/model.blood:188 | Service overrides change its own effective tags, not its resources, parent or neighbors. |
| policy-override | sdk/internal/apppolicy/model.blood:212 | A resource's direct tag, including an empty value, wins only on that resource. |
| policy-presence | sdk/internal/apppolicy/eval.blood:46 | Absent tags select as empty via field or index without becoming present; ordinary missing map keys fail. |
| policy-sites | sdk/internal/apppolicy/model.blood:269 | Group operation sites, preserve position and distinguish publisher WRITE on topic from receiver READ on the full pair. |
| policy-references | bin/discovery/policy.blood:63 | A literal service lookup and a manifest call share a directed target but preserve both sites. Lookup alone never adds a declared permission. |
| policy-workers | sdk/internal/apppolicy/model.blood:345 | A checked assignment adds a worker field to its subscription without a new service, grant, or call. Reject missing and foreign assignments on a worker-only service. |
| policy-names | sdk/internal/apppolicy/report.blood:186 | Subject lookup is exact, has no ambient self or implicit fallback and requires a real domain. |
| policy-reach | sdk/internal/apppolicy/model.blood:306 | Traverse only directed calls and actual publish-to-subscriber edges, deduplicate fanout, and terminate cycles. |
| policy-crossing | sdk/internal/apppolicy/model.blood:252 | Determine the common domain and ordered exits and enters from the operating service to the target, never reverse message flow. |
| policy-scope | sdk/internal/apppolicy/report.blood:283 | Select entities by ancestry and links by either end, preserving distinct channels even when displayed IDs coincide. |
| policy-declare | sdk/internal/apppolicy/declare.blood:115 | Invalid names, subjects, effects, fields and missing requirements cannot enter the readable list. |
| policy-duplicate | sdk/internal/apppolicy/declare.blood:165 | Reserve a valid policy name even after a type error, but only within its own declaration list. |
| policy-check | sdk/internal/apppolicy/check.blood:55 | Require a Boolean or dynamic condition, common fields, valid functions and typed enum comparisons before judging any subjects. |
| policy-operators | sdk/internal/apppolicy/eval.blood:135 | Honor precedence, conditional branches, checked arithmetic and short-circuiting; no silent success on invalid operands. |
| policy-macros | sdk/internal/apppolicy/eval.blood:84 | Comprehensions respect lexical binding, quantifiers and the values of each element. |
| policy-functions | sdk/internal/apppolicy/operations.blood:278 | Evaluate domain, glob, strings, duration and pattern functions without treating unsupported or invalid expressions as matches. |
| policy-template | sdk/internal/apppolicy/report.blood:202 | Check placeholders and brace escapes; render enum and list names without converting a formatting failure into a pass. |
| policy-errors | sdk/internal/apppolicy/report.blood:215 | Fail closed per subject on missing map reads or non-Boolean dynamic results in either match or require. |
| policy-verdict | sdk/internal/apppolicy/report.blood:63 | Unreadable policies block independently; only deny violations block among readable policies, with matches and counts per rule. |
| policy-origin | sdk/internal/apppolicy/report.blood:224 | Trace the deciding tag to its domain or override and the precise expression through JSON escapes. |
| policy-operation | bin/discovery/policy.blood:9 | Publish violations point at the actual usage, not a topic declaration or an alias; names alone authorize no writes. |
| policy-replay | sdk/internal/apppolicy/report.blood:271 | Repeating judgement or removing and restoring a publish edge does not accumulate or retain obsolete results. |
| policy-reload | cli/pubsub/daemon/session.blood:77 | Only stable current edits may replace findings. Invalid structural edits preserve the last checked model until repair. |
| policy-delivery | cli/pubsub/daemon/session.blood:125 | Policy results do not stop a valid Run, restart for descriptive edits, create a grant or change whether an authorized message can be acknowledged. |
