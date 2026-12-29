# GraphQL clients from service manifests

Use `--client CONSUMER TARGET API NAMESPACE OUTPUT.blood` to select **one**
GraphQL API. Run from the checkout. The first two arguments are UTF-8 JSON
files, not service URLs. For example, with `shop/service.json`:

```json
{
  "name": "shop",
  "clients": [
    { "service": "catalog", "graphql": {
      "graphql": ["queries/books", "queries/shared/*.gql"],
      "admin": "operations/count.graphql"
    } }
  ]
}
```

and `catalog/service.json`:

```json
{
  "name": "catalog",
  "api": { "specs": [
    { "type": "graphql", "schema": "schema.graphql" },
    { "type": "graphql", "name": "admin", "schema": "admin.graphql", "path": "/internal/admin" }
  ] }
}
```

```sh
bin/senketsu generate graphql --client shop/service.json catalog/service.json graphql shop.books shop/books.blood
bin/senketsu generate graphql --client shop/service.json catalog/service.json admin shop.admin shop/admin.blood
```

The first command uses `catalog/schema.graphql`, `/graphql` and the union of
the two `shop/queries` selections. The second uses `catalog/admin.graphql`,
`/internal/admin` and only `shop/operations/count.graphql`. Use distinct
namespaces and outputs. The [direct generator's](README.md) operation,
schema, transport and output restrictions still apply.

## Resolution rules

- The consumer must list the target's `name` in `clients`. A service name
  string or `{"service":"catalog"}` selects raw helpers without typed
  operations. A service cannot list itself or list one target twice, even
  once as a string and once as an object. `graphql` is the only other key.
- For a target with a single GraphQL API, `graphql` can be a file, directory,
  glob, nonempty array of those strings, or a map by API name. With multiple
  GraphQL APIs use the map. No nested maps, empty keys, empty maps or unknown
  API names. An omitted API in a valid map gets raw helpers only. Each
  selector for the supplied target must match, even in another map entry.
  Only the chosen API's SDL and operation contents are compiled.
- Names are case-sensitive identifiers, unique across `api.specs`; GraphQL
  defaults to `graphql`. Mounts default to `/graphql`, must be distinct, and
  use the CLI's fixed path grammar (slash-separated ASCII letters, digits,
  `_` and `-`, at most 512 characters, no empty segments). `/__encore` and
  descendants are reserved. `sensitive` defaults to `false`. An entry set to
  `true` generates no payload recording schema, even when one of its siblings
  uses the same SDL. See [recording](recording.md) for explicit activation.
- Schema paths start at the target manifest directory. Operation paths start
  at the consumer manifest directory. Both slash styles separate segments;
  empty segments and `.` are normalized. Reject empty, rooted, drive, URI,
  control-character and `..` paths. Use regular files, not symlinks.
- A directory selects `.graphql` and `.gql` files recursively. Explicit
  files and globs may match other extensions. Globs match the **whole**
  relative path: `*` can span `/`, `?` matches one byte, `**/` includes
  zero directory levels, `[a-z]` and `[!a-z]` select bytes and `{a,b}` lists
  alternatives. Directory walks skip symlinks, generated code, build,
  dependency, VCS and Python environment directories (see [the skip
  list](sources.mjs)). Manifests and target SDL are not operations.
  Duplicate matches count once, sorted by relative UTF-8 path bytes. Use
  narrow globs: an unrelated matched file can fail generation.

This is explicit, local service-client generation, not a full Encore manifest
validator, gateway client, workspace watcher or authority to call a service.
Other top-level settings and non-GraphQL spec contents are not compiled.
Use a stable checkout: discovery and compilation are not a filesystem snapshot.
Limits: 1 MiB per manifest and per schema, 128 selectors per consumer, 1,024
bytes per relative declaration, 128 operation files totaling 64 KiB per API,
16 nested brace groups, 32 subdirectory levels per walk, 8,192 directory
entries visited across walks, and 67,108,864 cumulative glob bytes × candidate
path bytes. An exceeded budget fails generation rather than truncating results.

References: [client guide](https://encore.dev/docs/typed-clients#graphql-clients),
[Rust API declarations](https://encore.dev/docs/rs/primitives/apis#graphql),
[service schema](https://encore.dev/schemas/service.schema.json),
Encore v2.0.6 [source selection](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/graphql_queries.rs),
[validation](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/validate.rs#L2545-L2622),
[consumer tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/tests/clients.rs#L635-L829)
and the [nightly overlap and custom-extension test](https://github.com/encoredev/encore/blob/60eb09d2ff79e6b3ffa8f5e5bea8af5480fc3f76/crates/encore_parser/tests/clients.rs#L735-L807).
Run `bash tests/graphql-sources.sh` for generation, rejection and recovery.
