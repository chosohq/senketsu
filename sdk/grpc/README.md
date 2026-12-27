# Typed unary gRPC

The generator uses the official `protoc` compiler for binary descriptors, then Blood 0.0.25's
`proto.gen` for message codecs, clients, server traits and dispatchers. The generated code calls
Blood `grpc` over HTTP/2; `methods.json` is an inventory, **not** an RPC encoding or an access
control list. Generation never starts a listener, modifies the app catalog or publishes a route.

## Setup and verification

Run from the repository root. This optional tool has a [separate locked workspace](../../codegen/grpc/workspace.blood);
the ordinary app doesn't load the generator or acquire new network capabilities. The commands
use Bash 5, GNU coreutils/findutils, `flock`, jq 1.7, Clang 18 and Blood 0.0.25. Put the
[official protobuf compiler](https://github.com/protocolbuffers/protobuf/releases/tag/v33.5)
on `PATH` (tested `libprotoc 33.5`; `protoc-33.5-linux-x86_64.zip` SHA-256
`24e58fb231d50306ee28491f33a170301e99540f7e29ca461e0e80fd1239f8d1`).
Tests also require curl with the `HTTP2` feature (`curl -V`).

```sh
bin/senketsu setup
bin/senketsu generate grpc setup
protoc --version
bash tests/grpc.sh
```

Setup fetches locked packages. Generation and tests use `--frozen` afterward. The test checks
the gateway bindings and builds the internal client in a disposable copy, verifies invalid
selectors and deterministic regeneration, and runs a native server on `127.0.0.1` with an
ephemeral port. It exercises a
reused channel, status details, trailing metadata, deadlines, invalid wire data, unknown paths
and preservation of unknown fields through an internal call. A separate curl HTTP/2 request
uses `protoc --encode`/`--decode` and checks gRPC framing, status trailers and rejection of two
messages on a unary call. No cloud, TLS, public listener or credentials.

## Generate

```sh
mkdir -p .senketsu
fixtures=codegen/grpc/fixtures
bin/senketsu generate grpc --protos "$fixtures/protos" --include "$fixtures/shared" \
    --service catalog.v1.Books --out .senketsu/books
bin/senketsu generate grpc --protos "$fixtures/protos" --include "$fixtures/shared" \
    --service catalog.v1.Books --gateway --expose catalog.v1.Books.Get \
    --out .senketsu/public-books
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
- Only packaged proto3 services with unary RPCs are supported. An unknown selector, empty
  method set, selected streaming method, unsupported schema, or ambiguous import fails.
  There is no wildcard, transport fallback or route rewrite. Codegen is not an authorization
  boundary: a raw client can construct a path. Enforce authorization at the actual server.
- Use trusted local source trees. Relative schema paths consist of slash-separated ASCII
  alphanumeric, `_`, `.` and `-` components starting with a letter, digit or `_`. Roots must
  not contain symlinks or special files. The tool stages at most 256 `.proto` files and 4 MiB
  total across all roots, with a 4 MiB descriptor cap and at most 256 selectors and 256
  selected RPCs. It rejects duplicate relative paths even for unused imports.
  An import must come from a declared root; include well-known types explicitly if needed.
- `--out` is an independent, generator-owned directory with an existing parent. An absent or
  empty directory works. The generator stages output before replacing a prior generated tree;
  modified or extra files and links are refused. Keep `.senketsu-grpc` with the generated
  files. Its checksums detect accidental edits, not hostile changes. Don't mutate these
  directories concurrently or serve from them during regeneration.

## Consume from Blood

Place one set of generated `.blood` files under a caller's package. Don't put both variants
in one package: they use the same protobuf namespaces. Use the `proto` and `grpc` declarations
from the [consumer manifest](../../codegen/grpc/consumer/package.blood), and `http` when wiring
sockets. In an existing workspace with direct `http` and `schedule` dependencies, keep its
existing HTTP grants; don't grant a direct dependency again. Refresh that workspace's
`package.lock`. Check and build the caller, not just the schema: the generator doesn't compile
your application or check for collisions with your own symbols.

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

This is not integrated discovery, a gateway process, authenticated transport, streaming,
telemetry policy, or a shared connection pool. Never use cleartext outside an isolated test
boundary or rely on Blood's unaudited TLS for production. See [toolchain limits](../../docs/blood.md).
