# Native application CLI

Use **`.senketsu/bin/senketsu`**, not `bin/senketsu`, for local Pub/Sub and
[cron](../../../examples/cron/README.md). The jobs example uses the same
workspace and service port, without a subscriber or broker.
This path needs no dashboard, Bun, jq, Docker, PostgreSQL, Redis, migrations,
external NSQ or cloud credentials. The local broker owns its own private
storage. The signup example has a typed publisher and a registered
subscriber, not a `POST /signup` endpoint. The separate
[onboarding example](../../../examples/onboarding/README.md) has two
independent service mains, a typed HTTP producer and a named subscriber.

## Run the signup app

Use a Linux checkout with [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25)
on `PATH`, Git, Clang 16+ and OpenSSL 3 development headers. Run from the
checkout root. The first fetch needs access to the locked packages.

```text
blood cli/bootstrap.blood
.senketsu/bin/senketsu discover examples/signups --locations
SENKETSU_SOURCES=examples/signups SENKETSU_PUBSUB=1 .senketsu/bin/senketsu run -n demo --observe
```

Leave this client attached. After the subscription is ready, open a second
terminal in the same checkout. These commands use the same namespace:

```text
cd examples/signups
../../.senketsu/bin/senketsu pubsub pause signups send-welcome -n demo --confirm
../../.senketsu/bin/senketsu exec -n demo -- publish ada
../../.senketsu/bin/senketsu pubsub queue signups send-welcome -n demo
```

`exec` runs the app's publisher, which calls `signed_up` and publishes a
typed event over NSQ. Accepted does not mean handled: the queue should show
the publication ID waiting with zero attempts. `SENKETSU_PUBSUB=1` on the
opening `run` explicitly enables operator access. Mutations also require `--confirm`.

Press Ctrl+C in the first terminal. This **detaches** the client, not the
session. Check that the same session has no clients, stop it, then publish
a **separate** message with no running session:

```text
../../.senketsu/bin/senketsu status --json
../../.senketsu/bin/senketsu run stop
../../.senketsu/bin/senketsu pubsub publish signups '{"user_id":"grace"}' --attr source=cli -n demo --confirm
../../.senketsu/bin/senketsu pubsub queue signups send-welcome -n demo
```

Restart in the first terminal with the same `run` command, optionally adding
`--services 'none()'` for an initially idle subscriber. From the second
terminal:

```text
../../.senketsu/bin/senketsu pubsub resume signups send-welcome -n demo --confirm
../../.senketsu/bin/senketsu pubsub history -n demo
../../.senketsu/bin/senketsu pubsub show PUBLICATION_ID -n demo
../../.senketsu/bin/senketsu run stop
../../.senketsu/bin/senketsu daemon stop
../../.senketsu/bin/senketsu test
```

Expect both greetings in the attached client's output. Check both IDs with `show`
for their delivery attempts and acknowledgements. The selected `test`
exercises a service journal, shared in-memory instances and a temporary
system session, not this queue.

## Typed app configuration

Inside a selected app, `config list`, `config show NAME`, `config validate`
and `config schema NAME` inspect declarations and the **current files**, even
when no Run is open. These commands use the checkout's existing daemon.
`config set NAME PATH VALUE` and `config unset NAME PATH` edit the user layer
unless given another layer. `config link --check` reports missing or outdated
editor links without changing files. See [the SDK guide](../../config/README.md)
for selectors, defaults, tests and exact edit semantics.

`secret set SERVICE.NAME` reads from a hidden prompt or stdin, never from a
value argument. `secret list --user --missing` checks presence without
printing values. Local credentials are startup inputs, not live settings.

`exec -- publish USER_ID` remains the typed publisher path. In a settings
app `test -s SERVICE [--] PROGRAM [ARGS...]` launches a test command in that
service, or runs its own Blood tests without a program. Run values and test
overrides never write back to each other. Try [the HTTP and worker
example](../../../examples/configs/README.md).

## One-off tools and smoke tests

`exec [--redact] [--service SERVICE] [-n NAME] [--] PROGRAM [ARGS...]`
replaces the foreground process on Linux. It preserves the caller's working
directory, stdin (including a terminal), stdout, stderr, arguments and native
exit or signal status. Everything after the program is its argument, not an
Exec flag. The shell overrides the selected service's `.env.local`, `.env`,
then the root `.env.local` and `.env`. The current directory normally selects
the service. `--service` is a native extension and never changes directory.
An unresolved secret template is omitted with a warning. An invalid dotenv
file, including one in another service, refuses launch.

An ordinary tool gets an opaque workspace reference, **not** a Run,
runtime config, NSQ binding, database URL or operator grant. A Blood SDK
program opts into managed operations at its application root:

```blood
pub fn main() fails { senketsu.config.Error } {
    provide { senketsu.Host } {
        let process = senketsu.initialize()?
        provide { senketsu.config.Runtime.Local(process) } {
            let _ = senketsu.config.Config.new<bool>("enabled").get()
        }
    }
}
```

See the independent [program](../commandprobe/main.blood) and
[manifest](../commandprobe/package.blood). Blood 0.0.25 requires the SDK
dependency's `allow_ffi: true` and an empty `ffi: Ffi {}` grant for the
provider. No foreign implementation is supplied. `std.sys.Host` alone
does not wire a managed SDK connection. With `senketsu.Host` the first
SDK demand starts or joins the checkout Run, with no eager service pin.
The scoped provider owns one private stream, forwards unrelated environment
lookups, and closes the stream on scope exit. Ending the Run invalidates
the stream. A rejected resource request does not terminate it. The daemon
checks a unique service, the current graph and the exact requested use;
this is stricter than v2.0.6's combined all-services login. Never use the
workspace reference as a credential or propagate service bindings manually.

`check [--timeout SECONDS] [SPEC]` is an **installed app** command, not
the repository's `bin/senketsu check`. It reads a positional script first,
otherwise redirected stdin. It starts a separate, non-Test instance on
assigned loopback ports using the current local namespace. Writes survive
it. It neither replaces an open Run nor appears as one. With no commands
it reports readiness. See [the working gateway](../../../examples/commands/README.md)
for syntax, timeouts and cancellation.

## What stays running

`run` opens the checked app's Run or joins it. The launcher starts a
private Blood workspace daemon automatically. Each physical app checkout
in a data home has a single owner and private Unix control socket. The
daemon retains the namespace brokers independently of the Run; their
private SQLite directories outlive even the daemon. The **app** and **NSQ**
loopback listeners belong to the Run, not to a terminal or a subscriber.

| Command | Effect in the selected workspace |
| --- | --- |
| `status --json`, `run list` (or `ls`) | Read current state without opening a run. Includes the owner PID, session ID, attached clients, service assignment and independent listener addresses when open. |
| `run attach [ID]` | Require an existing session. Attachments may also name this app. An unknown ID cannot reopen or stop a replacement. |
| `run -s users` | Keep the registered service up until this client's pin is released. The default and `all()` do the same for this one-service app. |
| `run -s 'none()'` | Keep no service up. Eligible queued deliveries and direct service requests can still start it. |
| `run ready [SERVICE]` | Warm selected services and wait for the main (if present) and each worker. This is not a delivery barrier. |
| `run warm [SERVICE]` | Request startup without waiting for readiness. |
| `run stop-unit UNIT` | Stop a service group, or hold one qualified worker across demand and rebuild. |
| `run restart UNIT`, `run retry [UNIT]` | Restart a unit (releasing that worker’s hold) or retry failed units. A cold stopped unit is not a failed unit. |
| `run rebuild [SERVICE ...] [--wait]` | Rebuild stale services. With `--wait`, inspect `stale` and `status` for outcomes. |
| `run new` | Drain and replace this Run, releasing its clients, with fresh options and caller environment. |
| `run stop [ID]` | End the Run, drain its process and release both listeners. Retain the broker and authorized operator access. |
| `exec -n demo -- publish ada` | Join an existing `demo` Run or open one on demand, execute the typed publisher without a subscriber assignment, then release the caller. |
| `daemon stop` | Close the workspace daemon as well as its Run. The next application command can start another owner. |

An ordinary `run` cannot change a live namespace or address. Use `run new`
to change them. `-n` defaults to `default` for the reserved publisher and
operator commands; choose the same namespace as your Run. An ordinary SDK
command without `-n` uses the live Run's namespace or opens `default`.
A new Run takes `--listen 127.0.0.1:PORT`
or `--port PORT` (`-p`, zero for an OS assignment). Otherwise it tries the
workspace's previous port, 4000, the next available ports and finally an
OS assignment. It never exposes a public listener. The index is at `/`;
`/users/hello/Ada` or `/hello/Ada` with host `users.localhost` reaches the
actual service's hello route. It is not a publisher or management API.

This follows [Encore v2.0.6's daemon-owned sessions](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_cli/src/daemon/workspace/mod.rs).
There is **no** nightly `-d` or stop-on-sole-interactive-Ctrl+C behavior.
Dropping the last pin drains that service; dropping a client without a pin
doesn't stop demand-started work. Quiet unpinned services cool after 15
minutes; the Run expires after 30 minutes with no service and no clients.
For isolated runs the daemon reads positive `SENKETSU_SERVICE_IDLE_SECS`
and `SENKETSU_WORKSPACE_IDLE_SECS` overrides at startup. A cold attachment
can supply a new environment; a running service keeps its own. The status
comparison is a boolean, never environment contents.

The scope is a local Linux checkout, zero or one main per service, named
[workers](../../../examples/onboarding/README.md#worker-placement), local jobs
and standard JSON topics. A named service pin controls that service group.
The default and `all()` pin every service. `none()` pins none. The app listener
routes by service prefix or host; pins do not change grants. `exec -s SERVICE`
selects a checked publisher in a multi-publisher app. Invoking the reserved
publisher inside a service directory restricts selection to that service. No
machine-wide worktree registry, general Run service expression engine,
multi-service HTTP gateway, interactive TUI, independent
telemetry history or deployed scheduler. Local app and NSQ traffic is trusted
loopback. Do not grant untrusted applications or users access to your
local development environment.

## Repeat the native acceptance check

From the checkout root with the signup app and `pubsubd` installed:

```text
blood cli/bootstrap.blood
blood --frozen run --dev signupcheck.main
```

The [Blood driver](../signupcheck/main.blood) invokes the installed CLI in
a private temporary data directory. It checks distinct client and owner PIDs,
root and nested working directories, write consent, namespace isolation,
paused SDK and offline operator sends, and zero attempts before resume. It
matches handler output and IDs, checks a failed decode and a subsequent
successful send, idle reaping, multiple attachments, replacement, interrupted
subscribers and hard daemon loss. It verifies attempt
logs and broker IDs again after reopening. A handler returning success or
the consumer sending `FIN` alone does not prove a durable acknowledgement.
The driver also runs the app's selected `test` suite. Allow several minutes
for the repeated compiler checks and process launches.

## Selection and process boundaries

- [Architectural policies](../../../docs/local-policies.md) use `policy check`,
  `policy list` and `policy eval` on the selected source graph. This is not
  the repository adapter's offline permission audit. Run observes policy
  changes without turning a denial into a process or broker decision.
- Repeat `.senketsu/bin/senketsu setup` after changing the tool sources or
  their dependencies. Bootstrap locks setup, fetches locked dependencies
  and installs frozen native dev builds by rename. The launcher locates
  its checkout via `/proc/self/exe`, never by looking up another `senketsu`
  on `PATH`. A checkout without `bin/discovery` or `cli/pubsub/daemon` can
  install the launcher, but commands needing an absent component fail.
- Run inside a checked app or set `SENKETSU_SOURCES` to its checkout-relative
  directory. `SENKETSU_ENTRY`, if set, must be a **registered service**
  entry, not a publisher. An entry alone does not select an app. Only local,
  self-hosted development is supported.
- Starting or joining a Run, `exec`, `pubsub` and selected `test` run `discovery.main`
  from the physical checkout with `COMPILER ROOT --locations`. The CLI checks
  the returned graph, grants and startup links. `SENKETSU_CATALOG` is fresh
  UTF-8 JSON metadata, never a file, secret store or input authority.
  The 120 KiB limit includes discovery's newline; normal OS argument and
  environment limits also apply.
- `daemon` starts the owner without opening Run. `cron trigger JOB` uses
  that owner or starts one. The daemon checks discovery itself and refreshes
  the declaration model before resolving the target; a cold service builds on
  demand. Neither command accepts an inherited catalog as authority.
- The CLI replaces its process with the installed `pubsubd.main` binary.
  The original argument vector after argv zero, working directory, stdio,
  signals and user environment pass through. The CLI replaces root, source,
  entry and catalog metadata and drops inherited Pub/Sub and NSQ bindings.
  The foreground process is a client. Ctrl+C or SIGTERM releases its
  attachment. Listing, status and teardown need the physical checkout
  but do not need to recompile the app or access message data.
- Only `verify` and **unselected** `test` or `test --settings ROOT` delegate
  to the [repository adapter](../../../bin/README.md). Both use the native
  [proof runner](../../../docs/verification.md); only full tests require
  Bun and Docker. App commands never fall back to that adapter.
