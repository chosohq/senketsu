# Checked Pub/Sub subscription filters

These finite input spaces run the native checker and both local renderers,
the application launcher, SDK service journal and embedded in-memory NSQ.
They check each listed partition, not all Unicode strings, graph layouts,
provider implementations, callback behavior, concurrent schedules or OS
failures. The budget partition uses 10,000 matching SDK publications with
misses and an optional additional match. The channel partitions use one
topic, two channels and short immediate and delayed queues. Source discovery,
process identity, cancellation, transport, upgrade and persistence also have
separate scenario checks; a proof of these inputs does not prove a handler
ran or an ACK survived restart.

| Rule | Source | Obligation |
| --- | --- | --- |
| filters-admission | sdk/internal/pubsubfilter/filter.blood:47 | Accept portable attribute predicates, reject blank, legacy, unsupported and reserved tests. |
| filters-normalization | sdk/internal/pubsubfilter/parser.blood:71 | Preserve operand order, deduplicate list values and push negation to the leaves without treating similar expressions as identical. |
| filters-missing | sdk/internal/pubsubfilter/filter.blood:127 | Compare missing, present-empty, exact and prefix values, including guarded and unguarded negation. |
| filters-gcp | sdk/internal/pubsubfilter/portable.blood:106 | Bound the rendered UTF-8 expression at 256 bytes before evaluating SNS constraints. |
| filters-sns | sdk/internal/pubsubfilter/portable.blood:49 | Account for absent keys and reject contradictions, competing tests and excess distinct keys. |
| filters-metadata | sdk/internal/pubsubfilter/filter.blood:68 | A transported expression must agree with the original declaration; reject empty, damaged or swapped trees. |
| filters-launch | sdk/cmd/launcher/catalog.blood:118 | The resolved dotted pair, resource, binding, source range and handler registration agree without changing grants. |
| filters-assignment | sdk/pubsub/binding.blood:86 | A checked receiver must have a valid subscription grant, never merely a publisher assignment. |
| filters-cursors | sdk/pubsub/journal.blood:100 | Independent subscriptions inspect all publications but claim only matching heads; misses cannot be decoded or counted. |
| filters-attempt | sdk/pubsub/journal.blood:128 | A failed eligible head is retried with the original identity, then success advances to the next match. |
| filters-budget | sdk/pubsub/journal.blood:113 | Exactly 10,000 matches plus a miss suffix succeed; the next match remains untouched after overflow. |
| filters-system | sdk/pubsub/local.blood:95 | Inspection and explicit delivery report different system-mode misuse without contacting the broker. |
| filters-fanout | sdk/internal/nsq/topics.blood:138 | Persist a publication once with the exact zero, one or two eligible recipients, including paused channels. |
| filters-replace | sdk/internal/nsq/topics.blood:89 | Invalid plan replacements retain both channels; valid replacements prune excluded waiting and delayed work without backfill. |
