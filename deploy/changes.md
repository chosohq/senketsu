# Review a Compose change

Use `deploy TARGET protect` **before** the first change to a dedicated storefront project. It enrolls the project once, not just one invocation. Existing unenrolled projects, `run`, `policy check`, `package`, `deploy TARGET plan` and `status` keep their existing workflows. `plan` is a topology sketch with placeholders. It cannot authorize a release.

This is a local operator control, not an IAM installation or a deletion tool. `preview`, `approve` and `reject` inspect the local Docker engine and local inputs. None starts a container or contacts a provider. `up`, `migrate` and `stop` still run **real Compose actions**. Do not execute against a live target without separate authorization.

## Prepare the project

Use a trusted release account on a dedicated Linux Docker host, a local Unix socket, Docker Compose 2.24.4+, Bash, jq, `flock`, Bun 1.5.0 and the [Blood setup](../README.md). Preload the reviewed images, including the PostgreSQL provider and the migration image. Protected releases disable builds and pulling. Supply all [target settings](targets.md) explicitly; protected commands don't read Compose `.env` files.

Keep a private, stable state root on local storage supporting locking and atomic rename. The release account and host tools are trusted. Grant access to the approval step only to authorized infrastructure reviewers for that environment, independently of permission to trigger deployments. Use protected CI steps or a trusted operator and retain the review, commit, reviewer identity and result in your audit system. A plan ID is a content digest, **not** a credential or signature. This CLI does not authenticate a person or implement hosted roles. A user with unrestricted state, checkout or Docker access can bypass host controls.

Example inputs for a new self-hosted project (no credentials):

```sh
umask 077
export SENKETSU_PROJECT=shop-stage
mkdir -p .senketsu
bin/senketsu plan > .senketsu/catalog.json
jq -n --slurpfile catalog .senketsu/catalog.json --slurpfile policy policy/storefront.json \
  '{catalog:$catalog[0],policy:$policy[0]}' > .senketsu/release.json
bin/senketsu deploy self-hosted protect .senketsu/release.json
```

For an existing project pass `--baseline /protected/last-success.json` on **that same protect command**. Use the previous successful [policy report](../policy/README.md), kept separately from the release. The gate re-reads and checks it through the first successful `up`. This imports logical access, not installed provider access: the first review lists all projected grants as new. With no baseline there is no prior deletion inventory, so only start that way for a new project. The first deployment always needs approval.

The release file path is retained; publish subsequent descriptors atomically at that path. Each descriptor and binding map must be one regular UTF-8 JSON file, at most 1 MiB without duplicate keys. Use the catalog exported for the actual images by your trusted build. The review covers the complete descriptor and image references but does not attest that a given binary was compiled from that catalog.

- `catalog` and `policy` are required. Omit `policy.workloads` to derive actual placement. Explicit workloads must match it. The shared workload is `storefront`. For `SENKETSU_LAYOUT=split`, use the [split catalog](isolated/README.md) and `api`/`worker` placement. Don't reuse the shared example's workload list.
- For AWS or GCP **also** provide `identities` (workload to dedicated AWS role ARN or GCP service account email) and `grants` (workload to [bridge operation map](roles/README.md)). These are non-secret references. Keep using the existing per-target bindings. A split release can use `deploy/roles/grants.json` as its `grants` value. A shared release uses one `storefront` key holding the combined grant map, for example `jq '{storefront:(.api * .worker)}' deploy/roles/grants.json` for this fixture. The shared bridge enforces that map under its `api` selector in the common namespace; both processes share its authority. No unscoped fallback or signing delegation.
- Optional object operations require explicit matching action bindings. For a split worker, e.g. `scopes: {"worker":{"put-if-match":{"invoices":"demo-bucket"}}}` supplements its strict base map; the ID must equal the bound bucket. Also request the operation in `grants` and supply all declared rights. A conditional write or delete needs a live read grant on both providers. GCS replacement additionally needs delete. A scope is not a grant.
- The gate records each cloud principal on its bridge as a label. Configure and isolate the **real** identities separately. Compose cannot split a VM's ambient metadata credentials. The grant diff compares workload unions, bridge operations and the exact projected provider actions/conditions, **not** runtime IAM evaluation, policy overrides or SQL memberships. Check installed privileges separately.

For a subscription name shared across topics, use the [qualified consume keys](../codegen/discovery/README.md#reusing-a-subscription-name) in both grants and bindings. Protected split storefront releases still require the original API map and worker resources. The worker can include additional declared messaging bindings and must use `order-placed.issue-receipt` if `issue-receipt` repeats. Its image must address those queues with the [matching topic](../sdk/cloud/README.md#messages). Unprotected split releases retain the fixed map. A physical queue that keeps the same topic, local name and identifier is not a removal merely because its selector changes. Confirm removals by the **prior** selector. A changed physical queue, retarget, grant or principal invalidates the reviewed plan.

## Preview, decide, execute

```sh
bin/senketsu deploy self-hosted preview up > .senketsu/change.json
jq '{id,status,project,target,network,layout,images,policy,access,grants,replacements,removals}' .senketsu/change.json
id=$(jq -er .id .senketsu/change.json)
```

Review the whole proposal. A deny cannot be approved. An invalid baseline, placement or permission projection fails closed. `grants.added` and `grants.removed` include identity changes even if the logical uses did not change. Review the previous and new destinations in `replacements`. `removals` is the exact union of pending stateful removals, subscription retargets and retired or rebound physical identifiers. A still-referenced missing resource is invalid, not confirmable. A removed use alone changes grants, not the inventory of data to discard.

After review, an authorized operator chooses one decision:

```sh
bin/senketsu deploy self-hosted approve up "$id"
# Or, only if these are the exact removals:
bin/senketsu deploy self-hosted approve up "$id" --confirm-remove bucket:unused --confirm-remove cache:old
# Or cancel this revision, including any existing approval:
bin/senketsu deploy self-hosted reject up "$id"
```

Approval never runs the deployment. In the separately authorized execution step use `bin/senketsu deploy self-hosted up --plan "$id"`. Repeat the workflow with `migrate` and `stop` in place of `up` as required by the [operator sequence](targets.md). Migration reviews the owner job and logical proposal, not runtime cloud bridges. Stop reviews a teardown of the Compose project and orphans, not deletion of volumes or data. Neither promotes a new application baseline. An unchanged infrastructure plan (including an app-image-only `up`) still requires its current plan ID but no manual approval. Stale decisions never authorize a different plan.

The gate recomputes the proposal at every step, including the engine, project, target, action, revision, baseline, configuration, image identities, placement and grants. The native Blood decision binds it with OpenSSL SHA-256. Compose executes a re-rendered, checked snapshot using pinned image identities and read-only copies of non-secret mounted configuration. PKI and managed credentials remain external; only their references are covered. Do not put secrets in the descriptor, binding maps, preview, image names, or Compose environment.

## Recovery and limits

`$XDG_STATE_HOME/senketsu/deploy/<project>` (default `~/.local/state/senketsu/deploy/<project>`) holds private state, the approved Compose snapshot and persistent content-addressed mount files. Back it up and keep it available across releases, including when stopped. Do not change users or state roots, edit state, delete mount files while containers use them, or enroll an existing protected project as new. An existing protected container also blocks unguarded mutating commands when the local state directory is missing. A missing directory **and** absent containers cannot be distinguished from a new unprotected project.

Only one change can proceed at a time. Every execution attempt consumes its decision before dispatch. On failure or interruption, inspect the project for partial effects and any remaining migration owner, reconcile the real state, then preview and approve a fresh plan. A successful `up` atomically replaces the active local baseline. There is no automatic rollback, cloud reconciliation or provider deletion; verify drift, backups and actual removal authorization separately. Do not switch live layouts without first stopping the old stack.

`bash tests/approval.sh` exercises the CLI and real Compose rendering against a disposable recording executor. See [release proofs](../sdk/verification/release.md) for the modeled boundary. The [Encore deployment workflow](https://encore.dev/docs/platform/deploy/deploying#approving-infrastructure-changes), [workload IAM](https://encore.dev/docs/platform/infrastructure/iam) and [stateful safeguards](https://encore.dev/docs/platform/infrastructure/managing-infrastructure) describe managed behavior; these local controls do not establish hosted or provider parity.
