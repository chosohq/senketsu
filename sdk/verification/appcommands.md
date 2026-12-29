# Installed local application commands

The input partitions exercise the installed command selector, actual parsers,
canonical service selection, gateway role checks, dotenv resolver and SDK
refusals. The protocol models cover a single Exec, two Run generations,
one persistent client, and a two-request Check with a two-tick startup
budget. They do not model OS scheduling, authentication primitives, arbitrary
text, the entire curl option space, the Blood compiler, real child signals,
wire timing or broker durability. The installed `app-exec` and `app-check`
scenarios exercise those process boundaries separately.

| Rule | Source | Obligation |
| --- | --- | --- |
| appcommands-dispatch | sdk/cmd/launcher/main.blood:13 | Only a selected application enters Exec or Check; repository verification has its own route. |
| appcommands-arguments | sdk/cmd/launcher/exec.blood:10 | Options stop at the first program or marker. Keep empty arguments, service selection, Unicode and literal flag-like values. |
| appcommands-selection | sdk/cmd/launcher/exec.blood:41 | Choose the deepest containing service by directory component or verify a requested owner against the entry. |
| appcommands-dotenv | cli/pubsub/daemon/exec_launch.blood:19 | Shell values precede service and root files. Keep PORT and omit unresolved templates and reserved assignments. |
| appcommands-foreground | cli/pubsub/daemon/exec_launch.blood:76 | Replacement preserves the CLI process and descriptors, and keeps signal death distinct from a numeric exit. |
| appcommands-lazy | cli/pubsub/daemon/exec_owner.blood:80 | Preparation alone opens no Run. A matching live peer gets one stream and no eager keep-up. |
| appcommands-authority | cli/pubsub/daemon/exec_owner.blood:139 | The peer, generation and service must match and the operation must be granted. Namespace and operator status confer no rights. |
| appcommands-detach | cli/pubsub/daemon/session.blood:171 | Release the client on initialization failure, stream closure, command death or Run replacement, never a peer’s lifetime. |
| appcommands-ambient | sdk/exec/session.blood:175 | A managed command must not use forged ambient identity, publisher or discovery data when the owner is missing. |
| appcommands-options | sdk/cmd/launcher/check.blood:20 | Accept one optional positional spec and an unsigned seconds budget, with zero selecting the default. |
| appcommands-script | sdk/cmd/launcher/check.blood:125 | Parse the entire stable slash script, retaining quoted separators and empty arguments and rejecting syntax with its input line. |
| appcommands-transfer | sdk/cmd/launcher/check.blood:54 | Interpret real option positions, reject another transfer, and do not mistake data for an explicit fail choice. |
| appcommands-gateway | sdk/cmd/launcher/catalog.blood:148 | A gateway requires an explicit checked role and linked main, not a service or worker name. |
| appcommands-services | sdk/cmd/launcher/check_selection.blood:215 | Evaluate the default service set over checked calls and uses; unknown names are reported without inventing a pin, and invalid expressions fail before launch. |
| appcommands-ready | cli/pubsub/daemon/check_instance.blood:89 | Socket, selected services, workers and data dependencies share a single bounded readiness clock. No premature command or frame. |
| appcommands-order | cli/pubsub/daemon/check_curl.blood:25 | Run transfers sequentially after readiness, outside its clock. Report every completed command and continue past failures. |
| appcommands-cleanup | cli/pubsub/daemon/check_instance.blood:130 | Interrupt, daemon loss, startup failure and ordinary completion drain the temporary process set and release its own resources. |
| appcommands-coexist | cli/pubsub/daemon/check_jobs.blood:13 | Check changes namespace data but does not replace, pin, or expose a persistent Run. |
| appcommands-repair | cli/pubsub/daemon/check_instance.blood:152 | Retry after cancellation or failure starts a clean job without a stale result or data rollback. |
