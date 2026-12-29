# Embedded NSQ for local Pub/Sub

This is a private Blood workspace package, not a second application SDK.
It supplies the transport, queue and store for the `signups` → `send-welcome`
path. Use `senketsu.pubsub` from application code. The driver itself requires
no application database, Redis, installed `nsqd`, Docker, FFI or network
service. The two dependencies are first-party Blood `bsqlite` (native memory
and file-backed SQLite) and `http` (socket/poll helpers, not a control API).

## Ownership

Use one `Broker.open` for the canonical absolute private directory of each
application and infra namespace. Its parent must already exist. The leaf is
created mode 0700, or must already be private. `broker.db` and its SQLite
sidecars live there. A sibling file lock guards owner recovery, not session
lifetime. A second owner is refused. `Broker.manage` opens an existing store
for authorized management, including while the listener is closed. A live
attach cannot interrupt the owner's attempts. Opening after owner death
closes unfinished attempts as interrupted and returns them to the queue.

```blood
let broker = nsq.Broker.open(.{ dir: root.clone() })?
defer nsq.Broker.close(move broker)
let _ = broker.configure("signups", "send-welcome", .{
    wire: "json", max_attempts: .Some(100), retention_ms: 604_800_000,
})?
let listener = nsq.Server.bind(0)?
defer nsq.Server.close(move listener)
let stop = std.sync.Atomic.new(false)
scope {
    let task = fork { try listener.serve(broker, stop, .Some(describe)) }
    defer task.join_ok()?
    defer stop.store(true, .Release)
    run_session(listener.endpoint())?
}
```

`root`, `describe` and `run_session` belong to the host. `Server.bind`
already listens on IPv4 loopback; `endpoint` is bare `127.0.0.1:port`.
`serve` is single-use. Stop, join, then close. It closes its listener and
clients, not the broker. The host reconfigures the intended channels before
advertising readiness and before offline operations. It can inspect
`channels()` for unpaused consumerless work at startup and during a run.
`maintain` advances timers, expires queued work and periodically collects
completed history; the serving loop calls it. An idle closed process runs
no timers. Never copy a live `broker.db` without the WAL, or clone run
queues into another namespace. The file format is private to this package,
not an import of an Encore database or the old PostgreSQL tables.

Service tests intercept the SDK journal **outside** this package. Explicit
test infrastructure uses a single `Broker.open()` with native in-memory
SQLite and a shared server, initially without channels: request both
suffixed physical names via `create_channel` before publishing. Full system
sessions instead open a dedicated temporary `.../pubsub` disk directory.
`pending(.Some(test_id))` narrows eligible work to that scope, retaining the
whole channel's active count. `.None` selects all scopes. Topic and
channel pauses are independent and hide work from settlement.

## Publication and delivery

The SDK encodes the exact envelope. A host-supplied named
`fn([u8]) -> nsq.Description` extracts the publisher ID (`key`), attributes,
test scope and optional ordering, trace and byte metadata. Pass it at
`serve` and at direct `publish`, not as unshareable state on a forked
broker. For a direct call bind a typed local `fn` then pass `.Some(read)`.
Without a decoder, arbitrary binary bodies are stored and delivered as-is.
The private direct path returns a broker sequence and matching channels.
`Broker.install` validates the entire registration set, then applies the
topics and channels in one transaction. The private
[subscription checker](../pubsubfilter/filter.blood) supplies the normalized
tree, CEL identity and evaluator. The legacy local `Filter.parse` dialect
remains distinct. Existing v1 text configurations are upgraded on exclusive
open; an unreadable or inconsistent configuration fails closed. The store
persists the checked expression and its canonical key in the channel config
and caches routes by the exact stored value. This lets an owner see committed
controller changes without parsing CEL for each delivery. Admission creates
no queue row for a miss, even on a paused channel; history can still contain
the publication. Recovery rechecks queued work after interrupted claims.
The SDK path uses `Publisher.new([endpoint])`, `.publish(topic, encoded)`
and `Publisher.close(move publisher)`. V2 `OK` follows commit, not handler
execution. The caller owns its publisher ID. Losing `OK` can leave the
message committed; retrying may enqueue another copy with the same key.
`resolve` first checks a sixteen-hex-digit broker sequence, then the newest
matching publisher key. `wire_id` and `sequence` convert broker IDs only.

Consumers use `Consumer.new([endpoint], topic, channel, capacity)` and
`poll(wait_ms)`. Acquire the SDK's handler admission **before** polling.
Each reserved slot has an independent connection. SUB precedes RDY; receipt
commands apply only to that connection. A delivery contains the wire ID,
publication timestamp in Unix ns, attempt, body and a process-local opaque
receipt. Use `touch`, `finish`, `requeue` or `abandon` and eventually
`Consumer.close(move consumer)`. The negotiated pull lease defaults to 60s;
the SDK's 30s acknowledgment setting is not a hard callback deadline.
The SDK chooses retry delays and drives renewal. The broker enforces
attempts and retention. Explicit failure and timeout spend an attempt;
disconnect interrupts without spending it. A dead letter or delayed retry
can be released with a fresh attempt budget but an unbroken ordinal log.

`Ack.Sent` means the command was written. **There is no success response
for FIN, TOUCH or REQ.** A duplicate or foreign local receipt is stale;
the wire peer receives `E_FIN_FAILED`, `E_REQ_FAILED` or `E_TOUCH_FAILED`
for invalid ownership. Observe `message(id)` to confirm a durable outcome.
Handlers must tolerate duplicates.

`queue`, `history`, `message`, `events`, `pause`, `resume`, `discard`,
`release` and `purge` are private, in-process controller primitives. The
host enforces authority, payload policy, consent and explicit selection.
Empty selectors target all eligible deliveries. An active discard waits for
the actual attempt to end. Purge and automatic age/size cleanup cannot
remove unfinished messages. Management is local; no public control
port, lookupd, external node support, cloud behavior or application-facing
authorization is claimed. V2 loopback is trusted-local plaintext, not an
authentication boundary.

## Evidence and scope

From the workspace root with Blood 0.0.25 and Bun 1.5.0:

```sh
BLOOD_NO_VERDICT_CACHE=1 blood --frozen test sdk/internal/nsq
blood --frozen run --dev nsqfixture.main
BLOOD_NO_VERDICT_CACHE=1 bin/senketsu verify
```

The second command is a Linux-only Blood supervisor. It waits for an
observed in-flight receipt, kills either its child consumer or broker,
reopens on disk, checks the interrupted attempt and repeats attempt one
with ordinal two, then opens the store again after FIN. [Finite rules and
boundaries](../../verification/nsq.md) are distinct from those observations.
The [fixtures](delivery_tests.blood) use small envelopes and client calls,
not a substitute for a real application subscription or a service journal.

Behavioral reference: Encore v2.0.6
[broker and store](https://github.com/encoredev/encore/tree/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_infra_emu/src/nsq),
[V2 cases](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_infra_emu/tests/nsq_protocol.rs),
[client](https://github.com/encoredev/encore/tree/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_nsq),
[daemon](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/infra/pubsub.rs)
and [test ownership](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/test/mod.rs).
These references are MPL-2.0. This package is an independent implementation
in Blood. It serializes decisions with SQLite `BEGIN IMMEDIATE` and uses
WAL `FULL` on disk rather than copying the Rust asynchronous writer and its
`NORMAL` flush policy. It persists applied channel configurations across
reopen and checks filters at publication, reconfiguration, release and
handoff; a more permissive filter never recreates discarded backlog.
