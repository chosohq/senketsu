# Durable UTC jobs

Use `Job.durable(local)` instead of the in-memory `JobRunner` when replicas share a PostgreSQL database. It validates the same schedule, accepts names up to 63 bytes, and returns `None` in local mode unless `run_in_local` is true. Constructing it never starts a timer. Manual `job.manual(id)` calls are independent of the cursor.

```blood
let job = senketsu.Job { name: "refresh", path: "/internal/refresh", schedule: "45m" }
if job.durable(local)? is .Some(schedule) {
    senketsu.cron_schema(mut owner)?
    schedule.register(mut owner)?
}
```

Run the schema and registration step under the migration identity. Register each name once per database and search path. The first occurrence is strictly after registration according to the PostgreSQL clock. Registration is safe to repeat; it never resets an existing cursor, retry or lease. Moving the handler path does not change the execution ID. Changing the schedule text under an existing name fails registration: drain the old schedule and explicitly migrate its cursor while replicas are stopped, or register a new name. A replica with a different schedule cannot claim the row.

On each poll, use an autocommit connection. Don't start work inside an uncommitted transaction. Finish only after the effect is durable:

```blood
if job.durable(local)? is .Some(schedule) {
    if schedule.claim(mut db)? is .Some(lease) {
        let success = deliver(lease.run)
        let accepted = lease.finish(mut db, success)?
        if !accepted { std.sys.Stdio.eprintln("Cron lease lost") }
    }
}
```

`deliver` is the application's handler. The [storefront](../../examples/storefront/schedule.blood) releases its database connection before entering `run_report`, then borrows a connection for completion. It polls the daily schedule at most once every five seconds per serving replica. Developer mode leaves it disabled. With external security, run `migrate` and apply [grants.sql](../../deploy/secure/grants.sql) before starting the app. Runtime can read and advance the cursor but cannot register, rename, reschedule or remove jobs.

## Recovery and limits

- One row per job holds the earliest unfinished UTC occurrence in `due_ns`. A poll claims at most that one occurrence. Completion advances from its scheduled time, not the current time. An outage creates no queue rows or unbounded scan; repeated polls drain missed dates in order. Monitor lag if work arrives faster than the handler drains it.
- PostgreSQL serializes competing claims with `FOR UPDATE SKIP LOCKED`. A claim reserves the occurrence for 90 seconds (`available_at`) with a distinct sequence token, even across transaction rollback. Expired or replaced owners cannot advance or retry it. A `false` completion result means the lease was not accepted; don't overwrite the cursor. Database errors can leave the result unknown.
- Each occurrence has at most three delivery leases. A negative completion releases the lease and defers the next attempt by 5 then 10 seconds. A crash costs one attempt; an expired third lease is retired by a subsequent poll without calling the handler again. Terminal failure advances the cursor, increments `failures` and records `last_failed_ns`. These are bounded diagnostics, not a failure archive. Alert on changes and retain operational logs if every failure must be replayable.
- Effects are **not exactly once**. The handler may outlive its lease or commit just before a crash. Deduplicate with `lease.run.execution_id` (`<name>:<UTC Unix nanoseconds>`) in the effect's transaction. `lease.attempt` counts durable claims; `JobRun.dispatch` separately permits up to three immediate handler attempts per claim. The storefront uses `reports.execution_id` as a primary key and `ON CONFLICT DO NOTHING`. A recovered daily report snapshots orders when it executes, not the historical state at midnight.

`bin/senketsu test` exercises this against disposable PostgreSQL, including two independent connections, rollback, stale completion, abandoned leases, failed handler retries, missed dates and a report committed before its scheduler acknowledgement.
