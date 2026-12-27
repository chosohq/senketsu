# Cloud identity bridge

The [Blood SDK](../../sdk/cloud/README.md) and worker implement the application-facing contract. This separate Go process confines the provider SDKs, credential lookup, signing and remote TLS to a loopback adapter. It is not an HTTP forward proxy. Use one provider per network namespace: [AWS](awsprovider/README.md) or [Google Cloud](gcpprovider/README.md).

`SENKETSU_TARGET` selects `aws` or `gcp`. `SENKETSU_BINDINGS` names a read-only JSON file containing logical-to-physical maps from the matching Terraform `bindings` output. See [deployment](../../deploy/targets.md#cloud-only) for the storefront keys and IAM. Load only identifiers for this workload, never credentials or secret values. Recreate the bridge after changing the file. Secrets are addressed by name, not service scope; do not combine workloads with conflicting names.

To restrict operations as well as names, mount a reviewed [grant map](../../deploy/roles/README.md) read-only, set `SENKETSU_GRANTS` to its path and `SENKETSU_PROVIDER_ROLE` to `api` or `worker` **on the bridge**. Each bridge serves one role. Setting either variable without a valid pair fails startup before provider initialization. With neither variable present, the original binding-only mode remains active. Duplicate JSON keys are invalid in both modes.

The only listener is `127.0.0.1:9410`. `POST /v1/{kind}/{logical-name}/{action}` requires `X-Senketsu-Provider: 1`, the literal loopback authority and no browser origin. The server checks the binding and supported operation, enforces body limits and caps active operations at 16. Calls to a provider have an eight-second context deadline. Results use the [wire envelope](contract/contract.go); bodies are padded base64. Errors return status codes without upstream diagnostics. There is no automatic replay of ambiguous writes. `GET /healthz` and `/provider health` check the listener, not remote authorization.

Anyone sharing this namespace can call the bridge. Never expose the port, attach untrusted workloads, log payloads or accept resource names from end users. The bridge does not enforce per-caller IAM within the pod. Credentials are resolved by the provider SDKs, not passed through Blood.

From the repository root:

```sh
(cd providers/bridge && go mod verify && go vet ./... && go test -race ./...)
bash tests/roles.sh
bin/senketsu provider
```

The production image contains only the compiled bridge over the pinned nonroot base. `tests/cloud.sh` separately builds the in-memory fixture under `testdata/` and mounts it over the executable in a disposable deployment. `tests/roles.sh` checks denied operations on the shipped bridge binary and exercises both roles on isolated fixture processes with shared disposable object storage. No runtime switch enables this fixture in the shipped binary. SDK transport tests exercise provider serialization and error handling without contacting cloud services.
