# Local queue operator

The authority and grammar decisions exercise the production Blood validators.
The launcher, MCP framing, PostgreSQL, locks and retention are protocol
models, not proofs of Bash, Docker, time, SQL, persistence or redaction of
arbitrary data. They assume trusted private state, explicit non-sensitive
field declarations, a managed development database, unique sequence
values, atomic transactions, and cooperating migrations and workers.
Domains include two checkouts, two topics with a shared subscription name,
one sibling, saved and rotated epochs, queued and terminal states, two
same-key messages and both sides of expiry. Each input case and each
reachable pause/discard/settle/restart/purge interleaving is exhausted.
`tests/pubsub.sh` checks actual native commands and SQL with synthetic data.

| Rule | Source | Safety contract |
| --- | --- | --- |
| operator-local | sdk/broker/operator.blood:54 | Require explicit operator and development flags, local self-hosting and no preview, SQL console, redaction, external binding or mounted workload. |
| operator-namespace | bin/pubsub:131 | Resolve a private registered checkout of this entry and repository; never open an unrelated, incomplete, unowned or unverified volume. |
| operator-binding | sdk/broker/operator.blood:174 | The scope, database, active trigger and exact registered pairs must still match at dispatch, including after a restart or grant change. |
| operator-consent | sdk/broker/operator.blood:130 | All six writes require confirmation. Unknown actions and confirmations attached to reads cannot run. |
| operator-mcp | cli/pubsub/operator/tools.blood:12 | A separate stdio mode allows just the eight Pub/Sub actions; no purge, host switching or writes via the observer. |
| operator-bounds | cli/pubsub/operator/main.blood:9 | Reject overlong frames and over-budget encoded replies independently; a bad frame cannot grant the next write authority. |
| operator-target | sdk/broker/operator.blood:137 | Reject a missing topic, an unknown pair or a bare ambiguous name; queue is a single subscription, history may span topics. |
| operator-resolution | sdk/broker/operator.blood:194 | A subscription-only MCP depth filter must resolve to exactly one topic in the launch binding before dispatch. |
| operator-selectors | sdk/broker/operator.blood:111 | Only discard accepts all and must choose either all or an ID/state filter. Release only accepts retrying and dead states. |
| operator-identifiers | sdk/broker/operator.blood:99 | Every supplied ID and history cursor is canonical positive signed bigint decimal. Unknown selected IDs abort the transaction. |
| operator-publish | sdk/broker/operator.blood:151 | Require one JSON value, bounded attributes and a valid key exactly on ordered topics. |
| operator-page | sdk/broker/operator_read.blood:10 | Bound pages to 200, filter before limiting, order publications newest first and use an exclusive older-than cursor. |
| operator-depth | sdk/broker/operator_archive.blood:40 | Count only waiting, delayed retry, unexpired live lease and dead delivery states; a live attempt marked for discard stays visible. |
| operator-projection | sdk/broker/operator.blood:66 | Private payload projection is off by default and requires independent read consent and safe explicitly named scalar fields. |
| operator-retention | sdk/broker/operator_archive.blood:53 | Drop expired or excess projections without affecting live delivery; history pressure cannot evict unfinished publications. |
| operator-intersection | sdk/broker/operator_write.blood:79 | Combine topic, optional subscription, ID union and state union by intersection and only act on eligible rows. |
| operator-reset | sdk/broker/operator_write.blood:113 | Released retries keep their place, dead letters get fresh positions in publication order, excluded copies are discarded, invalid decisions roll back the whole pick. |
| operator-pause | sdk/broker/operator_write.blood:59 | Topic and individual pauses persist independently. Neither cuts off existing leases, stops publication nor affects namesakes on another topic. |
| operator-deferred | sdk/broker/schema.blood:73 | A discarded live attempt keeps its place until ack, retry or timeout. It cannot return to the queue or be released. |
| operator-log | sdk/broker/operator_archive.blood:103 | Keep actual attempt disposition distinct from final delivery state; a delayed discard must not turn a failed attempt into an acknowledgement. |
| operator-purge | sdk/broker/operator_write.blood:35 | Remove both histories only within scope after every copy finishes. Live, delayed, failed and partially settled siblings and confirmed ack receipts survive. |
