# Redis script invocation

## Modeling assumptions and limits

These finite models exercise the SDK command builders, RESP client, pool, preflight and reply conversions. An independent peer compares wire bytes, supplies complete or interrupted replies and checks socket cleanup. It does not evaluate Lua. The empty source has a known SHA-1 and is never executed by the models. Server atomicity, VM sandboxing, cache retention, Redis ACLs and arbitrary input sizes are outside these SDK proofs. A lost reply does not tell the caller whether a write took effect.

The [independent consumer](../../examples/hello/redis_script_tests.blood) and [server cases](../storage/redis/script_live_tests.blood) use hash-checked, unchanged scripts from Encore v2.0.6 on a disposable loopback listener. See the [usage and replay instructions](../storage/redis/README.md).

| Rule | Source | Safety contract |
| --- | --- | --- |
| redisscript-reply | sdk/storage/redis/script.blood:180 | Write or read-only invocations send EVALSHA or EVALSHA_RO first. Only an exact NOSCRIPT server code permits one source fallback, with the same mode and order. Preserve all server refusals and leave the next reply synchronized. |
| redisscript-cut | sdk/storage/redis/script.blood:42 | Every incomplete integer response before or after the cache miss reports an unavailable connection, never a decoded result or another replay. The unusable socket cannot send again. |
| redisscript-batch | sdk/jobs/cache_publish.blood:139 | A mixed pipeline or transaction sends no command before preflight. Each queued script is a single source invocation at its original position, even when a later server reply is an error; a rejected raw EVAL sends nothing. |
| redisscript-watch | sdk/storage/redis/script.blood:83 | Inside a watched transaction send the source once per EXEC attempt. A WATCH conflict rebuilds the queue; command failure does not retry the transaction. |
| redisscript-reader | sdk/storage/redis/script.blood:208 | Both read handles refuse undeclared writes before acquisition. Read-only scripts stay on the selected pool including fallback, surface server write refusals, and do not escape a saturated pool. |
| redisscript-values | sdk/storage/redis/types.blood:94 | Preserve binary, integer, tuple, array, boolean and absent values. Reject invalid string and numeric encodings, non-convertible members and malformed tuple or JSON replies. |
| redisscript-args | sdk/storage/redis/types.blood:3 | Keep declared key positions independent of values. Empty, duplicate and physical-looking names remain keys, byte vectors remain single arguments, and an absent option contributes no argument. |
