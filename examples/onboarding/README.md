# Onboarding: a named topic across two services

`users` and `mailer` are sibling Blood packages. They both depend on the
small `onboarding` package for `SignupEvent`, not on one another. The same
installed CLI and embedded broker as [signups](../signups/README.md) run
the app. There is no application database, cache, gateway, second daemon,
external `nsqd` or frontend.

## Try it

From the repository root on Linux with Blood 0.0.25 on `PATH`:

```text
blood cli/bootstrap.blood
.senketsu/bin/senketsu discover examples/onboarding --locations
cd examples/onboarding
SENKETSU_PUBSUB=1 ../../.senketsu/bin/senketsu run -s users --observe
```

The first terminal keeps `users` up. `--observe` prints structural events.
The opt-in grants private queue controls in this checkout and namespace
for this exact catalog. It does **not** grant either service publish access.
Leave that terminal connected. In another, from `examples/onboarding`:

```text
../../.senketsu/bin/senketsu pubsub pause signups send-welcome --confirm
../../.senketsu/bin/senketsu exec -s users -- publish ada
../../.senketsu/bin/senketsu pubsub queue signups send-welcome
../../.senketsu/bin/senketsu status --json
../../.senketsu/bin/senketsu pubsub resume signups send-welcome --confirm
../../.senketsu/bin/senketsu pubsub show ID
../../.senketsu/bin/senketsu cron trigger review-signups --execution-id manual-run
```

Use the printed ID for `ID`. The paused message waits at zero attempts.
Resume starts the mailer process, which prints `welcome, ada`. Look for the
same ID and traceparent on the `publish` and `process` events. `handled`
means the callback succeeded. Only the broker history proves `acked` at
attempt one. Publishing need not wait for the callback. Use idempotent
handlers: interrupted work and ambiguous publish replies can be replayed.

Alternatively POST to `/users/signup/ada` on the printed app URL. It returns
the SDK message ID. This small HTTP caller exercises the service itself;
it is not an endpoint supplied by the
[Rust guide](https://encore.dev/docs/rs/primitives/pubsub). The separate
`review-signups` job is off locally by default. Enable it via the
[workspace controls](../cron/README.md) to send a POST to users each UTC
minute. A scheduled call cannot reopen a stopped Run.

```text
../../.senketsu/bin/senketsu run stop
../../.senketsu/bin/senketsu pubsub publish signups '{"user_id":"grace"}' --confirm
../../.senketsu/bin/senketsu daemon stop
SENKETSU_PUBSUB=1 ../../.senketsu/bin/senketsu run -s 'none()' --observe
```

Only mailer should start on this backlog. Check both IDs again from the
second terminal. Ctrl+C detaches a client, `run stop` closes the generation
and `daemon stop` closes the workspace owner. Opening a new Run without
`SENKETSU_PUBSUB=1` as a run client clears the private operator grant. Use
`-n NAME` consistently for an isolated namespace. Existing single-service
keys and legacy queues are not migrated.

## Follow personal data

From `examples/onboarding`, inspect the same application without starting it:

```text
../../.senketsu/bin/senketsu policy list
../../.senketsu/bin/senketsu policy check --json
../../.senketsu/bin/senketsu policy eval 'reaches(self).map(r, r.id)' --subject service:users
../../.senketsu/bin/senketsu policy eval 'self.locations' --subject 'resource_link:users->pubsub_topic:signups'
../../.senketsu/bin/senketsu policy eval 'self.crossing' --subject 'subscription_link:mailer->pubsub_topic:signups'
```

The rule in [senketsu.app.json](senketsu.app.json) matches `users` because
[its domain](users/senketsu.domain.json) sets `data=pii`. Users reaches
`pubsub_topic:signups` and `pubsub_subscription:signups.send-welcome`.
The publisher is the call at `users/events.blood:8:5`. A named handle is not
a publish. The receiving declaration at `mailer/events.blood:8:51` belongs
to `shop/notifications` even though it references a topic in `shop/identity`.

Change `operational` to `analytics` in
[mailer/senketsu.domain.json](mailer/senketsu.domain.json), not in the service.
`policy check` will now exit 1 and show `ENC0061` on `service:users`, the
deciding subexpression and the inherited tag. The service's own
`data=operational` does **not** override its subscription. Try `exec` and
`pubsub show` as above: local delivery continues. Changing the rule to
`"effect": "warn"` keeps the finding but makes check succeed. Misspell a
field and check reports `ENC0060` even on a warning. Undo the edits;
`status --json` and the attached Run clear the report without restarting
the services. See [local policies](../../docs/local-policies.md) for scope,
syntax, command results and safety limits.

## Contract

* `users/events.blood` declares the app-wide `signups` topic once. The
  **call** in `signed_up` grants users publish. The optional
  `accounts.publisher.main` is a separately compiled executable, not a
  permission declaration. No publisher command is selected by naming a
  topic or starting a service.
* `mailer/events.blood` uses a typed, literal `Topic.named`. It has no
  configuration of its own. `Subscription.new` gives mailer receive on
  the resolved `(signups, send-welcome)` pair only. The app's main links
  `send_welcome` with `senketsu.pubsub.run`. A concurrent additional
  subscription uses `senketsu.pubsub.subscribe` with the checked binding
  and the same stop flag. Only the main `run` watches process signals.
  Registration and an active broker connection are checked separately.
* All declarations are direct zero-argument typed Blood functions.
  Discovery follows compiler identities and source positions, not text
  matches alone. Use a direct `publish`, `publish_with`, `publish_batch`
  or `reference(senketsu.pubsub.perms.Publisher {})`. Pass the returned
  `TopicRef` to helpers, not the raw topic. The SDK checks the exact topic
  grant before live sends. This is local process configuration, not NSQ
  authentication: the loopback broker assumes trusted local code.
* The subscription name is unique per resolved topic. Hyphens and
  underscores collide for duplicate checks, not lookups. Preserving
  separate topic and subscription fields avoids splitting a dotted topic.
  `pubsub list` emits an array for multiple queues and a single object
  for one. Select a pair explicitly for queue mutations. The same ID may
  have several delivery records when the topic fans out.
* The reference is [Encore v2.0.6](https://github.com/encoredev/encore/tree/31b2a0f537f8e9f6ff5349627692371ae14608b8).
  Like the [later validator](https://github.com/encoredev/encore/blob/60eb09d2ff79e6b3ffa8f5e5bea8af5480fc3f76/crates/encore_parser/src/validate.rs#L802),
  reject unresolved targets and mixed-spelling duplicates rather than
  emitting an empty target or silently replacing a channel. Blood also
  requires a matching payload type and a linked target. A missing callback
  fails admission rather than leaving an apparently ready subscriber.
  Restore the source and use `run new` for a changed catalog. The namespace
  is not keyed by the first subscriber or by the handler version.

## Worker placement

The default example remains main-only. To run the same callback in its own
process instead, use this `mailer/senketsu.service.json` and add
`.worker("fulfillment")` to `Subscription.new(new_users(), "send-welcome")`
in [mailer/events.blood](mailer/events.blood):

```json
{
  "name": "mailer",
  "api": false,
  "workers": {
    "fulfillment": { "bin": "dispatch", "args": ["delivery"], "shutdown_timeout": "12s" },
    "reconciler": { "bin": "standby", "instances": "one" }
  }
}
```

`bin` selects a public entry in the service package: `dispatch` means
[`mailer.dispatch.main`](mailer/dispatch/main.blood), and `standby` means
[`mailer.standby.main`](mailer/standby/main.blood). Both link the handler.
Only `mailer.fulfillment` consumes it. An omitted assignment is **main**,
not an arbitrary available worker. Omitting `api: false` enables the
package’s default entry (or use `"bin":"mailer"`). An HTTP request can
wake workers but gets 502 without a main. Cron cannot target workers.
`instances` is `any` or `one`; it is not a lock or a local replica count.
Worker names are unique, case-sensitive lowercase labels up to 63 bytes.
`api:false` requires at least one and forbids main process settings.

Use `senketsu.pubsub.run_worker` for a typed subscription, or
`senketsu.run_worker()` with the SDK's `Managed` and `FinalExport` layers
for your own cooperative loop. `senketsu.env.app_meta().deploy.worker`
identifies the role. `senketsu.env.service("users")` looks up the service
URL, not a worker address. Calls contribute service links to policy.

On a trusted Linux checkout `dev.cmd` is an argv array replacing normal
build and launch. It receives no implicit `args`. The two `dev` hooks take
an existing command line, or `{"command":"…","env":{"KEY":"value"}}`.
As in the [Rust reference](https://encore.dev/docs/rs/primitives/workers),
these run through the system shell in the service directory. Only run a
trusted checkout. `before` runs before the build and can fail the start;
`after` runs once the child exits, is best-effort and has a separate 10s
limit. `SENKETSU_EXIT_CODE` is empty for manager stops and signals.
`start` is launch metadata for releases, not used locally. The checked
subscription path requires a directly linked Blood entry, not arbitrary
`dev.cmd` code. Unlinked and mistyped assignments fail discovery, unlike
the stable Rust case where an unlinked worker could appear healthy.

Launches have `SENKETSU_SERVICE`, `SENKETSU_SERVICE_INSTANCE_ID`,
service discovery URLs and service-scoped topic privileges. Workers get
`SENKETSU_WORKER`, not a listen address. Only the service main has an HTTP
port. The worker readiness probe measures 250ms of process survival, not a
subscriber handshake. `status --json` distinguishes the parent, workers,
instance, PID, hold, last exit and hook result. Check broker history and
actual handler events separately. After TERM the SDK stops intake and
drains outstanding work (local default 10s). The supervisor independently
forces termination after 10s. A successful `run stop` is **not** an ACK.

With worker declarations, attached `run` clients request replacement for
affected services after a checked edit. Use `--watch=false` to keep the
old build and inspect `stale` before `run rebuild --wait`. Invalid edits
leave the last valid graph installed. Workers stop before replacement;
an HTTP candidate can fail while the previous main keeps serving. After a
catalog change, renew private operator consent explicitly by attaching with
`SENKETSU_PUBSUB=1` or opening a new Run. `pubsub list` and `queue` select
current declarations. `show` and `history` report stored attempts, even for
an undeclared channel on a declared topic. Removing a subscription does
**not** stop durable fan-out. Reintroducing it may expose a backlog; no
automatic purge or republish occurs.

Use a [checked subscription filter](../signups/README.md#selecting-deliveries)
on either side of `.worker(...)` and `.tag(...)`. For example,
`.filter("attrs.region == 'eu'").worker("fulfillment")` only routes matching
publications to that worker. The publisher's permissions and the named
consumer's service identity are unchanged. The filter belongs to the resolved
topic and subscription pair, not the alias or the worker. Pausing one
channel never stops admission to another. `show` returns an unmatched record,
a single delivery or an array of deliveries for the publication.

## Installed acceptance

After bootstrap, from the checkout root:

```text
blood --frozen run --dev namedcheck.main
blood --frozen run --dev namedcheck.main -- policy
blood --frozen run --dev namedcheck.main -- workers
blood --frozen run --dev namedcheck.main -- drain
blood --frozen run --dev namedcheck.main -- reload
blood --frozen run --dev namedcheck.main -- commands
blood --frozen run --dev namedcheck.main -- authority
blood --frozen run --dev namedcheck.main -- filters
blood --frozen run --dev namedcheck.main -- single-filter
```

The native driver copies the installed programs and sources into a private
temporary checkout. `core`, `recovery` and `pairs` can also run separately
as arguments to the built driver. They exercise real caller and handler
processes, manual and scheduled cron on the same Run, wrong grants, malformed
and repaired source, abrupt process and owner loss, independent namespaces
and simultaneous same-named subscriptions. `filters` copies the named app,
wires two filtered consumers on separate workers and checks SDK sends,
independent pauses, Test recipients, handler effects and reopened receipts.
`single-filter` copies signups, checks diagnostics and stale metadata, and
changes the filter with paused work in a Run. No cloud tests or external
services. The [verification inventory](../../sdk/verification/named.md)
states the finite model boundaries.
