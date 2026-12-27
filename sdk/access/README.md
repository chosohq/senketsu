# Private administrative HTTP routes

`AdminRouter` is an **opt-in** Blood `http.App` for a dedicated private listener. It does not wrap the public gateway or change the storefront, peer API, CLI, dashboard or `/dev` endpoints. Do not forward public traffic here. This is local, service-scoped bearer authorization, not enterprise SSO, identity federation, workload identity, or an audit storage service.

## Try it offline

The [example](../../examples/access/main.blood) controls an in-memory queue flag. A `viewer` can `GET /admin/queue`; an `operator` can also `POST /admin/queue` with `{"paused":true}` or `{"paused":false}`. A restart resets this example's state. The server always binds loopback, regardless of `SENKETSU_BIND_ALL` and `SENKETSU_DEV`. Only the standard `Server` probes `/healthz` and `/readyz` are unauthenticated.

Install the repository's Blood and OpenSSL prerequisites. On Linux with user and network namespaces enabled, `util-linux`, `iproute2`, `openssl`, `curl` and `jq`:

```sh
bin/senketsu setup
BLOOD_TOOLCHAIN=local BLOOD_NO_VERDICT_CACHE=1 \
  "${XDG_DATA_HOME:-$HOME/.local/share}/senketsu/blood-0.0.25/blood" --frozen test sdk/access/access_tests.blood
bash tests/access.sh
```

Use `blood` on `PATH` instead if installed there. After setup the [HTTP test](../../tests/access.sh) builds `access.main` offline in a fresh loopback-only network namespace. It generates disposable synthetic keys, checks authorization against real state changes, rotates the operator key, and checks outputs for leaks. It does not use cloud services. To inspect the private catalog without credentials, run `SENKETSU_ENTRY=access.main bin/senketsu plan`.

## Wire a service

1. Declare private `Route`s on one catalog service. `Catalog.admin_policy(service, rules, principals)` validates the catalog and accepts at most 256 `AdminRule`s. A rule maps one exact method and literal `/admin/…` path to a unique action and up to 64 allowed roles. Path segments, actions, actors and roles use the SDK's lowercase service-name syntax. No patterns, prefixes, role inheritance, implicit `HEAD` or fallback to another app. Missing routes get 404; empty role lists grant nobody access.
2. Each of up to 64 `AdminPrincipal`s names one actor, one role, one current secret and optionally a `RetiringSecret`. Declare **each** secret and a matching `ResourceUse` for `read` on the same service. Names select `Secret.value()` in private service scope, never shared/global fallbacks. Missing, malformed or reused keys, duplicate actors, invalid routes and invalid rotation windows reject the policy before serving. Empty principal lists cannot authenticate.
3. Supply `OpenSsl`, an `AdminAudit`, and an `AdminApplication`, then provide `AdminRouter(move policy)` to `Server.listen` on loopback. The router requires one `Authorization: Bearer …` header and uses the SDK's OpenSSL `secure_equal` boundary. Missing, duplicate, unknown and expired credentials get 401. Wrong roles get 403. This non-browser API rejects `Origin`, `Sec-Fetch-Site` and Senketsu request-context headers. The application receives only the verified `AdminActor`, action and request body; it must still validate inputs and enforce any object-level policy.

## Rotation

Use independent, randomly generated 32-byte values encoded as 64 lowercase hex characters, not passwords. In the example the active environment variables are `SENKETSU_SECRET_SERVICE_OPERATIONS__Reader` and `SENKETSU_SECRET_SERVICE_OPERATIONS__Operator`. Keep tokens out of source, command-line arguments, URLs and logs.

To rotate, restart with the new operator value in `…__Operator`, the previous value in `SENKETSU_SECRET_SERVICE_OPERATIONS__OldOperator`, and `SENKETSU_ADMIN_PREVIOUS_UNTIL` set to an absolute Unix **seconds** deadline within the next 24 hours. The previous key authenticates as the same actor and role only before that deadline, checked on each request against the host wall clock. Switch clients during the overlap. Remove both previous-key settings before the next restart; stale deadlines reject startup. To revoke without overlap, replace the active value and restart without the previous settings. The SDK does not distribute secrets, monitor clocks or coordinate replicas.

## Audit boundary

`AdminAudit.JsonLines` writes an unsampled JSON decision to stdout **before** dispatch. A failed write returns 503 without calling the application. `at_ms`, `service`, `method`, `action`, `actor`, `role`, `retiring` and `decision` are the entire record. Use non-sensitive labels. Unknown actions and unauthenticated actors are blank. Paths, query strings, caller-supplied identity, bodies, secret names, tokens and digests are not copied. `allow` means authorization succeeded, not that a mutation committed. HTTP parser rejections and probes occur outside this router.

Protect and bound the sink: stdout can block and is neither durable nor tamper-resistant. Bearer tokens are replayable. The loopback fixture has no TLS or multi-host trust boundary; keep it isolated with synthetic data. A real deployment would additionally need an authenticated private transport, rate limits, independent operational review, durable audit retention and application-specific authorization.
