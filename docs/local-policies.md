# Architectural policy for a local app

Use the native installed CLI from a service or app directory, or set
`SENKETSU_SOURCES` to the checkout-relative app. No daemon or broker is
needed for an inspection. For a runnable rule, start with
[onboarding](../examples/onboarding/README.md#follow-personal-data).

| Command | What it reads | Result |
| --- | --- | --- |
| `policy check [--json]` | Every readable rule and each declaration error | Exit 1 for invalid policy or any deny violation. Warnings alone exit 0. |
| `policy list [--json]` | Readable rules in declaration order, with scope, effect, subjects, source and violation count | Exit 0 even when check would fail. `ls` is an alias. |
| `policy eval EXPR [--subject ID] [--domain ID] [--json]` | A checked expression with optional bindings | A false result is successful. Plain output is a JSON value with the type on stderr. JSON output has `type` and a JSON-encoded string `value`, or `error` on failure. |

`policies` aliases `policy`. The source goes through the compiler-backed
discovery and registration checks, not an inherited catalog. A malformed
graph is a **structural error** even if an upstream policy-only check could
report a pass on the remaining nodes. Senketsu refuses that projection. It
also rejects unresolved aliases, mismatched payloads and unlinked receivers
instead of installing an empty subscription identity. Neither a passing
policy nor `policy eval` grants permission to use a resource. The older
`bin/senketsu policy check FILE` [permission audit](../policy/README.md)
is a separate operation.

## Declarations

`senketsu.app.json` is the root scope, `""`. It permits comments and trailing
commas. `senketsu.domain.json` and `senketsu.service.json` use strict JSON.
A domain has a `name`, optional `description`, `tags` and `policies`. Its
ID joins declared names, not directory basenames. It may share a service
root, but it may not split a service or collide with a sibling domain.
A nested rule sees descendants and links with **either** end in its scope.
App rules run first, then domains by ID, each list in written order.

Use `tags` on a domain or service and literal `.tag("key", "value")`
chains on `Topic.new`, `Subscription.new` and `Job.new` declarations.
`Topic.named` takes no options. Up to 32 distinct keys per declaration:
1–63 lowercase ASCII letters, digits, underscores or hyphens, first
character a letter; `encore` is a reserved prefix. Values use the same
alphabet, may start with a digit or punctuation and can be empty. `tags`
is local. `effective_tags` starts with outer domains, then inner domains,
then the declaration itself. A resource never inherits its owning
service's overrides.

```json
{
  "name": "keep-inside",
  "subjects": ["subscription_link"],
  "require": "within(domain.id, self.service.domain)",
  "effect": "warn",
  "message": "{self.service.name} subscribes across {domain.id}"
}
```

Place this object in `policies` in the users domain to see an incoming
link from mailer. Names must be unique in the file, start with a lowercase
letter, contain only lowercase letters, digits and hyphens, be at most 63
characters, and not end with a hyphen. `subjects` is nonempty and distinct.
`match` is optional. A false match skips the subject. Both it and `require`
must evaluate to Boolean values. Runtime evaluation errors count as
violations. `effect` defaults to `deny`. A malformed declaration is omitted
from the readable list but blocks check. `message` supports checked `{expr}`
placeholders, enum names, comma-separated lists, and doubled braces for
literal braces.

## What expressions see

`app` contains maps of domains, services and resources plus link lists.
`domain` is the declaring domain, or the one selected for `eval`. `self`
is absent from `eval` unless selected. A rule naming multiple kinds can
only read fields common to all of them.

| Subject example | Useful fields |
| --- | --- |
| `domain:shop/identity` | `id`, `parent`, `ancestry`, `depth`, `effective_tags` |
| `service:users` | `name`, `domain`, `root_dir`, `workers`, `language` (`Service.Language.BLOOD`), `serves_traffic` |
| `resource:pubsub_topic:signups` | `id`, `kind`, `name`, `domain`, `pubsub_topic.ordered`, `pubsub_topic.exactly_once` |
| `resource:pubsub_subscription:signups.send-welcome` | `pubsub_subscription.topic`, `.service`, `.message_retention`, `.max_attempts` |
| `resource:cron_job:review-signups` | `cron_job.service`, `.path`, `.schedule` |
| `resource:config:configs.settings` | `config.scope`, `config.service`, `tags` |
| `resource:secret:configs.ApiKey` | `secret.scope`, `secret.service`, `tags` |
| `resource_link:users->pubsub_topic:signups` | `service`, `resource`, `access`, `operations`, `locations`, `crossing` |
| `service_link:front->users` | `caller`, `callee`, `locations`, `crossing` |
| `subscription_link:mailer->pubsub_topic:signups` | `service`, `topic`, `subscription`, `crossing` |

Shared and global config and secret IDs omit the service qualifier. A config
read also links its secret fields. Effective dotenv templates count as
secret reads; `name()` and global availability don't add a grant. Neither
values nor credentials belong in the policy model.

Service links come from declared `calls` (or `clients`) and direct,
compiler-identified `Catalog.resolve`/`Catalog.client` references with
literal caller and target. A lookup contributes a site, not a grant.
`crossing` records the innermost common domain, outward exits and inward
enters. A subscription link goes **from the consumer to the topic**.
Several subscriptions can have the same displayed link ID. Each is
judged; `eval --subject` chooses the first in resource-ID order.

`reaches(service)` follows calls and published topics to every subscriber
and returns distinct reachable resources in ID order. It includes direct
uses, not mere declarations. It doesn't reverse a receive or infer a
service call from a publication. `within(id, domain)` tests ancestry and
`glob(pattern, text)` uses `*` and `?`. Missing tags read as `""` but
`has(self.tags.key)` distinguishes an absent tag from an empty value.
Guard ordinary map keys with `in` or `has` before reading.

The internal native checker and interpreter target the
[v2.0.6 policy surface](https://github.com/encoredev/encore/tree/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_policy):
typed selects and indices, literals, lists, maps, comparisons, arithmetic,
short-circuit logic, conditional expressions, presence, comprehensions
(`all`, `exists`, `exists_one`, `map`, `filter`), conversions, duration and
timestamp values, string functions and the policy host functions. This is
not a claim of general CEL conformance. Regular expressions use the pinned
native Blood `regex` package. Expression length is limited to 16 KiB with
bounded nesting, evaluation steps and intermediate values. Functions
outside the policy checker are errors. The descriptor includes subject
types such as frontend, gateway, endpoint and exposure, but this local
source path only produces the entities in the table, not synthetic nodes
for routes, external providers or unimplemented worker placement.

## Run behavior

Attached `run` clients receive current findings, changes and clears;
`run --json` emits policy events with `ev: "policy"`. `status --json`
contains the active `policy` report. The watcher checks edits on a separate
task and publishes a result only for a current source revision. A structural
failure is reported separately as `structural_error`; the last checked
report and serving resources remain in place. Repair the source to refresh
the report. Use `run new` to replace a serving catalog when permissions,
registrations or executable links change. Reporting an edit does not
hot-swap the worker's authority, rebuild arbitrary code in the background,
implement a deployment gate or stop local Run.
