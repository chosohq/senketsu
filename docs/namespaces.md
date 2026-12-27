# Fork a stopped local checkout

`namespace fork` is an explicit, one-time copy of **disposable, synthetic
development data**. Run it in a fresh destination, before the first `run`
or `session start` there. The source is another checkout, **not** a volume
name, database URL or path to a data directory. Nothing is forked on startup.

```sh
# In the original checkout, after creating some synthetic orders:
bin/senketsu session stop             # or Ctrl+C and wait for foreground run
source_checkout=$(pwd -P)

# In a fresh worktree of the same revision:
cd ../branch-a
bin/senketsu namespace fork "$source_checkout"
bin/senketsu namespace smoke /orders
bin/senketsu namespace smoke /receipts/1
bin/senketsu session start
```

Repeat the fork in another fresh worktree to start two branches from the
same stopped source. They can then run concurrently on [separate session
ports](sessions.md). Writes, expirations and deletes are independent. Neither
`fork` nor `session stop` deletes a namespace or updates an existing copy.
To start empty, simply skip the fork. Reusing a checkout path can reuse old
data; use a new path instead.

## Before copying

- Use the [local runner prerequisites](../bin/README.md), GNU `sed`, a local
  Unix Docker socket, and the trusted `postgres:17-alpine` and `redis:7-alpine`
  images already used by `run`. The copy helpers have no network, publish no
  ports and never pull images. Allow space for an extra temporary PostgreSQL
  cluster as well as the destination. This is not a cheap copy-on-write fork.
- Use the same user, Docker daemon, private canonical
  `${XDG_DATA_HOME:-$HOME/.local/share}/senketsu` directory and `SENKETSU_ENTRY`
  (`storefront.main` by default) as the original run. Both checkouts must be
  trusted. Use only namespaces created with checkout-managed resources, never
  external bindings, shared storage or cloud profiles. Keep other writers and
  Docker maintenance stopped; the CLI locks cannot stop direct file or Docker
  administration. Do not edit either checkout during the copy.
- Fork **before** changing code. The CLI compares the two trees' Blood sources,
  package locks and `*.up.sql` files and reads the **destination**'s compiled
  plan. It does not execute the source checkout. Both namespaces use the usual
  checkout-path, entry and app-name identity. Attached, missing or unexpected
  volumes, mismatched migration records, unsafe storage and a nonempty target
  are errors. A host-side lock file alone does not count as data.

## What crosses the boundary

- A read-only mount supplies a temporary PostgreSQL 17 copy. A logical
  dump/restore into a newly initialized cluster preserves application schema,
  rows, sequences and migration history. Each managed database must have
  recorded SDK migrations with matching filenames and checksums, and no
  foreign servers. This is not a general cluster backup: roles, ownership,
  grants, replication publications and subscriptions aren't transferred.
  The target gets a fresh local PostgreSQL password.
- The SDK's `senketsu_deliveries` (also the storefront outbox), delivery history,
  confirmed acknowledgments, registrations and pause flags, `senketsu_outbox` and durable
  cron records start empty. The app registers its subscriptions and schedules
  on startup. Pending retries and dead letters stay in the source.
- Each Redis 7 cache gets its own checked append-only files, including
  absolute expirations. The local bucket store copies only regular object
  files and archived revisions, not locks. There is no remapping of user
  content: custom queues, credentials or personal data stored in your own
  rows, Redis keys or files would be copied. Don't use such data.

On an ordinary error the CLI removes its own temporary containers, newly
created Docker volumes and staged files. An interrupted machine or failed
Docker cleanup is **not** an atomic transaction across Docker and the host.
If `fork.pending` remains, do not start or reuse that namespace. Inspect the
private state and Docker resources (`senketsu.fork` labels) before manually
cleaning up only the failed target. No background repair or overwrite runs.

## Smoke versus service tests

`namespace smoke [/path]` starts a foreground runner on a temporary IPv4
loopback port, checks that the listener belongs to that runner, waits up to
180 seconds for readiness, performs one GET (`/readyz` by default) and stops
the runner. The response body goes to stdout; a failed boot or HTTP error
returns nonzero. Use a simple literal path, not a URL, query, redirect or curl
flags. **This uses real checkout data.** Just like `run`, it can create data,
apply migrations, consume messages and warm caches. It isn't a read-only
probe or an attachment to an already running service. Namespace commands
discard inherited `SENKETSU_SECRET_*` values and don't enable developer SQL.

`bin/senketsu check` remains a workspace check. `bin/senketsu test` uses
disposable services; [scoped Blood fixtures](../sdk/testing/README.md) do not
clone checkout data. `bash tests/namespaces.sh` exercises two forks from a
real stopped storefront with synthetic data, independent sessions and writes,
empty queues, smoke responses, unsafe inputs and rollback after a bad cache.
