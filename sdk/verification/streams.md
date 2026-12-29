# Redis stream commands and delivery

## Modeling assumptions and limits

The SDK owns namespacing, command choice, reply decoding, batch indexing, connection selection and cleanup. Redis owns stream ordering, each group's cursor, the pending entries list, elapsed idle time and atomic ownership changes. The models exercise the actual Blood command builders, pool, wire client and decoders. They assume ordered RESP replies, atomic execution of one Redis command and a caller that treats a lost response as an unknown outcome. They do not prove the Redis implementation, persistence settings, exactly-once effects, network timing, arbitrary input sizes, or progress under cancellation.

## What the models check

* Input partitions include missing, misaligned and reserved-word arguments, a primary and alternate readers, two streams, two consumers, RESP2 arrays, RESP3 maps, duplicate fields, deleted payloads and malformed shapes. The claim model crosses two independently absent or pending IDs with idle ages 9 and 10 and thresholds 0, 10 and 11 ms. Redis supplies the eligible subset. The model checks the exact requested IDs, order, threshold and decoded subset, not Redis's clock.
* An independent RESP peer compares request bytes and supplies reply and failure variants. The cut model loses each possible suffix of one group delivery; the blocking model crosses grouped and plain reads, zero, finite and sub-millisecond durations, data, timeout, denial, foreign keys and interrupted polls before or during a reply. It holds a real SDK lease over simulated sockets and checks the next PING and the final socket count. The [live cancellation](../jobs/cache_stream_block_tests.blood), [group recovery](../jobs/cache_stream_tests.blood) and [permissions and batches](../jobs/cache_stream_error_tests.blood) tests cover the server behavior separately.

| Rule | Source | Safety contract |
| --- | --- | --- |
| streams-layout | sdk/jobs/cache_stream_commands.blood:27 | Nonblocking raw reads prefix precisely the keys after STREAMS, never IDs, options, group or consumer. Reject malformed, unbalanced and blocking layouts on ordinary sockets and queues. |
| streams-preflight | sdk/jobs/cache_stream_queue.blood:3 | Reject empty or mismatched typed key and ID slices, zero counts and claim IDs masquerading as options before queueing the operation. |
| streams-reader | sdk/jobs/cache_pool.blood:109 | A blocking read handle inherits the selected database and prefix, respects primary-only access and cannot silently redirect an invalid reader. |
| streams-admin | sdk/jobs/cache_streams.blood:92 | Prefix the stream, not the group or start ID. Create a missing stream only on explicit MKSTREAM. Distinguish cursor reset, missing group on destroy, server refusal and malformed statuses. |
| streams-consumer | sdk/jobs/cache_streams.blood:112 | Send the named group and consumer unchanged. Creation returns a strict boolean, deletion the nonnegative pending count; never turn a permission error into absence. |
| streams-info | sdk/jobs/cache_stream_replies.blood:146 | Decode stream length, group count, tree keys, generated ID and nullable endpoints from array or map. Reject incomplete or inconsistent endpoints. |
| streams-read | sdk/jobs/cache_stream_reads.blood:29 | Preserve cursor order, optional count, returned logical keys and duplicate fields. Reject foreign, unrequested, malformed or tombstoned plain reads, and distinguish a nil reply from an error. |
| streams-delivery | sdk/jobs/cache_streams.blood:122 | Issue a delivery-recording XREADGROUP with explicit group, consumer and per-key cursors. Distinguish deleted history from malformed new deliveries and a missing group from an empty result. |
| streams-pending | sdk/jobs/cache_stream_replies.blood:82 | Retain summary bounds and consumer counts. Empty means no IDs or owners. Reject malformed, negative or inconsistent totals and preserve access failures. |
| streams-detail | sdk/jobs/cache_stream_replies.blood:107 | Preserve exclusive bounds, IDLE and consumer filters and differentiate ID, current owner, elapsed milliseconds and delivery count. Reject truncated rows and negative counters. |
| streams-ack | sdk/jobs/cache_streams.blood:129 | Send exactly the requested IDs and report Redis's count, including zero on a repeated acknowledgement. Do not manufacture success on malformed or denied replies. |
| streams-claim | sdk/jobs/cache_streams.blood:134 | Ask Redis to transfer only the named IDs with the exact minimum idle threshold, without FORCE or retry. Return only the entries Redis transferred in reply order. |
| streams-auto | sdk/jobs/cache_stream_replies.blood:122 | Forward the inclusive cursor, threshold and optional count. Preserve the next cursor, claimed payloads and deleted IDs, flag legacy null entries and reject malformed replies. |
| streams-batch | sdk/jobs/cache_stream_commands.blood:71 | Unprefix only read result slots in a strict batch or transaction. Keep neighbors, indexed denials and the following PING synchronized; refuse a blocking suffix before any send. |
| streams-cut | sdk/jobs/cache_commands.blood:74 | Never replay an interrupted group read. An incomplete delivery reply retires the socket and prevents a subsequent ACK on it. |
| streams-block | sdk/jobs/cache_pool.blood:113 | Plain and group waits send BLOCK on one dedicated socket even with the only lease occupied. Timeout, data, malformed reply, denial and interruption all close it and leave the normal socket usable. |
