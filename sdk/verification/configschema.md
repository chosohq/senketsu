# Typed configuration schemas

These exact decision graphs call the production deriver, emitted documents, reference
walker, validation and bidirectional conversion, and decode real [scenario types](../storage/config_schema_tests.blood).
They enumerate the named field/attribute shapes, identifier rules, eight integer widths
at both limits and immediately outside them, floating-point classes, null/missing/wrong
types, finite Unicode and pattern examples, one nested record, collection and recursive
samples, enum branch shapes, and optional/required secret placements, owners and presence.
They assume a trusted compiler-generated schema, the loader's strict JSON and unique-key
check, and the framework's finite depth and file limits. They do not model compiler
correctness, arbitrary type graphs, all strings or regexes, arbitrary native initializers,
loader precedence, transport, or a secret provider.

| Rule | Source | Obligation |
| --- | --- | --- |
| configschema-types | sdk/storage/config_schema_derive.blood:25 | Lower supported owned fields; refuse forbidden or borrowed shapes at the declaring field. |
| configschema-attributes | sdk/storage/config_schema.blood:205 | Reject incompatible or impossible bounds, bad patterns and secret attributes on scalar fields before producing a document. |
| configschema-names | sdk/storage/config_schema.blood:154 | Apply the eight supported field and variant naming rules and refuse unknown rules. |
| configschema-closed | sdk/storage/config_schema_derive.blood:159 | Reject wire collisions, including flattened records, and omit skipped fields only when native omission is safe. |
| configschema-integers | sdk/storage/config_schema.blood:134 | Enforce inclusive signed and unsigned ranges without floating-point rounding or fractional and exponent notation. |
| configschema-floats | sdk/storage/config_schema.blood:188 | Reject nonfinite values and out-of-range f32 input while retaining finite f64 and inclusive decimal bounds. |
| configschema-strings | sdk/storage/config_schema_transform.blood:178 | Combine character count and regular expression constraints and count Unicode scalars rather than bytes. |
| configschema-durations | sdk/storage/config_schema_transform.blood:179 | Accept supported duration syntax only through the cross-SDK nanosecond ceiling. |
| configschema-collections | sdk/storage/config_schema_transform.blood:196 | Check list size, typed elements and set uniqueness, including unordered object members. |
| configschema-layers | sdk/storage/config_schema_transform.blood:38 | In a partial object permit omitted required members and deletion but validate array replacements as complete elements. |
| configschema-diagnostics | sdk/storage/config_schema_references.blood:79 | Reject unknown members, wrong values and malformed input without copying unknown keys or supplied values into errors. |
| configschema-defaults | sdk/storage/config_schema_derive.blood:182 | Preserve native literal and computed initializers and absent options; do not turn an explicit null into a nonnullable default. |
| configschema-recursive | sdk/storage/config_schema_transform.blood:234 | Follow recursive references for descendant validation without forbidding finite recursive records. |
| configschema-flatten | sdk/storage/config_schema_transform.blood:21 | Restore native paths for flattened renamed fields and invert them on typed overrides, retaining nested defaults. |
| configschema-wrappers | sdk/storage/config_schema_derive.blood:270 | Compose transparent wrappers with outer constraints and flattened records while retaining every native wrapper on decode. |
| configschema-external | sdk/storage/config_schema_transform.blood:92 | Decode and invert external unit, single-value and record variants only in their declared wire shapes. |
| configschema-internal | sdk/storage/config_schema_transform.blood:124 | Use a present internal tag to select exactly its fields, validate tagless partial overlays and require the tag in complete input. |
| configschema-adjacent | sdk/storage/config_schema_derive.blood:193 | Pair the adjacent tag with the correct content type and reject content for a unit variant. |
| configschema-placements | sdk/storage/config_schema_references.blood:23 | Permit secret references only at named, nonrecursive record fields, including through optional ancestors and references. |
| configschema-bindings | sdk/storage/config_schema_transform.blood:67 | Bind the owner and declared name only; preserve optional absence without manufacturing an absent parent. |
| configschema-secret-input | sdk/storage/config_schema_transform.blood:70 | Do not accept secret values from either file layers or full values, or put secret handles into typed override files. |
