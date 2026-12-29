# Local PostgreSQL

The first five decision models call the native plan and migration filename code. The lifecycle graph explores two Run generations, one simultaneous Check, one attached Exec, owner loss and recovery. The schema graph explores two migrations, dirty/interrupted batches, stale versus current repair and the startup barrier. The remaining decisions model Test, role and backend boundaries on finite partitions. They do not prove compiler discovery, isolation from hostile schema authors, the kernel, process scheduling, SQL semantics, advisory locks, cryptography, image downloads or the PostgreSQL protocol. `pgclustercheck.main` exercises real servers and SDK permissions separately.

| Rule | Source | Contract |
| --- | --- | --- |
| pgcluster-names | sdk/internal/pgcluster/plan.blood:54 | Accept lowercase resource names through 63 bytes including interior hyphens and underscores, excluding reserved database prefixes. |
| pgcluster-authority | sdk/internal/pgcluster/plan.blood:73 | Require complete session identity, unambiguous declarations, contained migration paths and known demand targets before startup. |
| pgcluster-storage | sdk/internal/pgcluster/plan.blood:110 | Native is the default. App, backend and Test select distinct stores; session and generation do not. |
| pgcluster-endpoints | sdk/internal/pgcluster/plan.blood:102 | Deduplicate exact service, database and endpoint demands; never infer an endpoint from ownership, a different service or another endpoint. |
| pgcluster-files | sdk/internal/pgcluster/migrations.blood:17 | Numbered migration files use the rightmost up or down marker and accept leading zeros. |
| pgcluster-barrier | sdk/internal/pgcluster/lease.blood:74 | Do not publish any service binding until all databases have completed setup. An omitted declaration cannot hide a dirty journal. |
| pgcluster-dirty | sdk/internal/pgcluster/migrations.blood:168 | Commit the dirty marker before a batch; on interruption do not mark the batch successful. |
| pgcluster-repair | sdk/internal/pgcluster/migrations.blood:173 | Refuse stale repair and automatic retries of dirty versions. An explicit matching version override can resume. |
| pgcluster-ordered | sdk/internal/pgcluster/migrations.blood:115 | Apply pending up files in increasing numeric order and do not repeat an applied version. |
| pgcluster-session | sdk/internal/pgcluster/lease.blood:67 | Independent Check sessions pin the same Run storage without replacing the Run generation. |
| pgcluster-attach | sdk/internal/pgcluster/lease.blood:118 | Only an exact live owner, matching session and checked Run generation may issue an attachment. |
| pgcluster-pin | sdk/internal/pgcluster/lease.blood:54 | The last holder stops the postmaster. Releasing one holder leaves every other claim usable. |
| pgcluster-retire | sdk/internal/pgcluster/claims.blood:79 | Retire stale login credentials and disconnect their backends, never an active sibling. |
| pgcluster-recover | sdk/internal/pgcluster/claims.blood:60 | A dead owner's file pins disappear; the next prepare reconciles abandoned claims. |
| pgcluster-case | sdk/internal/pgcluster/claims.blood:25 | Test logins are scoped to one clone and grant, not the whole Test session. |
| pgcluster-template | sdk/internal/pgcluster/provision.blood:54 | Reuse only completed matching Test templates and freeze native templates before snapshotting. |
| pgcluster-login | sdk/internal/pgcluster/claims.blood:12 | Bind a checked service identity only after authentication; reader endpoints also require read-only defaults and no memberships. |
| pgcluster-ownership | sdk/internal/pgcluster/roles.blood:51 | Transfer migration-created objects to the database admin, excluding system, linked and extension-owned objects. |
| pgcluster-health | sdk/internal/pgcluster/lease.blood:107 | Only the owned, current, authenticated cluster and responsive service endpoints are healthy. |
| pgcluster-fork | sdk/internal/pgcluster/lease.blood:35 | Branch from default at most once for a new native non-default Run namespace. |
