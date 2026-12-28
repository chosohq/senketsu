# Check declared resource access

For CEL rules evaluated against native applications by the installed
`.senketsu/bin/senketsu`, see [local policies](../docs/local-policies.md).
The file-based permission audit below is a different command.

`bin/senketsu policy check` is a **local CI check**, not runtime authorization. It reads a compiled Blood catalog and a JSON policy. It never deploys, changes IAM, deletes data or starts services. `run` does not read the policy. For the storefront Compose release gate, [protect the deployment project](../deploy/changes.md). A successful check or `--confirm-remove` here is not a deployment approval.

```sh
bin/senketsu policy check POLICY [--catalog FILE] [--baseline REPORT] [--confirm-remove ID]...
```

Paths are relative to the checkout root. By default the CLI runs `bin/senketsu plan` (including the build for `SENKETSU_ENTRY`). Use `--catalog` for a saved plan from a trusted build or a fixture; this mode needs only Bash, jq and the checkout. It validates the policy-relevant graph, not routes, schedules or whether the source actually uses the listed permissions.

| Exit | Meaning |
| --- | --- |
| `0` | No denies or pending removals. Warnings can still be present. |
| `1` | At least one deny or an unconfirmed stateful removal. |
| `2` | Invalid arguments, build failure, unreadable or invalid input, or a stale/duplicate confirmation. |

For `0` and `1`, stdout is one deterministic JSON report. Read `findings` and `pending_removals` before accepting a change. Input errors go to stderr. Do not pipe the command into `jq` without `set -o pipefail` in CI: that can mask a failed check.

## Rules and workload identities

```sh
mkdir -p .senketsu
bin/senketsu plan > .senketsu/catalog.json
bin/senketsu policy check policy/storefront.json --catalog .senketsu/catalog.json > .senketsu/report.json
jq '{findings, workloads, permissions}' .senketsu/report.json
```

The [storefront example](storefront.json) warns on the `reports` service's declared `database:orders` write. Omit `"effect": "warn"` to block that edge. No policy is loaded implicitly.

- `app` must equal the catalog's app. `rules` is required; `[]` requests an audit without restrictions.
- Each rule needs a unique `id`, an exact `kind` and `action`, and an `allow` list of distinct service names. `allow: []` permits nobody. An optional `name` selects an existing resource of that kind; omitting it selects all such resources. For scoped secrets and config it matches all scopes with that name. Effects are `deny` (default) or `warn`. Every matching rule is checked independently. Unmatched uses have no restriction. These are fixed selectors, not CEL.
- Rule IDs and workload names are 1–63 lowercase ASCII letters, digits or hyphens, starting with a letter and ending with a letter or digit. Unknown policy fields, duplicate keys, invalid references, duplicate uses and multiple documents in a file are errors.
- `uses` in the compiled catalog must explicitly list `{service, kind, name, action}` edges. Ownership and service calls do **not** grant access. A service may refer only to its own scoped secrets, config and subscriptions. Use `topic.subscription` for a subscription name declared on multiple topics, in both edges and named rules. A unique subscription retains its short name. Other kinds resolve by kind and name across services. The checker cannot detect an omitted declaration.
- Without `workloads`, each service has a separate hypothetical identity. Otherwise provide a complete partition, one `{name, services}` per workload. `permissions` is the deduplicated union of members' uses, including the resource owner. Members of the same workload could receive access they did not declare.
- Rules check **declared uses** by default. Add `"scope":"workload"` to a rule to check each member of each workload against the union instead. A member need not call the resource to violate this rule. Findings include `workload`, `service` and the actual `owner`, even for two service-scoped secrets with the same name. For example, `{"id":"no-inherited-writes","scope":"workload","kind":"database","action":"write","allow":["orders","reports"]}` rejects grouping an unprivileged web service with either writer. Splitting their identities can remove the violation without changing the catalog. Keep the declared groups aligned with the deployment; neither list is a provider IAM policy.

| Kind | Actions |
| --- | --- |
| `database`, `cache` | `read`, `write` |
| `bucket` | `read`, `write`, `list`, `delete` |
| `topic` | `publish` |
| `subscription` | `consume` |
| `secret`, `config` | `read` |
| `cron` | `run` |

## Review a proposed change

Use a previous **successful report**, not a catalog, as the baseline. In CI, protect it separately from the proposed change and retain it until review succeeds. The checker recomputes its permissions and findings, but does not authenticate the artifact. With no baseline `changes` is `null`: this is an initial snapshot, **not a removal check**.

```sh
mkdir -p .senketsu
catalog=policy/fixtures/catalog.json
jq '.rules[0].effect = "warn"' policy/fixtures/deny.json > .senketsu/split.json
bin/senketsu policy check .senketsu/split.json --catalog "$catalog" > .senketsu/before.json
bin/senketsu policy check policy/fixtures/grouped.json --catalog "$catalog" \
  --baseline .senketsu/before.json > .senketsu/grouped.json
jq '.changes' .senketsu/grouped.json
```

In this example `web` declares no uses, but shares `backend` with the writers. The six logical uses do not change. The split identities' six permissions are removed and five permissions are added to `backend`: both writers need the same database write, but their same-named secrets are distinct. `changes` shows `added` and `removed` rows for services, resources, uses, workloads, rules and proposed permissions. A rule edit removes its old row and adds its replacement. These are local differences, not observations of deployed state.

```sh
jq '.resources |= map(select(.kind != "cache"))' "$catalog" > .senketsu/after.json
bin/senketsu policy check .senketsu/split.json --catalog .senketsu/after.json \
  --baseline .senketsu/before.json > .senketsu/preview.json
```

That command exits `1` with `pending_removals: ["cache:sessions"]`, even though the cache has no declared uses. After reviewing that specific change, repeat the check with `--confirm-remove cache:sessions`. Confirmation acknowledges only that local preview and cannot override a deny.

Databases, caches, buckets, topics, subscriptions and secrets require confirmation. Retargeting a subscription also requires confirmation. Cron and config changes are shown but do not block. Resource IDs are `kind:name`, except for scoped secrets (`secret:service:name`). For repeated subscription names use the **baseline** key, e.g. `subscription:orders.paid.notify`. The surviving pair is not a removal when its selector shortens. Repeat `--confirm-remove` for each pending ID; there is no blanket approval. Review real replacements, drift, backups, permissions and provider plans separately.

Run `bash tests/policy.sh` to exercise the fixtures and the compiled storefront, or pass a trusted compiled storefront plan as its only argument to reuse an existing build. Keep secret **values** out of all inputs and reports.
