# GraphQL recording

Each decision uses the production Blood policy, operation or projection path.
The finite domains cover two generated mounts, matching and mismatched owners,
two parent policies, nested scopes, successful and failed exits, representative
SDL and operation grammars, list and object shapes, and valid, conflicting,
malformed and over-budget envelopes. The HTTP cases use an in-memory transport.
Socket delivery, the compiler, source discovery, the general GraphQL validator,
arbitrary inputs and scheduling are outside the models. The two live recording
tests separately run the generated clients on real listeners.

| ID | Source | Rule |
| --- | --- | --- |
| graphql-manifest | sdk/cmd/graphqlgen/main.blood:54 | Only the selected manifest endpoint supplies a schema for recording. A sensitive endpoint withholds it completely. |
| graphql-schema | sdk/graphql/schema.blood:180 | Derive field, argument and input marks from definitions, not descriptions, defaults or comments. Respect extensions and explicit roots. |
| graphql-interfaces | sdk/graphql/schema.blood:228 | Resolve interface and implementation marks conservatively in either direction. |
| graphql-operation | sdk/graphql/schema.blood:280 | Select a unique requested operation or one unambiguous default; reject ambiguous names and missing targets. |
| graphql-fragments | sdk/graphql/schema.blood:419 | Follow reachable fragments and aliases with merged selections; deny cycles and missing targets. |
| graphql-condition | sdk/graphql/schema.blood:402 | Never use a disjoint type condition to supply a public interpretation for an otherwise protected alias. |
| graphql-arguments | sdk/graphql/schema.blood:344 | Keep marked arguments and input literals out of copies, even when the argument contains variables. |
| graphql-variables | sdk/graphql/schema.blood:320 | A marked use dominates repeated variable uses. Reject unknown and incompatible variables. |
| graphql-nested | sdk/graphql/recording.blood:56 | Recur through lists and input objects while retaining nullable siblings and masking entire marked subtrees. |
| graphql-partial | sdk/graphql/recording.blood:142 | Preserve selected response data beside error counts without copying error values or extensions. |
| graphql-malformed | sdk/graphql/recording.blood:49 | No prefix, unrelated fields or duplicate decoded keys survive invalid copies. |
| graphql-limits | sdk/graphql/recording.blood:109 | Bound body, projection and expansion work. Exceeded limits withhold instead of truncating. |
| graphql-binding | sdk/graphql/recording.blood:173 | Bind a server-side copy to its service, method, destination, name and request; deny another context or sensitive rule. |
| graphql-scope | sdk/graphql/recording.blood:18 | Explicit recording never overrides endpoint suppression. Restore the original scope even on nested and failed calls. |
| graphql-client | sdk/graphql/client.blood:190 | Strict and compatibility requests preserve original variables, replies and failures while only sanitized copies enter the trace. |
| graphql-destination | sdk/graphql/client.blood:209 | Do not project a redirected response from another URL using the initial endpoint's policy. |
| graphql-stream | sdk/graphql/subscription.blood:120 | Record only matching next and error frames; retain no raw error, malformed data or unrelated operation. |
| graphql-budget | sdk/graphql/recording.blood:165 | Stop recording at the trace budget without unbalancing the active parent. |
