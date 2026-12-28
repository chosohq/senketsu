# Typed config schemas

The declaration's Blood type describes the file. Use `std.Json` for the native
codec and `senketsu.ConfigType` for the config wire format. No separate patch
type, schema file or runtime source parser is needed.

```blood
@derive(std.Json, senketsu.ConfigType)
pub struct Promo {
    @senketsu.ConfigType(min_len: 2, max_len: 8, pattern: r"^[A-Z0-9]+$")
    pub code: str,
    @senketsu.ConfigType(min: 1, max: 100)
    pub discount: u8,
}

@derive(std.Json, senketsu.ConfigType)
@senketsu.ConfigType(rename_all: "camelCase")
pub struct Checkout {
    /// Maximum number of items per order.
    @senketsu.ConfigType(min: 1, max: 500)
    pub max_items: u32 = 50,
    pub promo: Option<Promo>,
    pub timeout: senketsu.ConfigDuration,
    @senketsu.ConfigType(secret: "StripeKey")
    pub api_key: senketsu.ConfigSecret,
}
```

`senketsu.config_schema<Checkout>()` returns Draft 2020-12 JSON Schema. The
matching input might be:

```json
{"timeout":"1m30s","maxItems":100,"promo":{"code":"SHOP26","discount":10}}
```

Declare `StripeKey` separately with the same scope; never put `apiKey` or a
credential into config. Schema inspection exposes secret **names**, never the
values or the contents of field initializers. A `ConfigSecret` refers to a
required declaration. `ConfigOptionalSecret` is a handle that can have no
value; `Option<ConfigSecret>` is absent when its secret is unavailable. An
absent optional parent stays absent. Lists, maps, enum variants and recursive
subtrees cannot hold secret fields, including indirectly through another type.

## Writing the type

* Use `bool`, `i8` through `i64`, `u8` through `u64`, `f32`, `f64`, and
  owned `str` (including file paths). `senketsu.ConfigChar` checks for one
  Unicode scalar. `senketsu.ConfigDuration` reads units `ns`, `us`, `µs`,
  `ms`, `s`, `m`, `h` and compounds like `1h30m`. Config caps the result at
  9,223,372,036,854,775,807 nanoseconds.
* Use `Option<T>`, `Vec<T>`, `Map<str, T>`, `senketsu.ConfigBox<T>`,
  `senketsu.ConfigSet<T>` (unique, in input order), and `std.json.Value`
  or `Map<str, std.json.Value>` for free-form JSON. Blood's `std.Set` and
  `std.Box` do not supply the `std.Json` codecs; the config wrappers do.
* The root must be a concrete record or enum. Plain nested records need
  `std.Json`; derive `ConfigType` on types using its attributes. Generic
  records instantiated as fields are specialized in the enclosing schema.
  Recursive records use references, not an unrolled copy of each level.
  Use named fields instead of tuples, `Vec` instead of fixed arrays and owned
  values instead of views. Unsupported shapes are refused during derivation.
* Use `= value` or `= function()` for defaults. Missing `Option` fields
  normally decode to `.None`. A required field is one without a default that
  is neither an option nor a secret. Defaults come from native decoding,
  not from materializing them in the schema. `@senketsu.ConfigType(skip)`
  omits a field with a default or optional type, or an enum variant.
* Put wire options on `@senketsu.ConfigType(...)`, **not** on `@std.Json`.
  The deriver sees its own attributes, not those belonging to another trait.
  The conversion targets ordinary `std.Json` field and variant names. Custom
  JSON codecs or separate JSON renaming, tagging or flattening annotations
  on application types are not part of this contract.

## Field and variant options

| Option | Meaning |
| --- | --- |
| `min: 1, max: 500` | Inclusive numeric bounds. Use `min_value: "-1.5"` or `max_value: "18446744073709551615"` for a decimal or an integer outside the attribute's signed 64-bit range. |
| `min_len: 2, max_len: 8, pattern: r"^[A-Z]+$"` | Unicode scalar count and a Blood `regex` search. Anchor for a whole-string match. Backreferences and lookaround are not supported. |
| `min_items: 1, max_items: 4, unique` | List length and optional duplicate rejection. Sets always reject duplicates. |
| `rename: "name"` | Override one property or variant name. |
| `rename_all: "camelCase"` | Rename a record's properties or an enum's variants. On an individual variant, rename that variant's fields. |
| `rename_all_fields: "camelCase"` | Apply a common rule to an enum's named payload fields. |
| `flatten` | Inline a nonoptional record. The resulting keys must be unique. |
| `transparent` | On a single-field record, read the field's value directly. |
| `tag: "kind"` | Internally tagged enum; payloads must be records. |
| `tag: "t", content: "c"` | Adjacently tagged enum; a payload uses the `c` property. |
| `description: "..."` | Supply a description explicitly, including for nested declarations where Blood does not reflect a doc comment. Otherwise reflected `///` comments become descriptions. |

Naming rules are `lowercase`, `UPPERCASE`, `PascalCase`, `camelCase`,
`snake_case`, `SCREAMING_SNAKE_CASE`, `kebab-case` and `SCREAMING-KEBAB-CASE`.
Without `tag`, unit variants are strings and payload variants are one-key
objects: `"Off"`, `{"Percent":10}`, `{"Users":{"ids":["a"]}}`. Payloads are
named fields or a single positional value. Untagged unions are unsupported.

## Validation boundary

The loader checks syntax, size and key uniqueness before calling
`config_transform(schema, text, partial)`. Its schema must come from
`config_schema<T>()`; this is not a general JSON Schema interpreter. Keep
the `x-` annotations and references intact. Partial validation permits
omissions and deletion with `null`, but checks array elements in full because
arrays replace rather than merge. It returns the original patch unchanged.
Full validation checks required fields, rejects unknown properties, validates
numeric widths without coercing `1.0` into an integer, and returns native
JSON for `std.json.decode<T>`. Never persist that normalized representation
as an overlay. The typed reader also binds secret handles to their owner;
the reverse conversion for typed test overrides strips those handles.
Diagnostics identify declared paths or static error categories, not raw
inputs or untrusted property names.

The behavior follows Encore's [Rust config guide](https://encore.dev/docs/rs/develop/config),
[runtime reference](https://encore.dev/docs/rs/runtime/config),
[type lowering](https://github.com/encoredev/encore/blob/31b2a0f/crates/encore_parser/src/rs/config.rs),
[validation](https://github.com/encoredev/encore/blob/31b2a0f/crates/encore_appconfig/src/validate.rs)
and [optional-secret update](https://github.com/encoredev/encore/blob/60eb09d/crates/encore_parser/src/rs/config.rs).
Secret names follow Senketsu's catalog identifier rules. See the
[scenarios](config_schema_tests.blood) and [proof boundaries](../verification/configschema.md).
