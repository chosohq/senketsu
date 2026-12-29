# Object metadata

The [pinned validator](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_sdk_core/src/objects/validate.rs#L93-L124)
checks the final collection, not every insertion. Typed pair updates are
last-wins; duplicate **wire** fields, including escaped names, are ambiguous.
The character decisions exercise all ASCII bytes and representatives of
non-ASCII UTF-8. Size decisions cross the two aggregate limits with
single/multiple entries. The histories use MemFs, a single versioned key,
two old bodies, a candidate and one retry. The bridge decisions run the SDK
against recorded HTTP inputs or the native decoder on bounded documents.

This does not prove the compiler, digest strength, the OS or network, any
provider, or the legacy Go implementation. The legacy proxy has a stricter
wire contract (see [objects](objects.md)); an SDK success requires a
compatible adapter. The file-backed HTTP fixture is not a cloud emulator.

| Rule | Source | Safety contract |
| --- | --- | --- |
| objectmeta-key | sdk/storage/metadata.blood:26 | Keys are nonempty, start with a lowercase ASCII letter or digit, and additionally allow dash and underscore thereafter. No case folding or trimming. |
| objectmeta-value | sdk/storage/metadata.blood:31 | Empty values and every printable ASCII byte including outer spaces are accepted unchanged; controls, DEL and non-ASCII are refused. |
| objectmeta-pairs | sdk/storage/metadata.blood:47 | Both pair builders replace repeated keys, retain unrelated entries and validate only the resulting map. |
| objectmeta-size | sdk/storage/metadata.blood:17 | Count key and value bytes, not JSON escaping, number of fields or an individual field limit. Local and GCS accept 8192 bytes inclusive, S3 2048. |
| objectmeta-content | sdk/storage/metadata.blood:39 | Local upload content type refuses ASCII controls on both byte and stream uploads without acquiring data. |
| objectmeta-preflight | sdk/storage/conditions_stream.blood:44 | Local metadata refusal precedes filesystem access, stream reads and condition evaluation on uploads and map replacements. |
| objectmeta-history | sdk/storage/bucket.blood:351 | Refused writes preserve exact live and archived attributes and bytes, leave no new archive, and keep the live revision usable for a corrected write. |
| objectmeta-record | sdk/storage/bucket.blood:215 | Reject duplicate decoded metadata fields without losing access to uniquely encoded historical records written with the previous grammar. |
| objectmeta-provider | sdk/cloud/objects.blood:85 | Use the explicit provider or the revision family, conservatively 2048 bytes for an unbound create, and reject a mismatched provider on writes and reads. |
| objectmeta-stream | sdk/cloud/object_metadata.blood:27 | Validate before reading chunks, dispatch one exact attribute upload only at complete EOF, and propagate producer, size and transport failures without retry. |
| objectmeta-envelope | sdk/cloud/object_adapter.blood:26 | Decode only the authorized mutation shape with the corresponding create flag, provider revision, exact canonical base64 payload for uploads and no payload for replacement. |
| objectmeta-wire | sdk/cloud/object_adapter.blood:37 | Require a string map with unique decoded names and a valid provider-specific final byte count on native bridge ingress. |
| objectmeta-wire-size | sdk/cloud/object_adapter.blood:32 | Reject ingress documents past 6 MiB for uploads or 128 KiB for metadata edits. Bound attribute reply payloads to 128 KiB for explicit GCS and 32 KiB otherwise, plus the shared envelope. |
| objectmeta-response | sdk/cloud/object_metadata.blood:46 | Current and historical attribute envelopes preserve valid metadata exactly; fail on malformed, duplicate, oversized or wrong-provider replies. |
