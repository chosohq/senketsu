# gRPC recording

These decisions cover the literal method, projection and lifecycle boundaries
of generated gRPC callers. Generation and transport live in a separate optional
workspace: option visibility, path expansion, wire status and managed error
decisions are finite abstractions there. The other models exercise the SDK
directly with generated-format rules, one service, two sibling calls, a
deterministic clock and exact byte strings. The stream model explores poll,
expiry, release, failure and observation order, not scheduler fairness.
The generator tests and `blood codegen/grpc/recordings.blood` separately run
the compiler, installed SDK source, real connections, stored journal and OTLP.
No claim about arbitrary schemas, credentials, peers, deployment or transport.

| Rule | Source | Guarantee |
| --- | --- | --- |
| grpcrecord-extension | codegen/grpc/generator/options.blood:74 | A method mark requires an imported, visible extension, boolean value and RPC scope. Duplicate, shadowed and retired options cannot authorize recording. |
| grpcrecord-expansion | codegen/grpc/generator/recording.blood:143 | At a reachable field, stop at a marked or sensitive recursive edge; otherwise descend into messages, through tag two for map values. |
| grpcrecord-binding | codegen/grpc/generator/recording.blood:166 | A generated method is matched by its literal path and descriptor, not a sibling, stale descriptor or route pattern. A missing match records no values. |
| grpcrecord-inventory | sdk/grpc/redaction.blood:52 | Accept unique canonical rules only, reject invalid tags, contradictory marks, unknown keys and ambiguous methods. |
| grpcrecord-method | sdk/grpc/redaction.blood:107 | A sensitive method keeps no metadata, trailers or payload in either direction, including when streaming. Distinguish absent messages from suppressed ones. |
| grpcrecord-metadata | sdk/grpc/redaction.blood:132 | Mask built-in credentials, configured names and direction-specific marks case-insensitively. Preserve duplicates, safe binary values and original metadata. |
| grpcrecord-invalid | sdk/grpc/redaction.blood:154 | Invalid metadata and trailers produce static failure categories without echoing values. |
| grpcrecord-wire | sdk/grpc/protobuf.blood:59 | Replace tagged strings and bytes, zero numeric values, omit marked messages and packed values, and retain independent and unknown fields. |
| grpcrecord-nested | sdk/grpc/protobuf.blood:87 | Visit every repeated occurrence and map value, preserving siblings and rewriting enclosing lengths only when needed. |
| grpcrecord-malformed | sdk/grpc/protobuf.blood:64 | Discard the entire copy after malformed keys, lengths, varints, groups or traversal shape errors. |
| grpcrecord-limit | sdk/grpc/protobuf.blood:104 | Enforce the 64 KiB limit before and after projection. Never export a partial prefix. |
| grpcrecord-stream | sdk/grpc/redaction.blood:147 | Withhold individual messages only in streaming directions; unary directions use their own field paths. |
| grpcrecord-parent | sdk/grpc/session.blood:51 | Only discovered, sampled, implicit-parent calls below the span limit start a child. Preserve explicit parents and suppress external context. |
| grpcrecord-status | codegen/grpc/consumer/runtime/observation.blood:44 | Only a single canonical 0–16 in terminal gRPC headers or trailers on HTTP 200 supplies a wire code. No synthesized code. |
| grpcrecord-lifecycle | codegen/grpc/consumer/runtime/session.blood:252 | Keep spans open during messages and unpolled expiry; finish once on terminal observation or release. Expired release and failed polls are errors. |
| grpcrecord-isolation | sdk/grpc/session.blood:124 | Completion is per ticket and idempotent. Unknown tickets and repeated closes cannot affect live siblings or change an outcome. |
| grpcrecord-errors | codegen/grpc/consumer/runtime/session.blood:247 | Suppress untrusted error text, metadata and details for managed callers without changing numeric status or code; preserve unrecorded behavior. |
| grpcrecord-export | sdk/grpc/session.blood:147 | Only a tagged client span projects the canonical numeric attribute. Neither payload nor arbitrary metadata becomes an OTLP attribute. |
