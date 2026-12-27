# Runtime inputs and SDK metadata

Build once with [`--entries FILE --mount-runtime`](README.md#promote-one-image).
Use the generated Compose file for the default native format. For a different
release input, use the same image **without** the native bind mount and
`SENKETSU_DB_*` or `SENKETSU_SERVICE_*` variables. No runtime file, checksum or
credential is added to the image. The mounted image still requires its default
`SENKETSU_RUNTIME=/app/runtime.json` and an independently reviewed
`SENKETSU_RUNTIME_SHA256`. Baked images do not support switching formats.

## Select one input

The first **present** variable wins, in this order:

| Variable | Input | What the release pin covers |
| --- | --- | --- |
| `ENCORE_INFRA_CONFIG_PATH` | Absolute path to [infra JSON](https://encore.dev/schemas/v2/infra.schema.json), with the fields below | Exact file bytes |
| `ENCORE_RUNTIME_CONFIG` | Standard base64 of an `encore.runtime.v1.RuntimeConfig` protobuf, `gzip:` followed by base64 of the gzipped protobuf, or runtime JSON | Exact UTF-8 value, including prefix, padding and whitespace |
| `ENCORE_RUNTIME_CONFIG_PATH` | Absolute path to raw protobuf, gzipped protobuf or runtime JSON. Not base64 text. | Exact file bytes, before decompression |
| None | Original Senketsu workload JSON at `/app/runtime.json` | Exact file bytes, as before |

Invalid input, even an empty higher-priority selector, stops the launch. A
lower-priority variable is not a fallback and is removed from the child. The
inline decoder accepts ASCII whitespace inside base64 and legacy unpadded
URL-safe base64. A file beginning with whitespace before `{` is tried as
runtime JSON first, then as a possible binary message (field 1, length 123
starts with `0a 7b`). Encoding infra JSON as base64 is **not** a runtime config.

Use a regular read-only file, not a final symlink, and keep its path and
contents immutable. The launcher refuses a competing `/app/runtime.json`
unless that is the explicitly selected file. The input and inflated message
limit is 16 MiB each. JSON depth is limited to 48, protobuf fields to 65,536
per message. Usual OS limits on process arguments and environment still apply;
the generated scope and each database URL are limited to 124 KiB. Prefer the
file transport for large values. A pin detects drift, not someone who controls
both the deployment and the pin. Do not compute the trusted pin at boot.

## Run the promoted hello image

For the `hello` image built in [promote one image](README.md#promote-one-image),
save this non-secret input as `hello.infra.json`:

```json
{
  "$schema": "https://encore.dev/schemas/v2/infra.schema.json",
  "metadata": {
    "app_id": "hello", "env_name": "staging", "env_type": "production", "cloud": "gcp"
  },
  "hosted_services": ["greeter"],
  "hosted_gateways": ["edge"],
  "gateways": {"edge": {"origins": ["http://hello.localhost"]}}
}
```

Review the file and store its `sha256sum` separately. Pass the approved pin
and the image reference from the deployment system. This local example
exposes only loopback on the host:

```sh
docker run --rm --read-only -p 127.0.0.1:9400:9400 \
  -e SENKETSU_BIND_ALL=1 -e SENKETSU_RUNTIME_SHA256 \
  -e ENCORE_INFRA_CONFIG_PATH=/etc/hello.json \
  --mount "type=bind,src=$PWD/hello.infra.json,dst=/etc/hello.json,readonly" \
  "$image"
```

For the runtime path use `-e ENCORE_RUNTIME_CONFIG_PATH=/etc/runtime.pb`
and mount the binary at that path instead. For inline use
`-e ENCORE_RUNTIME_CONFIG` with no file. Supply the pin for the selected
representation, not for its decoded contents or another transport. Here is
the equivalent **runtime JSON** shape; runtime gateways are referenced by
resource ID, not name:

```json
{
  "environment": {"app_slug":"hello","env_name":"staging","env_type":2,"cloud":"gcp"},
  "deployment": {"hosted_services":[{"name":"greeter"}],"hosted_gateways":["gateway-1"]},
  "infra": {"resources": {"gateways":[
    {"rid":"gateway-1","encore_name":"edge","origins":["http://hello.localhost"]}
  ]}}
}
```

## Read a deployment from Blood

Use `senketsu.Deployment.load(plan)?` at startup under `std.sys.Host` and
`senketsu.OpenSsl`, with the program's own catalog. Keep the returned value
in the application layer; request handlers need not read files or environment
variables. This is an explicit snapshot, not a mutable global. `deployment.meta`
is JSON-serializable and has:

- `app_id` (opaque) and `app_slug` (human-readable). In **infra JSON**, the
  field named `metadata.app_id` sets the **slug**, leaving the opaque ID empty,
  exactly as the stable Rust mapper does. In runtime config, `environment`
  supplies these separately. To keep the image identity check, the slug (or
  ID when no slug is supplied) must equal the catalog app. Native Senketsu
  JSON supplies the catalog name for both.
- `environment.name`, `.type` and `.cloud`. A deployment name is an independent
  Senketsu service-style slug. Types are `development`, `production`,
  `ephemeral` and `test`. A missing type defaults to `development`.
  `preview` is a valid name and an overlay **selector**, not a literal type;
  the preview generator emits `ephemeral`. Clouds are `local`, `encore`,
  `aws`, `gcp` and `azure`. Omitted or unrecognized infra clouds map to
  `local`. Runtime enums use snake-case names or their v1 numbers. Cloud
  metadata alone does not change `SENKETSU_TARGET` or enable a managed cloud.
  An explicit AWS or GCP target requires a match and external security.
- `build.revision`, `deploy.id`, UTC `deploy.deploy_time` (load time when
  omitted), `deploy.hosted_services` and `deploy.worker`. A named worker must
  belong to the sole hosted service and be listed in the placement.

`deployment.workload` has the same checked grants and peers as
`Workload.load(plan, "/app/runtime.json")`. `Runtime.run` continues to
restrict the compiled catalog before listening. Services, workers, gateway
names and access are checked against the static image projection. Alternative
formats cannot supply extra grants. The launcher derives the native child
environment, including `SENKETSU_RUNTIME_SCOPE`; never set that key yourself.
The runner's [Redis channel identity](../../sdk/jobs/REDIS.md)
`SENKETSU_REDIS_APP` is preserved, never replaced with a deployment name or
opaque ID. For same-named subscriptions on multiple topics, the image and
catalog must agree on each full `topic.subscription` target and its owner.
`deployment.gateways` gives origins and the canonical URL, and
`deployment.app_configs` contains the supplied JSON values by service and name.
See the [library entry](app/main.blood) for a database-backed HTTP example.

## Deployment values and scope

For a workload with a `books` database grant, these are **infra** fields:

```json
{
  "sql_servers": [{
    "host": "db:5432",
    "databases": {
      "books": {"name":"physical_books","username":"books_app","password":{"$env":"BOOKS_PASSWORD"}}
    }
  }],
  "app_configs": [{"service":"catalog","name":"PageSize","value":20}]
}
```

Commit only non-secret settings and `$env` references. Inject the referenced
values at launch, not during packaging. Neither base64 nor gzip protects a
credential. SQL runtime config instead relates a cluster, database, pool
and role by ID, with `SecretData.source.env` (also supports encoded and
JSON-key sources). `SENKETSU_` and `ENCORE_` keys cannot be password sources.
Missing values, duplicate or unmatched database names or roles, malformed
URLs and incompatible security profiles fail without printing the values.
Read-only grants receive the reader key, not a writer fallback. For a
[source-checked image](../../codegen/discovery/README.md#named-resources),
`read_primary()` selects `SENKETSU_DB__PRIMARY_NAME`, `read()` selects
`SENKETSU_DB__READ_NAME`, and use of both exposes both keys from the same
read-only login on the supported single primary. A service that also writes
still needs its **separate** writer role. The image fixes these accessors
and the per-service resource metadata; a runtime input cannot add an owner,
change a loopback port or replace a bucket's options. Restrict
actual privileges in PostgreSQL. Local connections use the existing Blood
PostgreSQL driver; keep production database security behind the
[external provider boundary](../secure/README.md). There is no production
TLS or cryptography claim for Blood. The driver honors TLS disable/prefer/
require; pool sizing is still controlled by the application.

This is the **mounted workload contract**, not a general Encore supervisor.
The supported release projection includes identity, deployment, exact hosted
lists, gateway origins, declared peer base URLs, no-op service auth, scoped app
config values and primary PostgreSQL roles. It does not silently accept other
policies, resources or unsupported fields. In particular, signed discovery,
nonempty observability, per-service process environments, route programs,
remote secret providers, SQL certificate/IAM or replica provisioning, worker-only
slicing and general configuration generation are separate contracts. Use
native Senketsu bindings for other resource integrations. The app must validate
its config values; this path does not generate or enforce JSON schemas.

## Wire reference and reproduction

Compared the [live build](https://encore.dev/docs/self-host/build),
[infrastructure](https://encore.dev/docs/self-host/configure-infra) and
[Rust environment](https://encore.dev/docs/rs/runtime/env) docs with Encore
v2.0.6's [loader](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_runtimecfg/src/lib.rs#L284-L355),
[encoding and tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_runtimecfg/src/encoding.rs),
[runtime protocol](https://github.com/encoredev/encore/tree/31b2a0f537f8e9f6ff5349627692371ae14608b8/proto/encore/runtime/v1),
[infra mapping](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_runtimecfg/src/infracfg.rs#L1097-L1127)
and [metadata API](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/meta/mod.rs).
The [nightly parser](https://github.com/encoredev/encore/blob/60eb09d2ff79e6b3ffa8f5e5bea8af5480fc3f76/crates/encore_runtimecfg/src/infracfg/expand.rs)
adds general substitution; this path targets stable, not nightly `${VAR}` expansion.

`bash tests/images.sh` runs [the two-database exercise](../../tests/runtime-inputs.sh).
`stable.pb` and `stable.inline` are v2.0.6 `load_from_env` → `encode_to_vec`
and `encoding::encode_env_value` outputs for the first infra document. To
reproduce the independent `runtime.pb` vector from the repository root:

```sh
protoc -I "$ENCORE_V206/proto" --encode=encore.runtime.v1.RuntimeConfig \
  encore/runtime/v1/runtime.proto < tests/runtime-config.textproto | base64 -w0
```
