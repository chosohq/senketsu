# Deploy typed application config

Start with the catalog compiled from the application and a reviewed
[workload topology](../deploy/workloads/README.md). A `config` resource with
a nonempty `config_schema` carries its generated JSON Schema **as a string**.
The declaration, not the deployment input, controls its type and audience.
Never store credentials in config, schemas, plans or images.

| Declaration | Topology key | Who receives the value |
| --- | --- | --- |
| Service (`service: "orders"`, no `config_scope`) | `config.orders.Checkout` | `orders` with a declared `config:read` use |
| Shared (`service: ""`, `config_scope: "shared"`) | `config.shared.Flags` | Only services with a declared `config:read` use |
| Global (`service: ""`, `config_scope: "global"`) | `config.all.Banner` | Every service, without a use edge |

`shared` and `all` are reserved service names. Two services can each own
`Checkout`. A shared or global name cannot also be service-owned. Supply one
value per declaration, not separate overrides for different readers of an
app-wide config. Leave code-defaulted values out; an absent value must pass
full validation against `{}`. A declaration with no authorized recipient
cannot receive a value.

For example, if `orders` and `billing` each read their own `Checkout` and
only `orders` reads `Flags`, this topology supplies distinct limits, one
shared flag and an app-wide banner:

```json
{
  "groups": {"api": ["orders", "billing"]},
  "config": {
    "orders": {"Checkout": {"limit": 3, "discount": 2}},
    "billing": {"Checkout": {"limit": 8}},
    "shared": {"Flags": {"express": false}},
    "all": {"Banner": {"enabled": true}}
  },
  "preview": {
    "name": "pr-17",
    "config": {
      "orders": {"Checkout": {"discount": null}},
      "shared": {"Flags": {"express": true}}
    }
  }
}
```

```sh
bin/senketsu setup
bin/senketsu plan > catalog.json
bin/senketsu package plan catalog.json topology.json development
bin/senketsu package plan catalog.json topology.json preview
```

Use the same inputs with `package build ... --entries FILE` or add
`--mount-runtime` to promote the image. The topology contains deployment
values, not paths to local files. No developer override or local secret file
is read. Both layers are checked independently even if preview isn't selected.
JSON Merge Patch merges objects, replaces lists and scalars and removes fields
set to `null`. The resulting value must satisfy the complete schema. In the
example, preview restores the code default for `orders.Checkout.discount`;
deleting a required field instead stops packaging. Legacy schema-less
settings such as the library example's `PageSize` still require an explicit
service read and an integer in `0..2147483647`.

## Access, artifacts and startup

- The policy check retains explicit config uses and includes global access in
  effective service checks and workload permissions. A workload rule checks
  **every** member of a process, including nonreaders colocated with a reader.
  Policy reports include identities and scopes, not schemas or values. The
  saved-catalog policy mode checks the permission graph; use packaging for
  schema and value admission.
- The packager uses Blood to validate the original JSON, project
  `app_configs[service][name]`, and write per-workload documents without
  converting typed numbers through floating-point arithmetic in jq. Keep the
  emitted runtime files byte-for-byte when pinning them. Third-party JSON
  tooling that parses every number as a double can corrupt 64-bit integers.
  The catalog and topology are each limited to 1 MiB, with a 16 MiB limit on
  projected config copies, up to 65,536 declaration/reader pairs, and 16 MiB
  per typed runtime document.
- Declare every secret in the config's own scope and grant each service or
  shared config reader the corresponding secret read. A required field cannot
  reference an optional secret. Omit the secret field from deployment values.
  Placeholders used for native decoding never enter `app_configs`. Resolve
  credentials through the workload's secret reader at runtime.
- `Deployment.load(plan)` and `Workload.load(plan, path)` check config before
  returning. `Runtime.run` uses that workload gate before listening. Mounted
  images also check against their packaged config declarations before launching
  the application. To decode a typed snapshot, use
  `key.deployed(plan, reader, deployment)` and read from the resulting cell;
  missing optional fields take their Blood defaults. Treat invalid bindings
  as a startup failure, then correct and reapprove the release input.
- Placement filters delivery, not process memory. Do not colocate services that
  require separate trust boundaries. A package gives each app config one value;
  independent custom mounts must be kept consistent by the operator.

## Mounted release formats

For [infra JSON or runtime JSON/protobuf](../deploy/workloads/runtime-inputs.md),
use `app_configs` in the corresponding wire format, **not** the topology map.
An infra example for the grouped preview:

```json
{
  "app_configs": [
    {"service": "orders", "name": "Checkout", "value": {"limit": 3}},
    {"service": "billing", "name": "Checkout", "value": {"limit": 8}},
    {"name": "Flags", "value": {"express": true}},
    {"name": "Banner", "value": {"enabled": true}}
  ]
}
```

Use a `service` for each service-owned value. For an app value omit it. In
runtime config the counterpart is `encore_name`, `services` and JSON bytes
in `value` (base64 in runtime JSON). Empty recipients infer one unambiguous
declaration. `["*"]` selects the image's authorized app audience, never an
extra reader. If listing recipients explicitly, name the exact reader set
of that declaration on this image once. Unknown, repeated, ambiguous or
split values fail. An injected `json_schema` cannot replace the image schema.

See the [development](https://encore.dev/docs/rs/develop/config) and
[runtime](https://encore.dev/docs/rs/runtime/config) guides, Encore v2.0.6
[config matching](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_runtimecfg/src/slice.rs#L151-L223),
[slice tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_runtimecfg/src/slice/tests.rs#L509-L710)
and [startup validation](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/config/mod.rs#L57-L156).
The [nightly runtime](https://github.com/encoredev/encore/blob/60eb09d2ff79e6b3ffa8f5e5bea8af5480fc3f76/crates/encore_sdk_core/src/config/mod.rs)
retains these startup checks. Senketsu keeps same-name values separate by
service even in one process and requires complete delivery to app readers on
that image. Run `bash tests/config-deploy.sh` for the offline scenarios and
`bin/senketsu verify` for the [finite decision models](../sdk/verification/configdeploy.md).
