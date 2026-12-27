# Detached local sessions

Use a session to leave one **local** `bin/senketsu run --watch` running after
closing a terminal. The foreground command still stops on Ctrl+C. Sessions
require Linux with `/proc`, `ss` (iproute2), `setsid`, `setpriv` and `flock` (util-linux)
in addition to the [runner prerequisites](../bin/README.md). Use a trusted
checkout and development data only. `hello.main` needs no Docker daemon.

```sh
bin/senketsu setup
export SENKETSU_ENTRY=hello.main
bin/senketsu session start
bin/senketsu session status --json
bin/senketsu session list
bin/senketsu session attach
bin/senketsu session logs
PORT=$(bin/senketsu session status | jq -er 'select(.state == "running") | .port') bin/senketsu inspect
bin/senketsu session stop
```

`start`, `status` and `list` return JSON, with or without `--json`. The
`namespace` identifies the canonical checkout path and Blood entry
(`storefront.main` by default); the `id` changes on each start. `list` shows
all active sessions in this user's data directory. Run other commands from the
intended checkout with the same entry. `status` distinguishes `absent`,
`starting`, `running`, `stopping`, `stopped` and `failed`. `active` describes
the session, not a continuous health check. `start` waits for the runner's
own loopback listener and `/readyz` before returning its URL. A second start
is an error, even with different flags or a different data directory. The
checkout lock lives in `.senketsu/`. Stop and start for a new environment.

The app and dashboard share one IPv4 loopback port. `start --port 19400`
requires that exact port. Otherwise the session tries its previous port,
then `PORT` (default 9400) and up to 127 successive candidates in
1024–65535. A per-port lock also covers concurrent builds before the app
binds. If another process wins the bind race, startup fails rather than
adopting that listener. Sessions reject public binding, preview hosts, remote
Docker hosts, cloud targets and external security profiles. Managed services
use a local Unix Docker socket. Do not proxy the dashboard to a network.

## State, logs and stopping

`logs` prints the last 50 events. `attach` and `logs --follow` print those
events and follow the live session. Ctrl+C disconnects only that client.
Private metadata and lifecycle logs live under
`${XDG_DATA_HOME:-$HOME/.local/share}/senketsu/sessions`. Logs reset on start;
only fixed watch events and port numbers are recorded. Compiler diagnostics,
application stdout/stderr and environment values are **not** captured: they
can contain credentials. For build diagnostics stop the session and run
`bin/senketsu run --watch` in the foreground. The supervisor checks readiness
for up to 180 seconds. Watch failures that terminate the runner end the
session; an ordinary failed rebuild leaves the last good app serving.

`stop` requests shutdown from the supervisor for that session ID, not from
a PID read from disk. It waits up to 45 seconds for the runner to drain the
app and remove its managed containers. A timeout is not permission to kill
unrelated processes. Check `status` before restarting or moving the checkout.
There is no idle shutdown or automatic start on reboot.

## O5 coverage and limits

The runner already scopes its persistent storage and Docker volumes by
checkout path, entry and app name. A session uses those same development
resources. Changing `SENKETSU_STORAGE`, `SENKETSU_DB_*`, `SENKETSU_CACHE_*`
or `SENKETSU_SERVICE_*` to share external state is rejected. A new checkout
starts empty unless you [fork stopped local data](namespaces.md) before
the first start. Stopping does **not** delete persistent data. Forking is
explicit, not automatic copy-on-write. Queues are not copied. There is
no guarantee that a previously used checkout path is empty. Never copy
live volumes or point a fixture at a developer's database.

`bash tests/sessions.sh` builds the real Nuxt dashboard with Bun 1.5.0,
boots two temporary hello checkouts concurrently, checks independent
storage and ports, disconnects and reattaches, edits a shared SDK dependency
in one checkout, then checks stop and restart. This tests whole-entry watch
rebuilds, not selective service rebuilds or database cloning.
`bin/senketsu check` is a Blood workspace check. `bin/senketsu namespace smoke /orders` reads checkout data;
`bin/senketsu test` uses the [isolated test runner](../bin/README.md#isolated-tests).
