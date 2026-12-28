# Offline provider permission previews

## Assumptions and limits

The boundary is the local projection in bin/permissions.jq, reached through bin/package:69. The packager has selected AWS or GCP, checked JSON file size, syntax and unique keys, validated identifiers, and built a plan with workload grants and filtered bindings. The model uses the SDK's workload grant lookup over hosted services to represent the union in bin/package.jq:125. A permission is evaluated for the whole workload, not one HTTP caller. The reviewed storefront operation map is narrower than those declarations.

The pure Blood model represents jq objects as collections of logical requests, bindings and per-resource decisions. It explores finite role, kind, name, action and grant partitions, and histories of up to three operations in varying orders before publishing or rejecting the preview. Provider checks compare exact actions, conditions and resource identifiers, including leading-zero account numbers. The storefront check decodes an embedded copy of deploy/roles/grants.json and checks it against an independent role matrix. Keep that fixture synchronized when the reviewed map changes.

No real identities, provider calls or credentials are inputs. Preview generation has only success-document and diagnostic outcomes, not an IAM installation step. The proof is about this projection model; it does not run jq inside the checker, validate arbitrary JSON parsers, enforce the Go bridge at request time, establish effective IAM, or prove deployment isolation. The executable checks in tests/permissions.sh and tests/roles.sh remain separate evidence.

| Rule | Source | Safety contract |
| --- | --- | --- |
| permissions-role-set | bin/permissions.jq:86 | The nonempty set of grant roles must equal exactly the provider-bound workloads and contain only api or worker. |
| permissions-map-shape | bin/permissions.jq:13 | Require a nonempty object per role, a nonempty target object per supported kind and a nonempty string array per logical target. |
| permissions-distinct-actions | bin/permissions.jq:18 | Reject repeated actions on the same target without conflating equal actions on different targets or roles. |
| permissions-write-modes | bin/permissions.jq:19 | Reject combined create and put for the same bucket in one role, regardless of order. |
| permissions-operation-vocabulary | bin/permissions.jq:8 | Accept only the supported action vocabulary for each provider kind, excluding signed delegation, and translate each operation to its declared catalog permission. |
| permissions-workload-grants | bin/permissions.jq:28 | Every requested operation must be authorized by a matching kind, logical name and translated action in the same workload's declared uses. |
| permissions-binding | bin/permissions.jq:23 | Resolve each operation to its own role's exact kind and logical name, rejecting missing bindings rather than falling back to another role or target. |
| permissions-alias | bin/permissions.jq:65 | Reject two logical names bound to the same physical identifier within any one workload and kind, even for bindings not requested in the grant map. |
| permissions-subscription-target | bin/package.jq:173 | Distinct subscription grants cannot share one physical queue even across workloads; pull, ack and retry must resolve the requested qualified key in that role. |
| permissions-atomic-preview | tests/permissions.sh:31 | A malformed or unauthorized role invalidates the entire preview without emitting a partial role document or exposing raw input in diagnostics. |
| permissions-canonical-operations | tests/permissions.sh:61 | Preserve plan metadata and emit exactly the requested operations sorted by kind, name and action with deterministic provider output independent of input order. |
| permissions-storefront-roles | deploy/roles/README.md:7 | The reviewed API map grants only report-secret and invoice reads; the worker map grants invoice get and create, order publication and receipt pull, ack and retry only. |
| permissions-aws-resources | bin/permissions.jq:35 | Produce unique commercial AWS Allow statements confined to the selected resources, using bucket ARNs for listing and object ARNs for object actions. |
| permissions-aws-create | bin/permissions.jq:45 | Create-only writes map to PutObject with s3:if-none-match present, ordinary replacement does not require it. |
| permissions-aws-list | deploy/roles/README.md:55 | Add ListBucket for a live read only when that same workload declares list on that bucket, without adding a bridge operation or duplicating explicit list access. |
| permissions-aws-queue | bin/permissions.jq:48 | Convert the SQS URL's region, account and queue into the matching ARN and map pull, ack and retry separately to receive, delete and change visibility. |
| permissions-aws-named | bin/permissions.jq:51 | SNS publish and Secrets Manager read target exactly the corresponding bound ARN and never grant each other's actions. |
| permissions-gcp-resources | bin/permissions.jq:55 | GCP permissions target only the corresponding full Storage, Secret Manager or Pub/Sub resource names with no unrelated bindings. |
| permissions-gcp-replace | bin/permissions.jq:77 | A replacing GCS put requires explicit delete on the same bucket in the same role; create alone grants no delete permission. |
| permissions-gcp-grouping | bin/permissions.jq:80 | Emit one unique permission set per physical resource, collapsing subscriber pull, ack and retry into consume while preserving each requested bridge operation. |
| permissions-object-binding | bin/package.jq:112 | Retain each optional action only for an exact bucket identifier and an authorized workload use, never from another role or another name. |
| permissions-object-request | bin/permissions.jq:26 | A base bucket alone, a mismatched identifier or a different action binding cannot authorize an optional operation. |
| permissions-conditional-read | bin/permissions.jq:67 | AWS and GCS conditional writes, deletes and metadata replacement need an explicit read of the live object in the same bucket and role. A version read is insufficient. |
| permissions-object-aws | bin/permissions.jq:38 | Project archive and live actions to their respective object or bucket ARNs, require the appropriate conditional header, and never imply live listing for a version read. |
| permissions-object-gcp | bin/permissions.jq:56 | Project only the appropriate get, list, create, update or delete permission for each optional operation, with no cross-bucket substitution. |
| permissions-object-replacement | bin/permissions.jq:77 | Replacing GCS writes, with or without a precondition, require a same-role live deletion grant. Archive deletion does not suffice. |
| permissions-source-operations | bin/permissions.jq:24 | A source-backed bucket grant needs the exact requested provider operation at a use in the same workload and bucket in addition to a compatible action. |
| permissions-source-scope | bin/package.jq:113 | Project an optional bucket operation only when the source requests it and its physical mapping matches in the same workload. Unsupported native operations confer no guessed bridge grant. |
| permissions-source-alias | bin/package.jq:175 | Two distinct used source buckets or two distinct published source topics may not share a physical target, even across workloads. Repeated uses of one resource are valid. |
