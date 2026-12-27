# Configuration durations

These exact `InputSpace` explorations call the [native duration implementation](../storage/config_duration.blood)
and `std.Json`. They cross representative decimal forms, all seven unit spellings, adjacent terms,
precision boundaries, the largest whole count of each unit, normalized and overflowing parts, signed
clock limits, and scalar and record JSON. Integer reference values use fixed boundary vectors and
independent unit products. Adverse cases include carry, rejected syntax, sub-nanosecond loss, conflicting
values and narrowing. The domains are finite, not a proof over arbitrary strings, machine arithmetic,
the compiler, regular expression engines, or all configuration schemas. The [scenarios](../storage/config_duration_tests.blood)
also exercise real config files, validation, failed reloads and recovery. Generic layer rules are in
[settings](settings.md). See [the SDK and schema ranges](../storage/DURATION.md) for the two limits.

| Rule | Source | Obligation |
| --- | --- | --- |
| configduration-parts | sdk/storage/config_duration.blood:11 | Normalize nanosecond carry and reject only a carry beyond the largest whole second. |
| configduration-units | sdk/storage/config_duration.blood:18 | Whole-unit constructors and component reads retain exact time without overflowing an intermediate product. |
| configduration-value | sdk/storage/config_duration.blood:5 | Default is zero; copies, equality, hashing and ordering operate on normalized time rather than spelling or serialized precision. |
| configduration-grammar | sdk/storage/config_duration.blood:88 | Require nonempty adjacent unsigned ASCII numbers, digits on both sides of a decimal point and a recognized case-sensitive unit for every term. |
| configduration-scale | sdk/storage/config_duration.blood:58 | Sum any ordered pair of recognized units, including repeated units, both microsecond spellings and milliseconds distinct from minutes. |
| configduration-fractions | sdk/storage/config_duration.blood:80 | Keep the first 24 decimal places and truncate to nanoseconds per term, not after aggregation. |
| configduration-range | sdk/storage/config_duration.blood:70 | Each unit reaches the full Rust seconds and nanoseconds boundary; reject excess whole counts and aggregate overflow without wrapping. |
| configduration-schema | sdk/storage/config_duration.blood:38 | The shared schema and native conversion accept through signed 64-bit maximum nanoseconds; reject larger intervals and negative native spans rather than saturating. |
| configduration-decode | sdk/storage/config_duration.blood:122 | JSON accepts valid strings only and reports the offending field for missing, ill-typed or malformed required durations. |
| configduration-wire | sdk/storage/config_duration.blood:110 | Serialize the complete, unpadded count of whole microseconds followed by us in a string; the round trip loses exactly the sub-microsecond remainder. |
