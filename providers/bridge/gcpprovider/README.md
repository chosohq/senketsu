# Google Cloud provider

This bridge adapter uses the official Google REST clients. Run it with a dedicated workload identity and [Application Default Credentials](https://cloud.google.com/docs/authentication/application-default-credentials) (ADC). The `cloud-platform` OAuth scope permits the API calls; IAM still controls access. Keep the ADC configuration and workload environment operator-controlled. The adapter uses Google’s default `googleapis.com` service endpoints, rejects API redirects, disables SDK logging and returns bridge errors rather than upstream diagnostics.

Use the `bindings` output from [`deploy/gcp`](../../../deploy/gcp/outputs.tf), not the full IAM resource URIs. `service_bindings` describes suggested per-resource roles, **not grants**. Grant only the relevant roles to each workload.

| Binding value | Role | Permissions used |
| --- | --- | --- |
| Bucket name | [Custom role with only the emitted permissions](https://cloud.google.com/storage/docs/access-control/iam-json) | `storage.objects.get`, `storage.objects.list`, `storage.objects.create`, `storage.objects.delete` (also needed to overwrite) as declared. `role = null` in the plan denotes a custom role. |
| `projects/PROJECT/topics/TOPIC` | [`roles/pubsub.publisher`](https://cloud.google.com/pubsub/docs/access-control) | `pubsub.topics.publish` |
| `projects/PROJECT/subscriptions/SUBSCRIPTION` | [`roles/pubsub.subscriber`](https://cloud.google.com/pubsub/docs/access-control) | `pubsub.subscriptions.consume` |
| `projects/PROJECT/secrets/SECRET` | [`roles/secretmanager.secretAccessor`](https://cloud.google.com/secret-manager/docs/access-control) | `secretmanager.versions.access` |

## Behavior and limits

- Bucket reads and writes are buffered, up to 4 MiB of raw bytes. `IfAbsent` sends `ifGenerationMatch=0` in one multipart upload. Listing returns one page of names and sizes (default 100, maximum 1,000); pass the opaque cursor back with the same prefix.
- Publish sends one nonempty payload up to 256 KiB, without an envelope. The returned ID is assigned by Pub/Sub and is stable on redelivery, not on repeated publishes.
- Pull requests one delivery with `returnImmediately=true` and a two-second deadline, shortened by any earlier caller deadline. This favors short requests over throughput. An empty reply means `ErrNotFound`, not proof that the backlog is empty. A timeout means `ErrUnavailable`. Back off between empty pulls.
- Acknowledge with the **current delivery’s token**, not the message ID. Retry sets the ack deadline to zero; redelivery timing and dead lettering are controlled by Pub/Sub. There is no lease extension or exactly-once processing. Handle duplicates and finish before the subscription’s ack deadline.
- Secret reads access `versions/latest` (up to 64 KiB). Provision an enabled version separately; Terraform only creates the container. The adapter does not cache values or fall back to older versions.

## Object conditions

The [optional object operations](../README.md#optional-object-operations) use `Objects.Get` without media for attributes. Media reads request stored bytes, verify generation for historical access and require a consistent 206 and `Content-Range` for byte selections. A history page uses `versions=true`; historical reads and permanent deletes use a specific `generation`. To preserve older contents on overwrite, configure Object Versioning separately. This is not a soft-delete recovery API.

The content revision is the generation, **not** the metadata ETag. Live replacement and deletion send `ifGenerationMatch`; create-only still sends zero. Replacing metadata needs `storage.objects.get` and `storage.objects.update` and uses a metadata GET followed by PATCH, explicitly removing omitted keys. Both calls check the live generation and the patch also checks the observed metageneration. A competing edit can therefore fail the patch with a precondition error instead of producing a mixed map. A completed metadata-only edit does not invalidate a content condition.

Run `go test -race ./gcpprovider` from `providers/bridge`. The tests exercise the Google clients against in-memory HTTP stubs, not deployed resources, IAM grants or live ADC token exchange.
