# Live settings in a service and its worker

This is a standalone application package in the Blood workspace. Its
`configs` service owns `settings` and the `ApiKey` secret; `flags` is shared.
The main serves HTTP and publishes orders. The `fulfillment` binary handles
them on the embedded NSQ broker. No cloud account, database or external
broker is needed.

From the repository root on Linux with Blood 0.0.25 on `PATH`:

```text
blood cli/bootstrap.blood
.senketsu/bin/senketsu discover examples/configs --locations
cd examples/configs
../../.senketsu/bin/senketsu config show settings
../../.senketsu/bin/senketsu config validate
../../.senketsu/bin/senketsu secret set configs.ApiKey
../../.senketsu/bin/senketsu run -p 0 --observe
```

Use a disposable local value at the prompt. You can omit `secret set` to
observe the missing-key case. Leave that terminal attached. Substitute the
printed App URL for `APP` in the following requests from a second terminal:

```text
curl APP/configs/settings
curl APP/configs/settings/changed
curl APP/configs/flags
```

Expect `hello`, `max_items: 30`, tags `a` and `b`, a 90-second timeout,
feature enabled at level 1, a null motto and a null changed greeting.
`new_checkout` is true. **The example never returns a credential.** The
server checks its presence locally; the installed acceptance driver compares
disposable generations inside the application.

From `examples/configs`:

```text
../../.senketsu/bin/senketsu config set settings greeting hi
../../.senketsu/bin/senketsu config set settings max_items 41
../../.senketsu/bin/senketsu config set flags new_checkout false
../../.senketsu/bin/senketsu status --json
```

Once both readers have observed the changes, `GET /configs/settings/changed`
reports `hi` and `curl -X POST APP/configs/orders/40` returns an order ID.
The worker prints that same ID with limit 41, `accepted=true` and
`checkout=false`. A main callback is **not** a barrier for the worker.

`config set settings max_items 501` refuses the edit. To see a broken
on-disk value instead, change `max_items` to 501 by hand in
`configs/settings.user.config.toml`. `config show settings` reports the
file and position and exits nonzero. Both processes keep their prior good
settings. Updating the independent flag still works. Repair the limit to
41; compare PIDs and revisions with `status --json`.

```text
../../.senketsu/bin/senketsu config unset settings greeting
../../.senketsu/bin/senketsu config unset settings max_items
../../.senketsu/bin/senketsu config unset flags new_checkout
../../.senketsu/bin/senketsu test -s configs
../../.senketsu/bin/senketsu run stop
../../.senketsu/bin/senketsu secret unset configs.ApiKey
../../.senketsu/bin/senketsu daemon stop
```

Skip `secret unset` if no credential was saved. `unset` removes the path in
the selected layer, not the lower-layer value. The [SDK guide](../../sdk/config/README.md)
explains the compiler graph and the three views of a value.

For repeatable checks from the repository root, bootstrap the CLI above,
then run each mode separately. They copy a disposable checkout and use
local processes, real HTTP, temporary settings and synthetic credentials:

```text
blood --frozen build --dev namedcheck.main -o .senketsu/bin/namedcheck
.senketsu/bin/namedcheck config-graph
.senketsu/bin/namedcheck config-cli
.senketsu/bin/namedcheck config-live
.senketsu/bin/namedcheck config-cold
.senketsu/bin/namedcheck config-once
```
