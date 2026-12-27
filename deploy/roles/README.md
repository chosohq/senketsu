# Provider operation grants

The [storefront example](grants.json) restricts the [loopback bridge](../../providers/bridge/README.md) to the operations used by each Blood process:

| Bridge role | Allowed operations |
| --- | --- |
| `api` | Read `ReportsKey` at startup and get objects from `invoices`. The API commits the outbox in PostgreSQL; it never publishes directly to the cloud. |
| `worker` | Publish to `order-placed`, pull/ack/retry `issue-receipt`, create objects in `invoices` and get existing objects to compare bytes after a conflict. |

Neither role can list, delete, overwrite or sign URLs. Reads apply to the entire bound bucket, not just one order or key prefix. The file is an operator-reviewed allowlist, not an IAM policy or automatic source inference.

## Wiring

Run one bridge alongside each workload **in its own network namespace**. Example environment on the API bridge, in addition to the existing provider target and identity settings:

```sh
SENKETSU_BINDINGS=/config/bindings.json
SENKETSU_GRANTS=/config/grants.json
SENKETSU_PROVIDER_ROLE=api
```

Mount both files read-only. Use `worker` on the worker bridge. The same grants file works with either role's filtered bindings: only the selected role's resources must be bound. Do not include secret values or credentials. Restart the bridge to change the configuration. Do not set a role on a bridge shared by the API and worker: every caller on that loopback interface has exactly the same access. There is no role header. Use separate provider identities, least-privilege IAM, network isolation and database permissions as well.

Both new variables must be absent for the legacy binding-only mode. An empty, missing or invalid setting in scoped mode fails startup. Both files must be single JSON documents of at most 1 MiB, without duplicate object keys. Scoped bindings cannot alias one physical target under multiple names of the same kind.

## Map format

Each entry is `role → kind → logical name → array of actions`. Only `api` and `worker` are accepted role names. Each role, group and action list must be nonempty. Use exact [logical names](../../sdk/cloud/README.md#operations-and-limits), not physical IDs or patterns. The bridge checks all roles for malformed entries, even when only one role is selected. Unknown kinds, unsupported actions, duplicate grants and missing selected-role bindings are startup errors.

| Kind | Supported grants |
| --- | --- |
| `bucket` | `get`, `create`, `put`, `list`, `delete`, `sign-download`, `sign-upload` |
| `bucket` (additional opt-in) | `attrs`, `attrs-version`, `get-range`, `get-version`, `list-versions`, `delete-version`, `create-with-attrs`, `put-with-attrs`, `put-if-match`, `delete-if-match`, `replace-metadata-if-match` |
| `secret` | `get` |
| `topic` | `publish` |
| `subscription` | `pull`, `ack`, `retry` |

`create` authorizes the existing `put` endpoint **only** with `if_absent: true`. `put` also authorizes replacement; do not combine it with `create` for the same name. Signing still requires a matching [signing binding](../../sdk/cloud/README.md#signed-links). Editing the map changes the role's access; neither a binding nor a role name alone grants an operation in scoped mode. A denied operation returns HTTP 403 without calling the provider.

For [additional object operations](../../providers/bridge/README.md#optional-object-operations), put the same physical identifier under `bucket` and under each selected action in the bindings file. For example, `{"bucket":{"files":"shop-files"},"get-range":{"files":"shop-files"}}` permits a matching role to request `get-range`. Packaging retains only actions matching the workload's declared resource uses. This is not a substitute for scoped mode: a binding-only bridge admits every enabled operation for that bucket.

## Preview provider permissions

`package permissions` combines the split catalog and topology with a provider binding file and an explicit bridge allowlist. It runs locally and makes no IAM changes.

```sh
mkdir -p .senketsu
SENKETSU_ENTRY=storefront.api.main bin/senketsu plan > .senketsu/split.json
bin/senketsu package permissions .senketsu/split.json deploy/isolated/topology.json development aws \
  /secure/identifiers.json deploy/roles/grants.json
```

Use `gcp` instead of `aws` with the matching provider identifiers. Each role must correspond to a workload with provider bindings. Each operation must be supported by the workload's declared uses. Missing roles, unknown groups, conflicting grants and physical aliases are errors. Signed delegation is outside this preview and is rejected. Use `policy check` with workload scope to review inherited access within a role.

- AWS previews are commercial-partition identity policy statements. `create` requires an [If-None-Match condition](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-writes-enforce.html). The SDK sends `*`. `s3:ListBucket` is included for a reader **only when the catalog explicitly grants list**, so a missing object can produce [404 rather than 403](https://docs.aws.amazon.com/AmazonS3/latest/API/API_GetObject.html). This is a provider permission, not a bridge list operation. Keep the role's other policies equally narrow.
- GCP previews list exact permissions by resource for custom role review. A replacing `put` requires both [create and delete](https://cloud.google.com/storage/docs/access-control/iam-permissions). Subscriber pull, ack and retry share the same provider permission, even though they are separate bridge grants.

AWS and GCS conditional writes, deletes and metadata replacement require a live read grant (`get`, `attrs` or `get-range`). A replacing GCS upload, including `put-if-match`, requires `delete` or `delete-if-match`. The AWS preview separates archived versions from live objects and checks for the conditional header on conditional actions. The generated policy is the **union** of requested operations: an unconditional write also granted on that bucket still permits replacement. Object metadata, byte ranges and version operations can share provider permissions that are broader than the bridge grant. Review both layers.

These previews do not simulate effective access. They exclude KMS key policies, trust relationships, service agents, organization rules, ACLs, SQL and Redis users. Never attach policies automatically or share one identity across the two workloads.

## Local verification

Run `bash tests/roles.sh` from the repository root with Go 1.26+, Bash, jq and Linux Docker. It builds the real bridge and the separate test emulator, runs containers with networking disabled, and tests the restrictive map against deliberately broad synthetic bindings. Only denied operations are submitted to the real bridge. The two emulators share a disposable local directory via `FIXTURE_OBJECTS`, read-only for the API and writable for the worker. Use a fresh directory supporting hard links, run both processes as the same UID and mount `/fixture/key` only on the API fixture. Queue state stays in the worker fixture. The real bridge has no emulator or file-storage switch. No cloud IAM, live resource or deployment behavior is verified.
