# Native application CLI

Use **`.senketsu/bin/senketsu`**, not `bin/senketsu`, for local Pub/Sub.
This path needs no dashboard, Bun, jq, Docker, PostgreSQL, Redis, migrations,
external NSQ or cloud credentials. The local broker owns its own private
storage. The signup example has a typed publisher and a registered
subscriber, not a `POST /signup` endpoint.

## Run the signup app

Use a Linux checkout with [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25)
on `PATH`, Git, Clang 16+ and OpenSSL 3 development headers. Run from the
checkout root. The first fetch needs access to the locked packages.

```text
blood cli/bootstrap.blood
.senketsu/bin/senketsu discover examples/signups --locations
SENKETSU_SOURCES=examples/signups SENKETSU_PUBSUB=1 .senketsu/bin/senketsu run -n demo --observe
```

Leave the owner running. After the subscription is ready, open a second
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
owner explicitly enables operator access. Mutations also require `--confirm`.

Stop the owner with Ctrl+C. Publish a **separate** message from the second
terminal with no running session:

```text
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
../../.senketsu/bin/senketsu test
```

Expect both greetings in the owner's output. Check both IDs with `show`
for their delivery attempts and acknowledgements. The selected `test`
exercises a service journal, shared in-memory instances and a temporary
system session, not this queue.

## Repeat the native acceptance check

From the checkout root with the signup app and `pubsubd` installed:

```text
blood cli/bootstrap.blood
blood --frozen run --dev signupcheck.main
```

The [Blood driver](../signupcheck/main.blood) invokes the installed CLI in
a private temporary data directory. It checks the actual foreground PID,
root and nested working directories, write consent, namespace isolation,
paused SDK and offline operator sends, and zero attempts before resume. It
matches handler output and IDs, checks a failed decode and a subsequent
successful send, and stops and replaces the owner twice. It verifies attempt
logs and broker IDs again after reopening. A handler returning success or
the consumer sending `FIN` alone does not prove a durable acknowledgement.
The driver also runs the app's selected `test` suite. Allow several minutes
for the repeated compiler checks and process launches.

## Selection and process boundaries

- Repeat `.senketsu/bin/senketsu setup` after changing the tool sources or
  their dependencies. Bootstrap locks setup, fetches locked dependencies
  and installs frozen native dev builds by rename. The launcher locates
  its checkout via `/proc/self/exe`, never by looking up another `senketsu`
  on `PATH`. A checkout without `bin/discovery` or `cli/pubsub/daemon` can
  install the launcher, but commands needing an absent component fail.
- Run inside a checked app or set `SENKETSU_SOURCES` to its checkout-relative
  directory. `SENKETSU_ENTRY`, if set, must be the **registered service**
  entry, not its publisher. An entry alone does not select an app. Only local,
  self-hosted development is supported.
- Every selected `run`, `exec`, `pubsub` or `test` runs `discovery.main`
  from the physical checkout with `COMPILER ROOT --locations`. The CLI checks
  the returned graph, grants and startup links. `SENKETSU_CATALOG` is fresh
  UTF-8 JSON metadata, never a file, secret store or input authority.
  The 120 KiB limit includes discovery's newline; normal OS argument and
  environment limits also apply.
- The CLI replaces its process with the installed `pubsubd.main` binary.
  The original argument vector after argv zero, working directory, stdio,
  signals and user environment pass through. The CLI replaces root, source,
  entry and catalog metadata and drops inherited Pub/Sub and NSQ bindings.
  `run` owns the foreground process; stop it with Ctrl+C or SIGTERM.
- Only `verify` and **unselected** `test` or `test --settings ROOT` delegate
  to the unchanged [repository adapter](../../../bin/README.md). These full
  gates keep their existing requirements, including Bun and, for the full
  tests, Docker. App commands never fall back to that adapter.
