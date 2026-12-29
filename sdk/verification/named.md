# Named Pub/Sub in a Run

The launcher partitions mutate one two-service graph at the package, binding,
registration and use boundaries. The SDK partitions exercise real selection,
permission checks and scoped journal batches. The process models abstract
the compiler, filesystem, broker and network: a matching fingerprint, current
revision, attempted delivery, process death or successful FIN are inputs.
The state graph follows one publication through two independently warm or
cold mains, one namespace and at most one owner replacement. Pair partitions
add a second dotted topic, a homonymous channel, two caller choices and
unrelated work. Exhaustion does not imply liveness, unbounded execution,
wire compatibility, exactly-once effects or isolation from malicious local
code. `namedcheck.main` exercises the installed commands against actual
service processes, clock, TCP and durable history.

| Rule | Source | Guarantee |
| --- | --- | --- |
| named-target | bin/discovery/graph.blood:200 | Only an exact literal name resolves a typed JSON binding; aliases neither create resources nor configure the declaration. |
| named-shared | sdk/catalog.blood:188 | Shared declaration provenance is valid for a topic, not a subscription or a service usage. It grants no publisher rights. |
| named-alias | sdk/cmd/launcher/catalog.blood:300 | Reject broken, cyclic, duplicate or type-disagreeing binding evidence before projection. |
| named-escape | bin/discovery/graph.blood:286 | Use a topic on its binding or explicitly obtain a Publisher reference. Raw assignment, passing and indirect construction never establish a grant. |
| named-entry | sdk/cmd/launcher/catalog.blood:139 | Map each declared service main to its distinct entry in its package; an unlinked library or worker cannot stand in for it. |
| named-link | sdk/cmd/launcher/catalog.blood:104 | Join the receiving service, entry, subscription, callback and typed declaration, not the producer’s entry. |
| named-site | bin/discovery/graph.blood:237 | Each direct publisher method or explicit permission reference yields a publish site. Probe, name and registration alone do not. |
| named-grants | sdk/cmd/launcher/catalog.blood:309 | Grants and sites agree in both directions; no owner or name grant, no use in a foreign service. |
| named-pair | bin/discovery/graph.blood:213 | Resolve exact targets before per-topic normalized uniqueness; preserve separate homonyms and never split a dotted topic on its first period. |
| named-permit | sdk/pubsub/binding.blood:108 | Publishing requires the exact topic grant even for a process also receiving or declaring that topic. |
| named-receiver | sdk/pubsub/binding.blood:112 | Deliver only an assigned service and pair; selecting a second channel preserves its own policy and does not create a publish grant. |
| named-config | sdk/pubsub/binding.blood:72 | Reject invalid, duplicate and empty additional assignments. |
| named-batch | sdk/pubsub/batch.blood:16 | Typed references publish ordered results. An empty batch is a no-op, while excessive size or a bad argument refuses the batch before sending. |
| named-mpub | sdk/pubsub/local.blood:63 | Split encoded batches at 16 MiB with four bytes per entry. Separate broker outcomes cannot mark refused chunks accepted. |
| named-exec | cli/pubsub/daemon/control.blood:305 | Require a unique checked producer for this invoking service; another service’s publisher command cannot confer its rights. |
| named-placement | cli/pubsub/daemon/state.blood:48 | Store identity is stable across multi-service entry changes, scoped by checkout, app and namespace. Preserve single-service keys. |
| named-operator | cli/pubsub/daemon/operator.blood:174 | An operator write needs consent, matching scope and an exact declared topic or pair; homonyms are not aliases. |
| named-history | cli/pubsub/daemon/operator.blood:207 | Filter by the requested topic and pair, retaining publication order and all applicable delivery identities without cross-topic duplication. |
| named-readiness | cli/pubsub/daemon/process.blood:57 | A publisher-only main can start without a subscriber. Every assigned receiver must be connected before declaring subscriber readiness. |
| named-scopes | cli/pubsub/daemon/test_sessions.blood:15 | Explicit-instance and system test sends use the granted producer, never the consuming service’s identity. |
| named-demand | cli/pubsub/daemon/session.blood:380 | Pins, direct demand and eligible waiting deliveries start only their own units; a busy receiver stays up. |
| named-routing | cli/pubsub/daemon/port.blood:67 | Host and service path reach only their own route; a stale generation cannot make a service request. |
| named-cron | cli/pubsub/daemon/cron.blood:137 | Manual and scheduled callers address the declared service without a consumer, publication assignment or pin; only manual callers can open Run. |
| named-build | cli/pubsub/daemon/units.blood:143 | A changed source must still match the checked registration; only a successful, stable staged build may replace the current executable. |
| named-interrupt | cli/pubsub/daemon/units.blood:240 | A subscriber exit or lost owner never turns an open delivery into an ACK or consumes a retry. |
| named-reopen | cli/pubsub/daemon/workspace.blood:20 | An unlinked handler cannot consume queued work. Repair and reopening preserve the message and a terminal ACK. |
