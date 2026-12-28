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
  requires a matching payload type and a linked main. A missing callback
  fails admission rather than leaving an apparently ready subscriber.
  Restore the source and use `run new` for a changed catalog. The namespace
  is not keyed by the first subscriber or by the handler version.

## Installed acceptance

After bootstrap, from the checkout root:

```text
blood --frozen run --dev namedcheck.main
blood --frozen run --dev namedcheck.main -- policy
```

The native driver copies the installed programs and sources into a private
temporary checkout. `core`, `recovery` and `pairs` can also run separately
as arguments to the built driver. They exercise real caller and handler
processes, manual and scheduled cron on the same Run, wrong grants, malformed
and repaired source, abrupt process and owner loss, independent namespaces
and simultaneous same-named subscriptions. No cloud tests or external
services. The [verification inventory](../../sdk/verification/named.md)
states the finite model boundaries.
