# Private local Pub/Sub operator

Use **synthetic data in a trusted checkout only**. This is a local PostgreSQL operator, not a hosted queue, an API endpoint, or the dashboard. It needs no Redis broker. The [dashboard inspection commands](inspect.md#pubsub) and the four-tool [read-only observer](../cli/mcp/README.md) keep their previous contracts.

## Enable one managed broker

Run `bin/senketsu setup` with Bun 1.5.0, Blood 0.0.25 and local Docker. In a terminal:

```sh
export SENKETSU_PUBSUB=1
bin/senketsu run
```

The application must call `broker_schema`, register its subscriptions and install `broker_inspection_schema` for local development, as in the storefront. Run the migration before consumers. Re-register all app subscriptions before using the operator. One broker is one database: if the catalog names more than one database, set `SENKETSU_PUBSUB_DB` to the one containing **all** the app's queues. The declared `(topic, subscription)` pairs must match the database exactly. Registration drift fails closed, not as an empty queue.

An enabled checkout uses the operator grammar for `pubsub`. In the command terminal, export `SENKETSU_PUBSUB=1` or use `bin/senketsu pubsub --operator ...` to require that mode even if the registration disappears. This avoids confusing the legacy `history SUBSCRIPTION` journal with `history TOPIC` publications. New actions and `--confirm`, `--state`, `-l`, `--before`, `--payloads` or `-n` select the operator directly. Without opt-in, existing dashboard forms still work against `PORT`.

```sh
export SENKETSU_PUBSUB=1
bin/senketsu pubsub list
bin/senketsu pubsub queue order-placed issue-receipt --state retrying --state dead
bin/senketsu pubsub history order-placed -l 10
bin/senketsu pubsub show 42
```

All actions accept `-n ID` or `--namespace ID`. Use the **namespace** field from `bin/senketsu status` in the intended checkout, not a port, container name or URL. The default selects this checkout and `SENKETSU_ENTRY`. A different worktree must share the repository and entry and must have enabled its own operator. Each launch checks the private registration, checkout, lock, volume and loopback PostgreSQL mapping. The binding includes a fresh identifier on each run/reload. Reconnect MCP after a reload. A stopped checkout can be inspected after its first operator-enabled run: the command locks the checkout's existing namespace and starts only its PostgreSQL volume, stopping that container on exit. It does not build, run or restart subscribers. A stopped MCP process holds the broker until the client disconnects; disconnect before restarting the app.

The operator refuses preview hosts, redaction, dashboard SQL, mounted workloads, external security, cloud targets, remote Docker and custom DB URLs. Do not relax these restrictions or put credentials into CLI arguments. A subsequent ordinary run withdraws the registration. Keep an operator-enabled run available to undo intentional pauses. A namespace fork excludes queue data, acknowledgements, registration, history and private captures.

## Commands

Every new mutation requires **`--confirm`**. Review the namespace, topic, subscription and IDs, and check handler side effects before confirming. Delivery is at least once. Do not blindly repeat a write after a connection error; inspect its result. Arguments are literal names; an omitted subscription means the whole topic, never the first subscription matching a short name. Message IDs are positive decimal strings.

| Action | Selection and result |
| --- | --- |
| `list` or `ls` | Topics, including those without subscribers, and subscription depths for `waiting`, `retrying`, `in-flight`, `dead`. `paused` is the subscription flag, `topic_paused` the topic flag, `stopped` their union. |
| `queue TOPIC SUBSCRIPTION` | All four states by default. Repeat `--state` for a union. The total counts all matches before `-l`/`--limit` (default 100). |
| `history [TOPIC [SUBSCRIPTION]]` | Publications and their delivery states, newest ID first. Subscription selects publications, not events. Use `--before ID` for an exclusive cursor; an unavailable cursor yields no rows. `-l`/`--limit` defaults to 20. Both page types accept 1–200. |
| `show ID` | One publication, per-subscription disposition and delivery attempts with start and end times. Only future attempts are observable after installation; a crashed worker's still-live lease must expire before it can be retried. |
| `publish TOPIC JSON --confirm` | Publish a single JSON value. Repeat `--attr key=value`; the last value wins. Enter only non-sensitive examples: arguments can be retained by the shell or visible to other local users. Returns one ID and matching subscriber names. Registration filters, wire compatibility and confirmed acknowledgements still apply. No manual raw/Protobuf conversion. |
| `pause TOPIC [SUBSCRIPTION] --confirm` / `resume …` | Independent persistent topic and subscription flags. Paused queues accept publications. Existing leases may settle. A subscription resume cannot clear a topic pause or vice versa. |
| `release TOPIC [SUBSCRIPTION] --confirm` | With no filters, release dead letters and retries still in backoff. Repeat `--id ID` and/or `--state dead` / `--state retrying` to narrow the set. Woken retries retain position and expiry; dead letters return at the tail in publication order with fresh retention. Attempts reset to zero. Exclusions under the current filter are discarded, not counted as released. Invalid filter decisions roll back the whole selection. |
| `discard TOPIC [SUBSCRIPTION] --confirm` | Require repeated `--id ID`, `--state STATE`, both, or **`--all` alone**. A live delivery remains marked `discarding` until the attempt succeeds, fails or times out; a same-key successor cannot pass the live lease. The discard survives restart. Attempt outcome and delivery disposition remain distinct. |
| `purge [TOPIC] --confirm` | Remove publication and delivery history only when **every** copy has finished. Waiting, retrying, in-flight and dead copies protect the entire publication. Expired unleased work and elapsed discard marks are retired before purging. No confirmation receipts are deleted. No topic means every declared topic. |

ID and state filters **intersect**. Repeating a value cannot repeat an effect. An unknown or wrong-topic selected ID rejects the whole command. A known ID outside the selected subscription/state does nothing. An expired nonterminal copy is not queued. The SDK retains dead letters pending operator action rather than expiring them like Encore's embedded broker.

Senketsu supports per-message ordering, not a separate `OrderedTopic` type. For manual publishing, declare the ordered subset at **run time** with `SENKETSU_PUBSUB_ORDERED=orders.created,orders.paid`. These topics require a nonempty `--ordering-key KEY` (at most 512 bytes); the others refuse one. This setting does not alter a typed application's publisher or retrofit a key onto existing events.

## Private data

By default neither the operator nor its history stores **extra payload copies**. Live deliveries necessarily contain the original message for the handler. Metadata in the private `senketsu_operator` schema is separate from the structural 1,000-event dashboard journal. Completed publications are trimmed on installation and publishing to 1,000 and seven days; pending work isn't pruned to fit that budget. No user request context, raw bytes, failure reasons, credentials or paths are projected.

To diagnose a non-sensitive synthetic message, explicitly declare safe fields **before publication**, for example on an app with `order.created`:

```sh
SENKETSU_PUBSUB=1 SENKETSU_PUBSUB_ORDERED=order.created \
  SENKETSU_PUBSUB_CAPTURE='{"order.created":{"fields":["number"],"attributes":["region"],"ordering_key":true}}' \
  bin/senketsu run
```

Read separately with `bin/senketsu pubsub show 42 --payloads`. The projection contains only named top-level scalar JSON values and attributes, and the ordering key only if separately allowed. Leave sensitive or identifying fields out. Common sensitive names and reserved keys are rejected; naming checks cannot infer application semantics. Nested values, individual values over 4 KiB and bodies over 64 KiB are not copied. Nothing is backfilled. An enabled read can show a short preview on queue/history; ordinary reads still return no content.

Projections expire after one hour even on live deliveries. Reads hide expired data without mutating it. Publishing and setup clean up expired data and trim to 1,000 projections / 8 MiB. Changing the topic projection or running without capture clears prior projections on setup. Purging completed history also removes associated attempts and projections. Stopped volumes are not background-swept. The operator is for trusted local administrators; neither these bounds nor disabling the operator isolates a database owner.

## Stdio

`bin/senketsu mcp --pubsub [-n ID] [--payloads]` is a **separate** eight-tool server pinned to one namespace. Do not give it to an untrusted client. `pubsub_queues`, `pubsub_history` and `pubsub_message` read metadata. `pubsub_publish`, `pubsub_pause`, `pubsub_resume`, `pubsub_discard` and `pubsub_release` require a boolean `confirm: true`. The host must obtain human approval before submitting it. No purge, arbitrary URL, checkout override, rebuild, remote provider or listener. Limits: 64 KiB per input frame, 512 KiB per encoded response; CLI input is bounded to 1,024 arguments / 256 KiB combined and responses to 4 MiB. A missing or oversized result is an error, never an empty success.

```json
{"name":"pubsub_discard","arguments":{"topic":"order.created","subscription":"notify","states":["dead"],"ids":["42"],"confirm":true}}
```

`states` and `ids` are nonempty lists; the MCP spelling of in-flight is `in_flight`. `messages` sets page size (queue sample default 5, 0 for depths only). Use `topic` with `subscription`; `pubsub_queues` alone also accepts a subscription name unique across the app. Run `bash tests/pubsub.sh` for a disposable two-worktree exercise of both interfaces and [see the proof boundaries](../sdk/verification/operator.md).
