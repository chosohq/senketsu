# Local object lifecycle

This extends the ordinary [storage obligations](storage.md); lifecycle sweeps
are explicit, clock-checked operations, not ordinary writes or a scheduler.
Each case uses fresh, private MemFs data, a supplied clock, one or two keys
and small version histories. File times are exact nanoseconds, with archived
ctime either injected from the model or supplied by the file adapter. The
race abstracts the shared/exclusive lock as a serialization point; a writer
and an applier can run in either order, with a separate preview. Assume
trustworthy monotonic observations, distinct file identities and revisions,
consistent versioning, and no out-of-band root changes during a call. This
does not establish POSIX durability, actual automatic tier selection, clock
accuracy, backup safety or multi-host exclusion.

| Rule | Source | Safety contract |
| --- | --- | --- |
| lifecycle-upload-class | sdk/storage/bucket.blood:64 | Stream and byte uploads use the override or bucket default, with Standard omitted and missing class interpreted as Standard. |
| lifecycle-auto | sdk/storage/conditions.blood:106 | An Auto bucket or automatic policy forbids manual tier transitions but allows expiry. |
| lifecycle-preview-only | sdk/storage/conditions_lifecycle.blood:185 | Preview creates no directories, locks or objects; existing bucket entries without a lock fail closed. |
| lifecycle-clock | sdk/storage/conditions_lifecycle.blood:46 | Time-dependent operations reject negative or saturated clocks; sweeps also reject zero and time moving backward since preview. |
| lifecycle-file-time | sdk/storage/conditions_lifecycle.blood:75 | Selected files require positive, nonfuture upload times and archive times from creation through observation. |
| lifecycle-prefix | sdk/storage/conditions_lifecycle.blood:69 | Literal prefix and bucket selection exclude unrelated objects, including with no rules. |
| lifecycle-age | sdk/storage/conditions_lifecycle.blood:134 | Only whole elapsed 86,400-second periods make a live action due. |
| lifecycle-precedence | sdk/storage/conditions_lifecycle.blood:97 | Across matching rules, expiration beats cold, which beats infrequent, independently of rule order. |
| lifecycle-no-warming | sdk/storage/conditions_lifecycle.blood:98 | Automatic and cold objects skip tier changes, and already transitioned objects never move back to warmer tiers. |
| lifecycle-metadata | sdk/storage/bucket.blood:304 | Metadata and retention changes preserve upload time, including across a lifecycle transition. |
| lifecycle-transition | sdk/storage/conditions_lifecycle.blood:175 | Tier changes verify and republish intact content, ETag, type, metadata and hold under a new revision; corrupt copies cannot commit. |
| lifecycle-expire | sdk/storage/conditions_lifecycle.blood:172 | Expiry removes only the live key; expiry and tier changes archive the input revision only under versioning. |
| lifecycle-hold | sdk/storage/conditions_lifecycle.blood:156 | An unexpired hold blocks transition, expiry and cleanup regardless of handle settings, and an explicit sweep may act at expiry without manual release. |
| lifecycle-minimum | sdk/storage/conditions_lifecycle.blood:156 | Per-run retention_days protects deletions by upload age, including count-only pruning, but does not delay a tier change. |
| lifecycle-prune | sdk/storage/conditions_lifecycle.blood:107 | Pruning requires explicit matching cleanup and both strongest age and count thresholds across overlaps. |
| lifecycle-archive-age | sdk/storage/conditions_lifecycle.blood:150 | Archive eligibility starts at archival, including on deleted keys, not at original upload. |
| lifecycle-count | sdk/storage/conditions_lifecycle.blood:145 | Only strictly newer archives of the same key count; tied newest versions are kept together. |
| lifecycle-projection | sdk/storage/conditions_lifecycle.blood:159 | Only an executable versioned live action adds a projected newer archive; that new archive is not swept in the same pass. |
| lifecycle-interrupted | sdk/storage/conditions_lifecycle.blood:141 | A link to the current file is not a historic version, while another file with the same revision fails preflight. |
| lifecycle-report | sdk/storage/conditions_lifecycle.blood:83 | A repeatable report lists keys, input revisions and kinds only, ordered by key, then current before newest archive, and revision for ties. |
| lifecycle-binding | sdk/storage/conditions_lifecycle.blood:217 | A reviewed preview cannot execute against a different root, bucket or versioning mode. |
| lifecycle-preflight | sdk/storage/conditions_lifecycle.blood:223 | A stale, edited, newly due, reclassified or corrupt report cannot execute even its first otherwise-valid action. |
| lifecycle-writer | sdk/storage/conditions_lifecycle.blood:219 | A conditional writer and an expiry using the same input revision cannot both win or delete the replacement. |
| lifecycle-replay | sdk/storage/conditions_lifecycle.blood:224 | A completed nonempty plan cannot be replayed; an unchanged empty sweep has no effects. |
| lifecycle-partial | sdk/storage/conditions_lifecycle.blood:225 | Execution stops on the first failure; already published actions need not roll back and later actions do not run. |
