# Named processes in a local service

The decision models below enumerate representative labels, declaration forms,
service graphs, two similar roles and two channel pairs. The lifecycle models
use the actual process transition functions, finite ticket orders, and explicit
failure and interruption partitions. They do not prove arbitrary app code, all
compiler graphs or scheduling, liveness, kernel signals, process trees, time,
durability or exactly-once execution. Installed `namedcheck` cases exercise
those boundaries separately on Linux with a private namespace.

| Rule | Source | Guarantee |
| --- | --- | --- |
| workers-name | sdk/internal/processplan/definition.blood:30 | Worker names are bounded service-local labels; dots, empty segments, ambiguous case and invalid ends are refused. |
| workers-command | sdk/internal/processplan/definition.blood:76 | Require a local target or actual dev command, a positive shutdown budget, and one or any instance semantics. |
| workers-time | sdk/internal/processplan/definition.blood:39 | Parse positive compound durations with millisecond precision and reject arithmetic overflow. |
| workers-hook | sdk/internal/processplan/definition.blood:60 | Hook environment overlays cannot supply process identity, listen port or NUL data. |
| workers-entry | sdk/internal/processplan/definition.blood:87 | A named binary resolves within its service package; a worker never inherits the default main. |
| workers-layout | sdk/cmd/launcher/catalog.blood:139 | A worker-only service remains a service with no main and an ordered nonempty worker list. |
| workers-link | sdk/cmd/launcher/catalog.blood:104 | The assigned worker belongs to the receiving service; its checked executable and start must match the binding and handler. |
| workers-grant | sdk/pubsub/binding.blood:108 | A process label never grants an additional publisher topic or an aliased capability. |
| workers-discovery | sdk/env/local.blood:19 | Exact service names are discoverable independent of the hosting role; a qualified process name does not resolve as a service. |
| workers-identity | sdk/pubsub/binding.blood:138 | A local launch with a process ID must agree with its service, worker and incarnation, including main vs named. |
| workers-client | sdk/gateway.blood:40 | Worker calls use the existing service edge, not the worker name or a different service's client identity. |
| workers-event | sdk/pubsub/local.blood:19 | Consumer observations carry service, worker, incarnation and attempt. A Test attribution is visible only in the Test execution. |
| workers-receiver | sdk/pubsub/binding.blood:112 | Subscription selection requires matching declaration, owner, full pair and role metadata. |
| workers-pickup | sdk/pubsub/subscriber.blood:199 | Only the assigned process consumes, even if a sibling links the same declaration. |
| workers-demand | cli/pubsub/daemon/session.blood:372 | Only unpaused consumerless assigned work wakes eligible workers instead of the main. |
| workers-hold | sdk/internal/processplan/lifecycle.blood:15 | Individual stop suppresses demand, retry and replacement until explicit restart or group stop. |
| workers-retry | sdk/internal/processplan/lifecycle.blood:15 | Retry requires failure; fresh demand and explicit restart can start a cold unit. |
| workers-join | sdk/internal/processplan/lifecycle.blood:15 | A second restart joins a pending restart; a later stop cancels it. |
| workers-ready | sdk/internal/processplan/lifecycle.blood:36 | A superseded or cancelled readiness result cannot install an old candidate. |
| workers-exit | sdk/internal/processplan/lifecycle.blood:43 | Late exits cannot clear the live instance, and failed candidates cannot replace the prior serving main. |
| workers-clean | cli/pubsub/daemon/units.blood:240 | A worker that exited cleanly before readiness is cold and not ready, not a failed unit eligible for retry. |
| workers-batch | cli/pubsub/daemon/reload.blood:182 | A completion matches the requested unit and ticket, not just its parent service. |
| workers-exclusive | cli/pubsub/daemon/units.blood:198 | A replacement worker waits for its predecessor to leave, including post-hook completion. |
| workers-deadline | cli/pubsub/daemon/guard.blood:87 | Supervisor escalation and SDK timeout are distinct, including direct signals without a manager stop. |
| workers-outcome | cli/pubsub/daemon/session.blood:566 | Joined stop completion does not imply child success or broker acknowledgment. |
| workers-storage | cli/pubsub/daemon/operator.blood:174 | Removing a subscription hides queue selection without removing fan-out or stored attempts. |
