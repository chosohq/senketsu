# Configuration durations

Use `senketsu.ConfigDuration` for a duration **string** in a typed configuration.
For example, `{"payment_timeout":"1m30s"}` sets a timeout of 90 seconds:

```blood
@derive(std.Json, Eq)
pub struct Checkout {
    pub payment_timeout: senketsu.ConfigDuration,
}

let checkout = std.json.decode<Checkout>(r#"{"payment_timeout":"1m30s"}"#)?
let timeout = checkout.payment_timeout.to_duration()?
```

`senketsu.config_duration("1.5h")?` parses unquoted text. Each term needs
unsigned ASCII digits, an optional decimal point followed by digits, then a
unit: `ns`, `us`, `µs` (U+00B5), `ms`, `s`, `m` or `h`. Terms can repeat in any
order without separators. `0s`, `250ms` and `2m3.5s` work; `0`, `.5s`, `1.s`,
`-1s`, `1h 30m`, `1d` and `1μs` (Greek mu) do not. A bad term or overflow
fails with `std.Malformed` at a byte offset. A required JSON field cannot be
absent, `null`, a number or a `{secs,nanos}` object. Use `Option<senketsu.ConfigDuration>`
for an optional field.

## Precision and limits

* Parsing keeps the first 24 fractional digits and truncates **each term**
  to nanoseconds before addition. `0.9ns0.9ns` is zero. The parser carries
  whole-digit products into seconds as it reads them and scales fractional
  digits from right to left, without floats or a wide intermediate product.
* Standalone parsing and JSON decoding accept through
  `18446744073709551615.999999999s`, the Rust SDK's maximum. Use `as_secs()`
  and `subsec_nanos()` to read the `u64` seconds and `u32` remainder.
  `ConfigDuration.new(secs, nanos)?` normalizes carry or fails with
  `std.Overflow`. `from_secs`, `from_millis`, `from_micros` and `from_nanos`
  take `u64` counts. Zero is the `std.Default` value. Copying, comparison
  and hashing retain nanosecond precision.
* The **shared configuration schema** has the smaller limit
  `2562047h47m16.854775807s` (signed 64-bit nanoseconds). `fits_schema()`
  checks it. With [manual layer validators](CONFIG.md), check this on each
  supplied duration in the patch and on the final value. `to_duration()?`
  returns Blood's `std.time.Duration` without saturation; larger values fail
  with `std.Overflow`. `ConfigDuration.from_duration(span)?` rejects negative
  spans with the same error.
* JSON encoding writes a string in **whole microseconds**, as in Encore.rs.
  `1.5s` becomes `"1500000us"`; `1001ns` becomes `"1us"` and `7ns` becomes
  `"0us"`. Only whole microseconds round-trip exactly. Do not use serialized
  JSON to compare nanosecond-resolution snapshots.

The [configuration guide](https://encore.dev/docs/rs/develop/config#durations)
and [runtime reference](https://encore.dev/docs/rs/runtime/config#duration)
describe the API. The [v2.0.6 parser and tests](https://github.com/encoredev/encore/blob/31b2a0f/sdk/rs/encore/src/config.rs#L374-L536)
match [nightly](https://github.com/encoredev/encore/blob/60eb09d/sdk/rs/encore/src/config.rs#L374-L536);
the [schema validator](https://github.com/encoredev/encore/blob/31b2a0f/crates/encore_appconfig/src/validate.rs#L573-L631)
and its [boundary cases](https://github.com/encoredev/encore/blob/60eb09d/crates/encore_appconfig/src/validate.rs#L1259-L1291)
define the shared limit. See the [proof inventory](../verification/configduration.md).
