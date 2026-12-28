# Local cron jobs

Run a local job through the same app and service listeners as an ordinary
HTTP request. A job is metadata, **not a callback**. The Run session in
the workspace daemon owns the clock; Test and the app binary do not.

## Try it

Use Linux with Blood 0.0.25 and the repository's locked packages. From
the checkout root:

```text
blood cli/bootstrap.blood
.senketsu/bin/senketsu discover examples/cron --locations
cd examples/cron
../../.senketsu/bin/senketsu cron trigger record-run --execution-id run-1
../../.senketsu/bin/senketsu cron trigger record-run --execution-id run-1
../../.senketsu/bin/senketsu status --json
```

The first manual call opens Run and starts the service. GET `/jobs/runs`
on the printed `app_port` returns one row, even though both POSTs ran. The
[handler](jobs/main.blood) deduplicates, not the scheduler. By default it
keeps observations in memory, so a service restart clears them. To persist
the rows, apply [this migration](jobs/migrations/1_create_tables.up.sql) to
an empty disposable PostgreSQL database and supply its connection URL as
`JOBS_DATABASE_URL` **before** starting the service. This is the jobs app's
database, not the clock or management store.

`cron trigger nightly` returns 200. `cron trigger failing` prints the 500
response and exits nonzero. An omitted or whitespace-only ID generates a
new 16-digit hex ID. Repeating an ID always submits another request.

```text
../../.senketsu/bin/senketsu run --services 'none()'
```

Ctrl+C detaches the client. A serving Run can still fire with zero clients
and can wake a cold service. A quiet unpinned service cools after 15 minutes;
the workspace expires after 30 minutes with no services or clients. To
leave it serving indefinitely, keep a client attached. `run stop` ends the
session and its clock; `daemon stop` also ends this checkout's owner.

## Declare a schedule

```blood
/// Record a service observation.
const RECORD_RUN: senketsu.cron.Job =
    senketsu.cron.Job.new("record-run", "/jobs/record", .Every("15m"))
        .title("Record a run").run_in_local(true).tag("team", "ops")
```

Use a module-level constant in the declaring main service, with literal
arguments and a `/`-prefixed path. Register a POST route yourself. There
is no generated endpoint, gateway, access grant or check that the route
exists. A worker-only or gateway service cannot own jobs. Names have 1–63
lowercase ASCII letters, digits, `-` or `_`, start with a letter and end
with a letter or digit. `-` and `_` collide across the app. A job can have
one title, one local flag and at most 32 distinct tags. Tag keys start with
a lowercase letter and cannot start with `encore`. Keys and values use the
same alphabet up to 63 bytes; an empty value is allowed. Tags are discovery
metadata. Unset local and explicit false remain distinct; both default off.
All three unmodified fixture jobs default off.

* `.Every("1h30m")` starts at midnight UTC and repeats every 90 minutes.
  Combine positive-duration terms with `ms`, `s`, `m`, `h` or `d`. Their
  sum must be a whole number of minutes dividing 1,440. `45m` is valid;
  `7h` suggests `8h` (longer wins ties).
* `.Cron("0 9-17 * * MON-FRI")` uses five UTC fields: minute, hour,
  day of month, month, day of week (Sunday 0, not 7). Use comma lists,
  ascending ranges, `*`, `?`, three-letter day/month names and positive
  `/` steps. A stepped single runs through the field maximum. Restricted
  day fields match either one; with an unrestricted `*` or `?` (step 1),
  both must match. `*/2` counts as restricted.

Run wakes on UTC minute boundaries and samples the current minute. A
clock jump does not backfill; rewound minutes are not replayed within the
session. Each due job gets its own unpinned call, even if a previous one
is still in flight. No local retry, database lease or coalescing. A tick
refreshes declarations and settings, never opens a replacement Run and
doesn't proactively rebuild a warm service. Manual calls ignore enablement
and normally rebuild stale code (`--no-rebuild` opts out). A failed build
can leave the last good service answering, with a stale note and build
problem. Bad metadata stops selection rather than dispatching an old job.

For this fixture, `POST /jobs/jobs/record` goes to the **app port**, then
`POST /jobs/record` on the jobs service. Both have an empty body,
`x-encore-meta-caller: encore:platform`, `x-encore-cron-trigger: manual`
or `scheduled`, and the same execution and request IDs. Read
`senketsu.cron.TRIGGER_HEADER` and `senketsu.cron.IDEMPOTENCY_KEY_HEADER`.
The hops share a trace, not a span. A timeout can occur after the service
has already seen the request. Handle retries idempotently.

A cold CLI call provides its process environment; scheduled and MCP calls
use the daemon's. A running service keeps its snapshot. Process values
beat service defaults, which beat app defaults. `.env.local` overrides
`.env` within each directory. File substitutions see earlier definitions
in those files, not the shell. Reserved `SENKETSU_*`, `ENCORE_*` and
file-supplied `PORT` do not replace daemon assignments. Local HTTP apps
here have no secret declarations; secret substitutions are refused.

## Local controls

Run `../../.senketsu/bin/senketsu daemon` inside the app to start the
owner without opening Run. Its JSON status includes the loopback `mcp`
URL. Use that URL for MCP, or the same origin with
`/encore.daemon.v3.Workspaces/` followed by a method below for a unary
Connect JSON POST (`Content-Type: application/json`). Replace the example
absolute path with this checkout's physical app directory.

| Method | JSON body |
| --- | --- |
| `ListCronJobs` | `{"workspace":{"appRoot":"/path/to/examples/cron"}}` |
| `SetCronJobOverride` | `{"workspace":{"appRoot":"/path/to/examples/cron"},"job":"record-run","runLocally":true}` |
| `TriggerCronJob` | `{"workspace":{"appRoot":"/path/to/examples/cron"},"job":"record-run","executionId":"run-1","rebuild":true,"timeoutSeconds":60}` |

Setting false persists an explicit override. Omit `runLocally` to clear it.
List and set never open a session. `nextRunUnixMs` is zero when disabled,
closed, or no match exists within the next 366 days. A `ref` can replace
`appRoot` (for example `cron#second` for a linked checkout). Namespace
and `testSession` do not retarget cron. Overrides use the app storage key,
worktree and job in `$XDG_CONFIG_HOME/senketsu/senketsu.db` (default
`~/.config/senketsu/senketsu.db`). Without a store, reads use declarations
and writes fail. A broken override query fails list/set and suppresses
scheduled dispatch, not manual calls.

RPC defaults `rebuild` to false, and a zero timeout to 60 seconds. A
nonempty `environ` array of `KEY=value` strings requires the private
`X-Senketsu-Client` header. Read it only in a trusted local client from
`$XDG_DATA_HOME/senketsu/pubsub/workspace-<sha256(appRoot)>/cron-client`
(default data home `~/.local/share`); it changes at daemon startup. Never
log it. The CLI uses the private owner socket instead. Scheduled calls have
600 seconds. An HTTP failure is still a `call` result with status, base64
body, headers, trace, events and cursor. A selection or transport failure
is an RPC error. POST the same list body to
`/senketsu.Workspaces/RequestFeed` for the in-memory request history.

MCP `tools/list` and `tools/call` expose `cron_list`, `cron_set` and
`cron_trigger`. All take `app` (an absolute directory inside this app);
set and trigger take `job`. Set uses `run_locally` **strings** `on`,
`off` or `declared`. Trigger accepts `execution_id` and `rebuild` (default
true). A tool result includes the HTTP status, even for 500; invocation
errors set `isError`. This is the checkout's local HTTP JSON-RPC endpoint,
not a machine-wide registry or a general-purpose gRPC server.

The local listeners trust the development machine. Cron attribution from
loopback headers is **not authentication**. Do not expose these listeners
to other users or networks. A self-hosted app binary does **not** run this
scheduler. Operators must protect endpoints and schedule their own POSTs;
no platform signatures, automatic headers or managed retries are implied.
The older `/dev/cron` adapter and durable SQL jobs are separate APIs.

## Repeat the native acceptance checks

From the repository root, after bootstrap:

```text
blood --frozen build --dev croncheck.main -o .senketsu/bin/croncheck
.senketsu/bin/croncheck manual
.senketsu/bin/croncheck edits
.senketsu/bin/croncheck worktrees
.senketsu/bin/croncheck sibling
CRONCHECK_FAKETIME=/usr/lib/x86_64-linux-gnu/faketime/libfaketimeMT.so.1 .senketsu/bin/croncheck timers
```

The [driver](../../sdk/cmd/croncheck/main.blood) copies the installed
tools and app to private temporary checkouts. `manual` optionally takes
`CRONCHECK_PG` for a disposable, already migrated PostgreSQL instance.
Run other modes without it. `worktrees` needs Git with `worktree add
--orphan`. `sibling` runs service tests and `test -- EXEC ARGS` with a
separate Test service (`SENKETSU_TEST_APP_PORT`), then observes Test and
Run together across real minute boundaries. `timers` needs Linux
libfaketime's multithreaded library; only the scratch owner's wall clock
is shifted. Allow about 11 minutes. The driver suspends and resumes its
own service and changes only the temporary checkout's files and database.
Use an isolated loopback environment. These process and clock checks are
separate from the [finite safety models](../../sdk/verification/cron.md).
