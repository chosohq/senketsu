# Settings and secrets

Use synthetic environment entries and in-memory file snapshots. The caller owns the
directory and serializes reload; no assertion about synchronizing files or processes,
or how a caller handles an explicitly exposed secret.

| Rule | Source | Contract |
| --- | --- | --- |
| settings-secret-name | sdk/storage/settings.blood:43 | Invalid service and secret identifiers cannot select environment entries. |
| settings-secret-scope | sdk/storage/settings.blood:52 | Private, shared and global keys remain distinct; lookups never fall back across scopes. |
| settings-secret-required | sdk/storage/settings.blood:85 | Missing required secrets fail except in explicitly local or test mode. |
| settings-secret-optional | sdk/storage/settings.blood:70 | Optional lookups distinguish unset from empty and reread current values. |
| settings-secret-encoding | sdk/storage/settings.blood:62 | Invalid encoding is not treated as absence or an empty secret. |
| settings-secret-redaction | sdk/storage/settings.blood:67 | Interpolated secret values never expose their contents. |
| settings-file | sdk/storage/settings.blood:113 | Required typed files must read, decode and pass validation; invalid snapshots are not returned. |
| settings-layer-path | sdk/storage/config.blood:25 | Layer names and environment selection cannot escape their configured directory. |
| settings-overrides | sdk/storage/config.blood:32 | User overrides are local only; deployed overrides are refused in local and test modes. |
| settings-precedence | sdk/storage/config.blood:42 | Base, kind, named environment and allowed override apply in order; only missing optional files are skipped. |
| settings-layer-limit | sdk/storage/config.blood:131 | Linked, nonregular, oversized and malformed layers cannot be treated as missing. |
| settings-layer-validation | sdk/storage/config.blood:108 | Each layer must be a valid typed object even if a later override would mask it. |
| settings-merge | sdk/storage/config.blood:64 | Objects merge recursively, arrays and scalars replace, null deletes, duplicate or excess object members fail. |
| settings-final-validation | sdk/storage/config.blood:144 | The fully merged snapshot must decode and satisfy cross-field validation. |
| settings-reload | sdk/storage/config.blood:166 | Failed or equivalent reloads preserve the last valid snapshot; subsequent valid changes commit without altering owned copies. |
