# Typed gRPC

Generation uses Blood 0.0.25's `proto.gen` for source parsing, resolution, binary descriptors,
message codecs, clients, server traits and dispatchers. **No `protoc` or plugin is needed.** The generated code calls
Blood `grpc` over HTTP/2; `methods.json` is an inventory, **not** an RPC encoding or an access
control list. Generation never starts a listener, modifies the app catalog or publishes a route.

## Setup and verification

Run from the repository root. This optional tool has a [separate locked workspace](../../codegen/grpc/workspace.blood);
the ordinary app doesn't load the generator or acquire new network capabilities. The commands
use Bash 5, GNU coreutils/findutils, `flock`, jq 1.7, Clang 18 and Blood 0.0.25. Only for
the independent interoperability tests, put the
[official protobuf compiler](https://github.com/protocolbuffers/protobuf/releases/tag/v33.5)
on `PATH` (tested `libprotoc 33.5`; `protoc-33.5-linux-x86_64.zip` SHA-256
`24e58fb231d50306ee28491f33a170301e99540f7e29ca461e0e80fd1239f8d1`).
Tests also require curl with the `HTTP2` feature (`curl -V`) and Node 20+ for an independent bidirectional HTTP/2 client.

```sh
bin/senketsu setup
bin/senketsu generate grpc setup
bash tests/grpc-sources.sh
```

The source test restricts `PATH` to exclude `protoc`, compiles the generated consumer and calls
`ProductsClient.get_product` over loopback. For the complete interoperability suites run:

```sh
protoc --version
bash tests/grpc.sh  # also runs grpc-sources.sh
bash tests/grpc-streaming.sh
```

Setup fetches locked packages. Generation and tests use `--frozen` afterward. The unary test checks
the gateway bindings and builds the internal client in a disposable copy, verifies invalid
selectors and deterministic regeneration, and runs a native server on `127.0.0.1` with an
ephemeral port. It exercises a reused channel, status details, trailing metadata, deadlines,
invalid wire data, unknown paths
and preservation of unknown fields through an internal call. A separate curl HTTP/2 request
uses `protoc --encode`/`--decode` and checks gRPC framing, status trailers and rejection of two
messages on a unary call. The streaming test uses the same tools. It checks all three streaming
shapes, including an independent Node HTTP/2 upload that reads the first response **before**
sending the second message or half-closing. It also runs the [shared caller suite](#shared-callers) with an ephemeral test CA. No cloud, public listener or credentials.

## Generate

```sh
mkdir -p .senketsu
fixtures=codegen/grpc/fixtures
bin/senketsu generate grpc --protos "$fixtures/protos" --include "$fixtures/shared" \
    --service catalog.v1.Books --out .senketsu/books
bin/senketsu generate grpc --protos "$fixtures/protos" --include "$fixtures/shared" \
    --service catalog.v1.Books --gateway --expose catalog.v1.Books.Get \
    --out .senketsu/public-books
bin/senketsu generate grpc --protos "$fixtures/streaming" --include "$fixtures/shared" \
    --streaming --service catalog.v1.Shelf --out .senketsu/shelf
bin/senketsu generate grpc --protos "$fixtures/streaming" --include "$fixtures/shared" \
    --streaming --gateway --expose catalog.v1.Shelf.List --expose catalog.v1.Shelf.Echo \
    --out .senketsu/public-shelf
```

- `--protos` is the service's schema root. The compiler receives every `.proto` in that tree,
  plus transitive imports. Repeat `--include` for shared import roots. By default only root
  services are selected. Repeat `--service` to explicitly select fully qualified services
  in the descriptor set, including an imported service if intended.
- Internal generation includes every RPC of those services. Gateway generation requires
  `--gateway` and one or more `--expose` selectors, each a selected service or an exact
  `package.Service.Method`. Duplicates collapse. In this example the gateway bindings have
  `/catalog.v1.Books/Get`, not `/catalog.v1.Books/Internal`. Neither the generated method
  descriptors nor the dispatcher contain unselected RPCs. Message types from the entire
  descriptor set remain available; **do not publish private schemas**.
- By default, every **selected** RPC must be unary. A gateway may still select just the unary
  methods of a mixed service. `--streaming` also accepts server, client and bidirectional
  streams and adds `client_streaming` and `server_streaming` booleans to each `methods.json`
  entry. Both are false for unary RPCs. Without the flag, the inventory is unchanged.
- Services must be packaged and use supported proto3 schemas. An unknown selector, empty
  method set, unsupported schema, or ambiguous import fails.
  There is no wildcard, transport fallback or route rewrite. Codegen is not an authorization
  boundary: a raw client can construct a path. Enforce authorization at the actual server.
- Use trusted local source trees. Relative schema paths consist of slash-separated ASCII
  alphanumeric, `_`, `.` and `-` components starting with a letter, digit or `_`. Roots must
  not contain symlinks or special files. The tool stages at most 256 `.proto` files and 4 MiB
  total across all roots, with a 4 MiB descriptor cap and at most 256 selectors and 256
  selected RPCs. It rejects duplicate relative paths even for unused imports.
  In this direct mode every import must come from a declared root. For well-known types use
  `--include codegen/grpc/well-known` or your own vendored copy, not both.
- `--out` is an independent, generator-owned directory with an existing parent. An absent or
  empty directory works. The generator stages output before replacing a prior generated tree;
  modified or extra files and links are refused. Keep `.senketsu-grpc` with the generated
  files. Its checksums detect accidental edits, not hostile changes. Don't mutate these
  directories concurrently or serve from them during regeneration.

### Read a service spec

Instead of `--protos`, `--include` and `--service`, supply the target **service manifest**.
For example, with `catalog/encore.service.json` and `encore.app.json`:

```json
{"name":"catalog","api":{"specs":[
  {"type":"grpc","protos":"./proto"},
  {"type":"grpc","name":"admin","protos":"./proto","services":["catalog.v1.Inventory"]}
]}}
```

```json
{"api":{"protos":["shared","vendor/proto"]}}
```

```sh
bin/senketsu generate grpc --spec catalog/encore.service.json --app encore.app.json \
    --api admin --out .senketsu/catalog-admin
```

`--api` selects one gRPC entry by its case-sensitive identifier (default `grpc`). Spec names
must be unique across `api.specs`. `protos` is relative to the service manifest; `services`,
if present, must be a nonempty array of fully qualified service names. Omitting it selects
all services defined under that directory, including subdirectories. `--app` is explicit:
without it no app roots are searched. If supplied, the service must be inside the app tree
and `api.protos` is an array of directories relative to the app manifest. Use local UTF-8
JSON files up to 1 MiB; only the app manifest allows comments and trailing commas. Use `/`
in paths, no absolute paths, control characters, colons, symlinks or `..`; relative declarations
are limited to 1024 bytes. `--gateway`, `--expose` and `--streaming` work in either mode.
The source selector doesn't discover consumers, read gateway rules or validate unrelated settings.

In manifest mode the [ten proto3 well-known schemas](../../codegen/grpc/well-known)
from the pinned protobuf 33.5 archive above (comments removed; [license](../../codegen/grpc/well-known/LICENSE))
are an implicit **last** include root. A user path shadows the built-in, never another user path.
Only imports reachable from service files are parsed and emitted. A shared service can be
selected explicitly only if its file is reachable. A private transitive import isn't a direct
type dependency: re-export it with `import public` or import it where used.

The [source adapter](../../codegen/grpc/generator/source.blood) handles a single leading UTF-8
BOM and adjacent protobuf string tokens across whitespace and comments, including escaped
quotes and numeric escapes, before handing each file to Blood. These account for
[blood#8949](https://github.com/anomalyco/blood/issues/8949) and
[blood#8950](https://github.com/anomalyco/blood/issues/8950). Diagnostics point to the original
file and byte column (a joined literal is one token). Imports are checked **after** decoding,
before any lookup outside the staged list. Missing, repeated and cyclic imports, ambiguous
relative types, unknown options and generated name or path collisions fail generation.
The descriptor budget and `source-sha256` headers use Blood's canonical descriptor bytes
before method filtering, so hashes may change once from `protoc` output, e.g. for declarations
sorted by Blood or non-codec language options. Bindings retain file path order and RPC
declaration order. A comment, BOM or equivalent spelling of a literal doesn't change the tree.

Use packaged proto3 services and the [pinned generator's](https://github.com/anomalyco/blood/tree/v0.0.25/pkg/proto/gen)
supported types. This isn't an arbitrary `protoc` frontend: no proto2, editions or custom
extensions beyond the [sensitive RPC option](#sensitive-values-and-rpc-spans).
Language-specific options don't change Blood bindings. Packages rooted at `grpc`, `proto`, `std`
or `http` use the Blood prefix `rpcschema` (append `_` until unused), retaining wire names and
RPC paths. Other generated collisions are errors. Compare the [Rust declarations](https://encore.dev/docs/rs/primitives/apis#grpc),
[client guide](https://encore.dev/docs/typed-clients#grpc-clients), [v2.0.6 resolver](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/apispec/grpc.rs)
and [Rust emitter](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_clientgen/src/grpc/rust.rs).

## Consume from Blood

Place one set of generated `.blood` files under a caller's package. Don't put both variants
in one package: they use the same protobuf namespaces. Use the `proto` and `grpc` declarations
from the [consumer manifest](../../codegen/grpc/consumer/package.blood), and `http` when wiring
sockets. In an existing workspace with direct `http` and `schedule` dependencies, keep its
existing HTTP grants; don't grant a direct dependency again. Refresh that workspace's
`package.lock`. Check and build the caller, not just the schema: the generator doesn't compile
your application or check for collisions with your own symbols.

The output includes the request and reply types under their protobuf namespaces; no separate
shared message package is needed. Instead of a Rust module's free functions, use the generated
service client's snake-case methods with an explicit channel. Struct literals default omitted
fields; the codecs retain unknown wire fields and enum numbers. See the
[product call](../../codegen/grpc/fixtures/products.blood) for presence, maps, a oneof and a
newer message echoed after a failed RPC.

The [loopback helper](../../codegen/grpc/consumer/loopback.blood) and
[executable fixture](../../codegen/grpc/fixtures/main.blood) show the full boundary. For example,
inside the consumer with `std.sys.Host` and a supplied local port:

```blood
let client = catalog.v1.BooksClient.new(loopback(port)?)
defer client.close()
let reply = client.get_reply(common.Id { id: 42 })?
```

Reuse the client; `_with` methods accept `grpc.CallOptions`. The helper opts into **h2c only on
loopback**, with separate two-second connect and default RPC timeouts. Implement the generated
`catalog.v1.BooksServer` trait and pass its `BooksDispatcher` to `grpc.ServerConnection`.
The host owns sockets, polling, connection limits and shutdown. Synchronous hooks must not block.
The fixture accepts one connection for testing, not production traffic.

### Streaming

The [Shelf schema](../../codegen/grpc/fixtures/streaming/shelf.proto) and
[executable streaming fixture](../../codegen/grpc/fixtures/streaming.blood) show mixed unary and
streaming traffic on one connection. Each call handle uses its owning client, not a new channel.
For the internal `ShelfClient`, the generated methods work as follows:

| Call | Send | Receive |
| --- | --- | --- |
| `client.list(page)?` | One request, automatically half-closed | `stream.recv(mut client)?` returns `Option<common.Id>` |
| `client.count()?` | Zero or more `send` calls, then `finish` | `call.recv(mut client)?` requires one `Total`; `recv_reply` also gives metadata |
| `client.echo()?` | `send` and `recv` in either order, then `finish` to stop sending | Continue `recv` until `.None` or an error |

```blood
let call = client.echo_with(grpc.CallOptions.default().with_timeout_ms(500))?
defer call.close(mut client)
call.send(mut client, common.Id { id: 42 })?
let first = call.recv(mut client)?
call.finish(mut client)?
let end = call.recv(mut client)?
```

Opening a bidirectional call does not wait for response headers. `finish` half-closes the
request, not the response. A successful end of a response stream is `.None`; a late non-OK
status **fails** even if earlier messages succeeded. Read `headers(client)`, `trailers(client)`
and any `grpc.Status.details_wire()` before releasing the handle. `cancel(mut client)` resets
one live call. Use `defer` to `close` every handle, including after errors or early exit.

Timeouts cover the whole RPC, not each `recv`. For a single budget including connection setup,
the fixture records a two-second monotonic deadline before `loopback`, checks the time left
after connecting, then passes that remainder to `echo_with`. It interrupts sibling calls by
deadline and cancellation without losing the bidirectional stream.

Blood 0.0.25 invokes server hooks synchronously on the connection poll loop. `ServerSink.send`
queues replies **until the hook returns**; it doesn't yield to the peer. The server-stream hook
gets exactly one request after half-close. Client and bidi streams get `_open`, per-message
`_message` and `_end` hooks. Keep bounded state under `ctx.id()` and release it in `_close`
even on error or reset. End server and bidi responses with `ctx.finish(grpc.Status.ok())`;
fail with `grpc.Status` for errors. The fixture limits pages to 32 replies, inbound messages
to 1 KiB and active counters to two. The pinned transport defaults to 4 MiB per message and
64 messages / 8 MiB per receive queue. Its server caps each synchronous sink at 64 messages
and the response queue at 64 actions / 8 MiB. Don't use it for an unbounded push loop.

The original `ServiceClient.new(channel)` interface above doesn't manage a shared pool.
Never rely on Blood's unaudited TLS for production. See [toolchain limits](../../docs/blood.md).

## Shared callers

Add `--pooled` for an additional `ServiceCalls` type alongside each selected `ServiceClient`.
For example, `Shelf` generates `catalog.v1.ShelfCalls`. `--streaming` is still required for
streaming methods. Both flags work with service manifests and with filtered gateway bindings.
Neither changes which RPCs are selected. No `protoc` is required.

```sh
bin/senketsu generate grpc --pooled --streaming --protos codegen/grpc/fixtures/streaming \
    --include codegen/grpc/fixtures/shared --out .senketsu/shelf
bash tests/grpc-channel.sh
```

For this interface, put the [runtime](../../codegen/grpc/consumer/runtime) under your consumer
package and include its `ffi` and dependencies from the
[manifest](../../codegen/grpc/consumer/package.blood). The C source path is relative to that
package. The optional runtime targets Linux with glibc 2.31+ and OpenSSL 3 development files
(`libssl-dev` on Ubuntu). A legacy consumer that does not generate pooled bindings need not
copy the runtime or grant the FFI symbols.

Create **one pool per application trust boundary**, not per client. Borrow it across tasks,
or use `pool.share()` for another independently closed owner. Inside
`provide { std.sys.Host, rpcchannel.Transport }`, with a trusted HTTPS base URL:

```blood
let pool = rpcchannel.Pool.new()
defer pool.close()
let client = catalog.v1.ShelfCalls {
    client: rpcchannel.Client.new(base).timeout_ms(2_000).header("x-tenant", "default"),
}
let options = rpcchannel.Options.new().header("x-tenant", "books").header("x-id-bin", "AP8Q")
let reply = client.lookup(pool, common.Id { id: 42 }, options)?
let chat = client.echo(pool, rpcchannel.Options.new().timeout_ms(500))?
defer chat.close()
chat.send(reply.value)?
let echoed = chat.message()?
chat.finish()?
let end = chat.message()?
```

`Client` holds only settings, not sockets. `base_url`, `header`, `timeout_ms` and `no_timeout`
return updated settings. Every generated method accepts optional `Options` as the last argument.
The last case-insensitive header wins within a call, without changing any other client or call.
Use printable ASCII and standard padded or unpadded base64 for `-bin` values. The runtime
refuses protocol and connection fields, more than 256 declarations, or over 32 KiB of effective
metadata including field overhead. Peer HTTP/2 limits also apply.

| Generated method | Result |
| --- | --- |
| `lookup(pool, id)` | `Reply` containing exactly one typed `value` and `info` |
| `list(pool, page)` | Response stream, with initial headers available on return |
| `count(pool)` | Request stream: `send` zero or more IDs, `finish`, then `recv` one `Reply` |
| `echo(pool)` | Bidirectional stream: `send` without waiting for headers, interleave reads, `finish` when done writing |

Use `defer stream.close()` on every returned handle. Early close cancels a live RPC;
`cancel()` interrupts that call without losing siblings. `message()?` returns a typed option;
`next()` returns an optional result. After end or an observed error further reads return
`.None`. Reads and writes are synchronous; multiple threads can drive different calls over
the same connection. A poll pumps the shared HTTP/2 session. Avoid blocking an event-loop
thread. The per-session call limit is 64, with the same per-message and per-call receive
queue limits as above. A peer may impose a lower limit.

Use `reply.info`, `stream.response_info()` or `err.info` to inspect a per-call snapshot.
`status` is the actual HTTP status (zero before headers); `headers` holds initial metadata,
including a trailers-only error. `trailers` becomes visible at stream completion. `get` reads
the first wire value, `get_bin` decodes its first binary value and `fields` retains repeated
fields. An earlier call cannot overwrite another call's snapshot.

`rpcchannel.CallError` carries `code` (`grpc.Code`), `message`, `status`, `grpc_details`
and `info`. A service gRPC error maps to the canonical HTTP status; a non-gRPC 4xx/5xx
preserves that HTTP status and uses the gRPC fallback code (e.g. 502 → Unavailable).
Transport and local failures have `status == 0`. A text proxy response can contribute up to
4096 bytes to `message`; do not blindly log it or relay upstream errors. A valid
`google.rpc.Status` yields repeated `Detail` values: use `detail.type_url`, `detail.value`
or `detail.to_msg("common.Id", catalog.v1.IdDecoder {})?`. Use
`rpcchannel.unless_not_found(try client.lookup(pool, id))?` to translate only NotFound.

### Connection policy and deadlines

- HTTPS verifies the DNS or IP identity, negotiates `h2` by ALPN and uses system roots, or
  only the nonempty `SSL_CERT_FILE` captured when the pool was created. Supply a trusted,
  local PEM bundle; recreate the pool on trust changes. Certificate file I/O is synchronous.
  There is no fallback to h2c or HTTP/1. Private IPs and cleartext are denied by default.
  A trusted local test may explicitly opt in with
  `rpcchannel.Policy { allow_http: true, allow_private: true }`. Never use h2c on an
  untrusted network. Validate caller-supplied targets before granting network capabilities.
- The pool keys by base URL, trimming trailing slashes. Prefix segments accept ASCII
  letters, digits, `-`, `_`, `~` and `.`, not `.` or `..` segments. No query, userinfo,
  fragment or redirect. After five minutes idle, entries expire on lookup. The pool retains
  at most 64 entries, evicting the least recently used; live streams retain their connection
  until closed. A lost or draining connection is not used for new calls once detected.
  Failed calls are never automatically replayed, even if the peer disconnected before a reply.
- The default RPC budget remains 30 seconds. A call's `timeout_ms` replaces that budget;
  `no_timeout` disables it, **not** the independent ten-second connection ceiling. A timeout
  that cannot fit the monotonic clock is treated as disabled. Resolution, TCP, TLS, send,
  headers and all messages consume one deadline. The peer gets the remaining `grpc-timeout`.
  Expiry is observed on the next operation, not by an unbounded background worker. The
  Linux resolver uses a bounded wait for system `getaddrinfo`; a timed-out resolver can
  finish independently, retaining no application buffers (64 simultaneous lookups maximum).

The [executable caller](../../codegen/grpc/fixtures/channel.blood) and
[independent loopback peer](../../tests/grpc-channel.mjs) cover both transports, metadata,
late errors, deadline overrides, cancellation, concurrent calls, eviction and recovery.
Compare [the Rust reference](https://encore.dev/docs/rs/runtime/clients#generated-clients),
[pinned client](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/src/clients/generated/grpc.rs)
and [caller tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/tests/rs/clients/tests/calls.rs#L717-L988).
This is explicit Blood ownership, not a process-global runtime or Rust futures. Transport
alone does not enable recording, grant discovery, sign requests or start a gateway or TLS server.

## Sensitive values and RPC spans

The generator accepts `import "encore/annotations.proto";` in both input modes.
`option (encore.sensitive) = true;` on an RPC suppresses all recorded metadata, trailers
and messages. Unmarked and explicit `false` methods use their message types' individual
`[debug_redact = true]` fields, independently for each direction. See the
[schema](../../codegen/grpc/fixtures/recording/protos/audit.proto). A direct import or
public re-export is required even for `false`. A user copy shadows the built-in;
the standard `encore.sensitive` declaration is `optional bool` on `MethodOptions`,
number 50002. Unknown extensions and the retired `expose`, `expose_on`, `service_expose`,
`file_expose` and `file_expose_on` options fail. Select exposure separately.

`recording.json` contains the selected paths, stream flags, method sensitivity and
numeric field paths, including map-entry value steps. Keep this private generated file
with its bindings. It is the source of recording rules, **not** `methods.json` or the
codec's descriptor hash. Pinned `proto.gen` parses but discards those options;
Senketsu binds them by file and declaration offset before resolving the field graph.
[blood#10270](https://github.com/anomalyco/blood/pull/10270) addresses the separate
literal/BOM problems after the pin. Neither it nor `protoc` is required.

For SDK calls, generate with `--pooled`, include the [SDK layer](../../codegen/grpc/sdk/recording.blood)
alongside the optional runtime, and grant the app's existing `senketsu` dependency.
Use `plan.resolve(caller, target)` for the peer, `rpcchannel.Client.new(peer.grpc_base())`
for the generated `ServiceCalls`, and a request-owned `GrpcSession`, **not** a session
per pool. The default provider records nothing. For example, after resolving the peer
and starting an SDK request context:

```blood
let rules = senketsu.redaction.Redactor.from_grpc(inventory, senketsu.redaction.GrpcOptions {
    redacted_headers: ["x-key-bin"], request_headers: ["x-id"], response_headers: ["x-secret"],
})?
let state = std.sync.Mutex.new(senketsu.GrpcSession.new(move ctx, peer, move rules))
let result = try recorded(client, pool, msg, state)
let completed = state.into_inner().context()
senketsu.Telemetry.record(completed.finish(if result.is_ok() { 200 } else { 502 }))
result?
```

As in the [compiled consumer](../../codegen/grpc/fixtures/recording/caller/main.blood),
`recorded` borrows the mutex and provides `rpcchannel.Recording.Sdk(state)` around the
calls **inside** `rpcchannel.Transport`. Keep that scope through every handle's final
poll and `close`; do not transfer handles between request contexts. Export once when
all sibling calls have settled. A sampled, discovered call without explicit `traceparent`
gets a child span. Metadata forwarding is restricted to the peer's trusted base. A
different origin or a sibling path outside that base receives no injected context.
The optional runtime does not change Blood's raw `grpc.Channel` / `ServiceClient`
or automatically instrument unrelated transports.

The local `GrpcDetail` in each client span contains only the redacted copies. The
deployed rule must equal the generated method descriptor; stale or missing rules
record no values. A valid terminal `grpc-status` (exactly one `0`–`16` on a gRPC
HTTP 200 response) is exported as `encore.grpc.status_code` in the `encore.sdk`
scope. No payloads, header values, peer service or synthesized code go to OTLP.
Early release is distinct from failure; release after the deadline is an error.
While the SDK recorder is installed, a failed call retains its numeric codes and
HTTP status but not untrusted error text, details or metadata. Successful replies
and live response snapshots still expose original bytes: never log them directly.

Use `rules.grpc(path).request(...)` / `.response(...)` for a separate adapter
with a complete unframed protobuf message and wire metadata. `-bin` values use
base64. Duplicate metadata stays ordered; trailers use the response rules, including
trailers-only responses. Credentials and context keys are masked by default.
`record_credentials` opts into the credential and global header values, not
direction-specific marks. Invalid headers return static errors. Marked strings
and bytes become `[REDACTED]`; numbers become zero. Whole messages, packed values,
maps and recursive back-edges reaching a mark are removed. Unmarked fields, including
unknown valid wire tags, pass through as in the pinned runtime. Keep both schema
versions current: annotations cannot cover a field not in the policy.
Streaming directions record no individual message bytes. Malformed traversals
and messages above 64 KiB before or after projection are withheld, not truncated.
The journal stores safe messages as base64 with a 176 KiB aggregate gRPC detail
budget per session, retaining status only if a copy no longer fits.

Run `blood codegen/grpc/recordings.blood` after setup (Blood 0.0.25 on `PATH`).
It generates the consumer and compiles it with the SDK in a temporary checkout,
compares RPC bytes with a loopback HTTP/2 peer, reopens the saved journal and
checks exported spans at a real local OTLP receiver. No `protoc`, cloud provider
or external listener. See [Rust redaction](https://encore.dev/docs/rs/runtime/redaction)
and [client span tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/tests/client_spans.rs).
