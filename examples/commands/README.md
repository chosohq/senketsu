# Checking a local application

This app has one explicitly declared gateway, `api`, with a native HTTP
binary. From the repository root with Blood 0.0.25, curl and a Linux host:

```sh
blood cli/bootstrap.blood
cd examples/commands
../../.senketsu/bin/senketsu check --timeout 180
../../.senketsu/bin/senketsu check 'curl /health; curl /status/400 --no-fail'
printf '%s\n' 'curl /slow --max-time 0.1' 'curl /health' | ../../.senketsu/bin/senketsu check
../../.senketsu/bin/senketsu daemon stop
```

The last check deliberately fails one command. It prints two numbered
results on stdout, including the curl timeout (28) and a successful second
request. Progress, service output and the 1/2 summary go to stderr. Launch
or transfer failure gives status 1, invalid input 2, interrupt 130, success 0.

The CLI accepts the **v2.0.6** script grammar: `curl /path [args...]`,
one line at a time or separated by `;` outside quotes. It skips blank and
comment lines and never invokes a shell to evaluate the script. A leading
UTF-8 BOM is accepted. `--next` and `-:` cannot start a second transfer.
The daemon runs the real curl with null stdin, the caller's environment
over root dotenv, and its own working directory. Curl options are powerful:
only use trusted specs, particularly for file, connection and proxy options.
A status of 400 or higher fails by default and keeps the body on modern
curl. Explicit failure options win.

One monotonic readiness timeout (default 60 seconds, including a supplied
zero) covers launch and startup, not subsequent transfers. Use curl's
`--max-time` for those. An app without a gateway fails at the bounded
readiness deadline, even for a bare check. A service named `api` does not
become a gateway by name. The newer `service://`, `gateway://`, `--service`
and `--gateway` Check dialect and its gateway-free success are not mixed
into this stable command.

`[run] default-services = "none()"` in `.senketsu/settings.toml` under
the app starts nothing eagerly; an HTTP request can still start the
gateway. The Check selector also understands names, groups, aliases,
dependency operators, globs, `has`, `kind`, `lang` and set operators.
Native services use `lang(blood)`. `run -s` retains its own command
grammar. Only declared native binaries are routed here.

From the checkout root, `blood --frozen run --dev namedcheck.main -- app-check`
and `blood --frozen run --dev namedcheck.main -- app-exec` run the
installed command scenarios in disposable checkouts. The latter requires
util-linux `script` for the PTY check.
