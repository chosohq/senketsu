# One signup, one welcome

`users` declares the typed JSON topic `signups` and subscribes `send-welcome`.
[The declaration and handler](users/events.blood) follow the
[Encore Rust guide](https://encore.dev/docs/rs/primitives/pubsub).
[The service entry](main.blood) binds the actual function, not its name as a
string. Blood passes the effectful handler directly to `senketsu.pubsub.run`;
it isn't stored as a pure function pointer. The producer calls `signed_up`
and drops the returned message ID, as in the guide. There is no `/signup`
route or implicit HTTP gateway.

## Run

Use the native Senketsu launcher from the checkout, with Blood 0.0.25 on
`PATH` and its locked dependencies fetched. On Linux the workspace build
also uses Clang and the SDK's existing OpenSSL development libraries.
The **application** does not connect to a database. Neither the service nor
the test command needs PostgreSQL, Redis, a container engine, an installed
broker, a dashboard build, or provider credentials.

The native `pubsubd` entry can run directly in a workspace without the
launcher. From the checkout root, build once, then select the application
in both terminals:

```sh
blood --frozen build --dev pubsubd.main -o ./pubsubd
export SENKETSU_ROOT="$PWD" SENKETSU_SOURCES=examples/signups SENKETSU_ENTRY=signups.main
```

Use `./pubsubd run` in the first terminal and
`./pubsubd exec -- publish ada` in the second. `./pubsubd test` runs
the isolated suite described below. Stay at the checkout root with this
standalone build: it runs discovery directly.

With the native application launcher installed (`blood cli/bootstrap.blood`),
the same commands need no manual root or entry selection. From the checkout root:

```sh
SENKETSU_SOURCES=examples/signups .senketsu/bin/senketsu run
```

In another terminal:

```sh
cd examples/signups
../../.senketsu/bin/senketsu exec -- publish ada
```

The service prints `welcome, ada`. This is an **attached publisher**:
the publisher executable uses `senketsu.pubsub.Topic.publish` over NSQ V2
TCP and waits for the broker's `OK`, not for the handler. The launcher
reads the complete checked catalog again before binding. A stale catalog,
different entry, wrong service assignment or unavailable broker fails
closed. `run` is an attached client, not the owner. Ctrl+C or TERM detaches
it. The last client keeping `users` up releases that service; the session
remains reachable. `run attach` rejoins, `run stop` closes both session
listeners, and `daemon stop` releases the workspace's brokers. See the
[session commands](../../sdk/cmd/launcher/README.md#what-stays-running).
An `exec` without a session opens one with no pinned services.

The same `users` process also serves the reference scaffold's
`GET /hello/{name}`. Use `GET /users/hello/Ada` on the app port printed
by `run` to wake it, even after detaching. No HTTP call is needed to
publish, and there is no signup endpoint.

The private `broker.db` under `$XDG_DATA_HOME/senketsu/pubsub` (default
`~/.local/share/senketsu/pubsub`) survives replacement. The checkout,
manifest root, registered entry, app and `-n NAME` select the namespace;
`default` is the default. This is broker-internal storage, not a resource
in the app. No existing PostgreSQL data, grants, receipts or migrations
are touched. There is no implicit bridge to the mixed-resource storefront.
Treat the loopback data plane as trusted local plaintext.

## Observe an actual delivery

To also use private queue administration, opt in when opening the Run
with `SENKETSU_PUBSUB=1`. `--observe` separately opts in to structural
publisher and process events with the message ID, attempt, status and
traceparent. Neither switch is necessary for delivery. No application
payload or arbitrary attributes are included in these events. The welcome
text is the application's own output, not a diagnostic body capture.

For example, from `examples/signups` in both terminals:

```sh
SENKETSU_PUBSUB=1 ../../.senketsu/bin/senketsu run --services 'none()' --observe
```

```sh
../../.senketsu/bin/senketsu pubsub pause signups send-welcome --confirm
../../.senketsu/bin/senketsu exec -- publish ada
../../.senketsu/bin/senketsu pubsub publish signups '{"user_id":"grace"}' --attr source=cli --confirm
../../.senketsu/bin/senketsu pubsub queue signups send-welcome
../../.senketsu/bin/senketsu pubsub resume signups send-welcome --confirm
../../.senketsu/bin/senketsu pubsub history signups
```

The second publication is a separate **operator** path, directly through
the authorized broker handle. It does not add SDK attributes. Both start
at zero attempts while paused. `none()` starts the subscriber on eligible
work. The two greetings need not appear in a particular order. Use
`pubsub show ID` for the persisted outcome and ordinal attempt log, including
after stopping the owner. A handler success or written `FIN` is not a
durable acknowledgment. The application message ID and 16-hex broker
counter are different; repeating a publish can cause duplicate effects.
Use idempotent handlers.

`list`, `queue`, `history` and `show` report structural JSON, not archived
bodies. Mutations require `--confirm`. `release` accepts only retrying and
dead deliveries; `discard` requires an explicit `--id`, `--state` or
`--all`. `purge` removes only completed history. Namespaces are private;
the last granted catalog must match, and a new `run` without the operator
opt-in revokes the grant. An operator command can start the private owner
without opening a Run, an application database, a service or a TCP
management port.

## Selecting deliveries

Add one `.filter` directly to `welcome()`'s `Subscription.new` declaration:

```blood
senketsu.pubsub.Subscription.new(signups(), "send-welcome")
    .filter("!has(attrs.region) || attrs.region in ['eu', 'uk']")
```

The existing producer doesn't send `region`, so this expression admits it.
Try an operator publication with `--attr region=us --confirm`: `show ID`
reports `unmatched`, not a failed delivery. Use the typed `publish_with`
or batch methods to send application attributes. A positive test on a missing
key is false, so `attrs.region != 'us'` alone also admits a missing key.
To require presence, combine `has(attrs.region)` and the comparison with `&&`.

The argument must be a string literal. Supported CEL tests are `==`, `!=`,
`in` with a nonempty string list, `startsWith`, `has(attrs.key)` and
`'key' in attrs`. Use `attrs['x.region']` for a quoted key; combine conditions
with `!`, `&&`, `||` and parentheses. No payload access, computed operands,
regular expressions or arbitrary CEL functions. Both provider representations
must fit: GCP's rendered 256-byte limit is checked before SNS's five distinct
attributes, compatible tests per attribute and 150 value combinations.
This is local validation, not provisioning. Omit `.filter` to admit all;
blank, invalid or repeated options fail discovery. The checked catalog
contains the expression and its source range, so don't put secrets in it.

Run updates matching channel policies together. Narrowing prunes excluded
waiting and retrying work; in-flight work may finish. A dead letter can still
be inspected but is discarded on release if it no longer matches. Widening
or removing the filter never recreates missed or discarded deliveries.
After a catalog change, opt in again to use the private operator.

## Test

Run `../../.senketsu/bin/senketsu test` from `examples/signups`. This is
the selected app suite, not the repository verification command. Its
separate execution modes are:

1. [Service tests](users/events_tests.blood) intercept the same producer in
   a fresh scoped journal. No subscriber runs on publish. `deliver` calls
   the real handler once and returns one; the next call returns zero.
   `TestScope.load()` reads checked filters before wiring
   `senketsu.pubsub.Runtime.ServiceTest(move inputs)`. Load once for each
   fresh journal. The environment is not forwarded to parallel callbacks.
   `published` is a non-destructive snapshot of all original publications;
   `deliver` skips nonmatches before decoding. Each subscription has its
   own cursor. Each call handles at most 10,000 matches, including new ones the
   handler publishes to the same topic. If another match remains, it returns
   `ResourceExhausted` and leaves the next message untouched. A handler
   error stops delivery immediately; the next call retries that message
   with an incremented attempt. Run the [boundary and recovery tests](users/journal_tests.blood)
   with `blood --frozen test examples/signups` from the checkout root.
2. Explicit test instances use one native **in-memory** broker with physical
   topic and channel suffixes. The alpha channel exists before sending;
   beta's send cannot enter it. This bare transport does not install Run
   filters or declared retry budgets.
3. The **system** case starts actual executables against a separate temporary
   `pubsub/broker.db` with the checked filter. The observer checks a matching publisher and handler,
   including the propagated test ID, independent scope, quiet interval,
   trace linkage and durable ACK after reopening. A service with the wrong
   assignment must exit without consuming. The waiting test then fails
   settlement after two seconds of no possible progress; an unrelated
   test ID settles independently. The session is removed
   afterward. The [negative caller](probe/main.blood) deliberately reads the
   service-only journal **after** a successful live send. Its expected exit
   101 is checked separately from the normal publisher's exit 0. In system
   mode `published` reports `Unimplemented`, while `deliver` reports
   `FailedPrecondition`: handlers are already running in their own services.

The additional recovery exercise uses a separate test store, a bounded
policy and an incompatible JSON value to force five decoder failures, then
reopens and releases to a compatible string handler. A separate Linux
`/dev/full` output sink makes the real welcome callback return errors
before recovery with a writable sink. An interrupted delivery blocks a real
welcome write on a full pipe, kills the subscriber and verifies that the
same publication restarts at attempt 1 on ordinal 2 after reopen. All three
final ACKs are checked again after closing and reopening the store.
The guide itself has no deliberately failing handler. Test policy overrides do
not change the default application delivery policy.

This example uses one registered JSON publisher and a same-service
subscriber. For a named consumer and separate worker roles, see
[onboarding](../onboarding/README.md). NSQ clusters and cloud provisioning
aren't activated by this example. The companion entry
convention is `<package>.publisher.main` for the attached call and
`<package>.probe.main` for the isolated negative test and case inputs.
For the published model bounds, see [verification](../../sdk/verification/signups.md).
