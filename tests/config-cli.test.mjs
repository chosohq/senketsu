import { afterAll, beforeAll, beforeEach, expect, test } from "bun:test"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs"
import { homedir } from "node:os"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

const directory = mkdtempSync("tests/.config-cli-")
const root = join(directory, "app")
const orders = join(root, "src/orders")
const base = join(orders, "checkout.config.toml")
const plan = join(directory, "plan.json")
const schema = {type:"object", required:["count"], additionalProperties:false, properties:{
  count:{type:"integer", minimum:1, maximum:500},
  label:{type:"string"},
  nested:{type:"object", additionalProperties:false, properties:{flag:{type:"boolean"}, code:{type:"string"}}},
  items:{type:"array", items:{type:"integer"}},
  rows:{type:"array", items:{type:"object", required:["id"], properties:{id:{type:"integer"}}}},
}}
const checkout = {kind:"config", service:"orders", name:"checkout", config_schema:JSON.stringify(schema)}
const app = {app:"shop", services:[{name:"orders"}, {name:"billing"}], resources:[
  checkout, {...checkout, service:"billing"},
  {...checkout, service:"", name:"flags", config_scope:"global"},
  {...checkout, service:"", name:"common", config_scope:"shared"},
  {kind:"config", name:"legacy", service:"orders"},
  {kind:"secret", service:"orders", name:"Token"},
]}
const installed = join(process.env.XDG_DATA_HOME ?? join(homedir(), ".local/share"), "senketsu/blood-0.0.25/blood")
const command = ["bin/config", existsSync(installed) ? installed : "blood", plan, directory]
const env = {PATH:process.env.PATH, HOME:homedir(), BLOOD_TOOLCHAIN:"local", SENKETSU_SECRET_SERVICE_ORDERS__Token:"never-print-me"}
const read = path => readFileSync(path, "utf8")
const write = (path, text) => writeFileSync(path, text)
function run(args, status = 0, extra = {}) {
  const result = spawnSync(args[0], args.slice(1), {env:{...env, ...extra}, encoding:"utf8", timeout:90000})
  expect([result.status, result.status === status ? "" : result.stderr + result.stdout]).toEqual([status, ""])
  expect(result.stderr + result.stdout).not.toContain("never-print-me")
  return result.stdout
}
const cli = (args, status) => run([process.execPath, "--no-env-file", "--no-install", "bin/config.mjs",
  join(directory, "config"), plan, ...args, "--settings", root], status)
const json = (args, status) => JSON.parse(cli([...args, "--json"], status))
const show = (...args) => json(["show", "orders.checkout", ...args])
let cache

beforeAll(() => {
  mkdirSync(root)
  write(plan, JSON.stringify(app))
  run([...command, "ls", "--settings", root, "--json"])
}, 120000)
beforeEach(() => {
  rmSync(root, {recursive:true})
  mkdirSync(orders, {recursive:true})
  mkdirSync(join(root, "billing"))
  write(join(root, "senketsu.app.json"), JSON.stringify({app:"shop", services:[{name:"orders", root:"src/orders"}]}))
  write(join(root, "billing/senketsu.service.json"), '{"name":"billing"}')
  write(join(root, ".gitignore"), "*.user.config.*\n")
  write(join(root, "secrets.user.toml"), '[orders]\nToken = "never-print-me"\n')
  write(base, '# keep this\ncount = 5 # limit\nlabel = "ok"\n[nested]\nflag = true\n')
  write(join(root, "flags.config.json"), '{\n "count" : 7,\n "nested": {"code": "ok"}\n}\n')
})
afterAll(() => {
  if (cache) rmSync(cache, {recursive:true, force:true})
  rmSync(directory, {recursive:true, force:true})
})

test("list reports local resolution by owner; schema lookup is scoped and independent of values", () => {
  const {configs} = json(["ls"])
  expect(configs.map(({config, valid}) => [config.service, config.name, config.scope, valid])).toEqual([
    ["billing", "checkout", "service", false], ["", "common", "shared", false],
    ["", "flags", "global", true], ["orders", "checkout", "service", true],
  ])
  expect(cli(["list"])).toContain("billing.checkout\tservice\tINVALID")
  cli(["show", "checkout"], 1)
  cli(["schema", "orders.legacy"], 1)
  expect(JSON.parse(cli(["schema", "billing.checkout"]))).toEqual(schema)
  const url = cli(["schema", "orders.checkout", "--url"]).trim()
  const path = fileURLToPath(url)
  expect(path).toStartWith(process.cwd() + "/.senketsu/schemas/")
  cache = dirname(path)
  expect(JSON.parse(read(path))).toEqual(schema)
})

test("the same field resolves through all four layers and falls back after each unset", () => {
  for (const [value, layer] of [["10", ["--base"]], ["20", ["--env-type", "local"]], ["30", ["--env", "local"]], ["40", []]]) {
    cli(["set", "orders.checkout", "count", value, ...layer])
  }
  expect(read(base)).toContain("# keep this\ncount = 10 # limit")
  const user = join(orders, "checkout.user.config.toml")
  expect(statSync(user).mode & 0o777).toBe(0o600)
  expect(show().value.count).toBe(40)
  expect(show("--no-user").value.count).toBe(30)
  expect(show("--env", "elsewhere", "--no-user").value.count).toBe(20)
  expect(show("--env-type", "production").value.count).toBe(10)
  expect(show("--env-type", "production", "--user").value.count).toBe(40)
  for (const [expected, layer] of [[30, ["--user"]], [20, ["--env", "local"]], [10, ["--env-type", "local"]]]) {
    cli(["unset", "orders.checkout", "count", ...layer])
    expect(show().value.count).toBe(expected)
  }
  cli(["unset", "orders.checkout", "label", "--base"])
  expect(show().defaulted).toContain("label")
  cli(["unset", "orders.checkout", "label", "--env", "absent"])
  expect(existsSync(join(orders, "checkout.@absent.config.toml"))).toBe(false)
})

test("an edit takes the config lock, not the shared checkout lock held by a live app", () => {
  run(["flock", "-s", ".", ...command, "set", "orders.checkout", "count", "34", "--settings", root])
  expect(show().value.count).toBe(34)
}, 120000)

test("show identifies winning lines, including equal overrides, null deletions and nested merge patch", () => {
  write(join(orders, "checkout.preview.config.json"), '{\n  "count": 5,\n "nested": {\n   "code":"from-preview"\n }\n}')
  write(join(orders, "checkout.@us.config.toml"), '\n[nested]\nflag = false\n')
  write(join(orders, "checkout.user.config.json"), '{"label":null}')
  const args = ["--env-type", "preview", "--env", "us", "--user"]
  const value = show(...args)
  expect(value.value).toEqual({count:5, nested:{flag:false, code:"from-preview"}})
  expect(value.origins.map(({pointer, layer, line}) => [pointer, value.layers[layer].file.split("/").pop(), line])).toEqual([
    ["/count", "checkout.preview.config.json", 2],
    ["/nested/flag", "checkout.@us.config.toml", 3],
    ["/nested/code", "checkout.preview.config.json", 4],
  ])
  expect(cli(["show", "orders.checkout", ...args])).toContain("checkout.@us.config.toml:3:")
})

test("broad validation checks types and named overlays; focused checks and file recovery are independent", () => {
  const overlay = join(orders, "checkout.@eu.config.toml")
  const user = join(orders, "checkout.user.config.json")
  write(overlay, "count = -1")
  write(user, '{"count":"never-print-me"}')
  const args = ["validate", "orders.checkout"]
  const all = json(args, 1)
  expect(all.valid).toBe(false)
  expect(all.checked).toEqual(["local", "test", "development", "preview", "production", "@eu"])
  expect(all.diagnostics.map(d => d.environments)).toEqual([["local"], ["@eu"]])
  expect(json([...args, "--env-type", "test"]).valid).toBe(true)
  expect(json([...args, "--no-user"]).valid).toBe(true)
  expect(json([...args, "--env-type", "preview", "--env", "eu"], 1).valid).toBe(false)
  expect(json(["show", "orders.checkout"], 1).value).toBeNull()
  cli(["set", "orders.checkout", "count", "6", "--env", "eu"])
  cli(["unset", "orders.checkout", "count"])
  expect(json(["check", "orders.checkout"]).valid).toBe(true)
  write(join(orders, "checkout.config.json"), '{"count":3}')
  expect(json(args, 1).diagnostics[0].message).toContain("multiple files")
  cli(["set", "orders.checkout", "count", "2", "--base"], 1)
})

test("standalone files bypass settings layers and distinguish full from partial validation", () => {
  for (const [ext, value, bad] of [["toml", 'label = "ok"', 'count = "no"'], ["json", '{"label":"ok"}', '{"count":"no"}']]) {
    const path = join(directory, `partial.${ext}`)
    write(path, value)
    const args = ["validate", "orders.checkout", "--value-file", path]
    expect(json(args, 1).valid).toBe(false)
    expect(json([...args, "--layer"]).valid).toBe(true)
    cli([...args, "flags"], 1)
    cli([...args, "--no-user"], 1)
    write(path, bad)
    expect(json([...args, "--layer"], 1).valid).toBe(false)
  }
  cli(["validate", "--layer"], 1)
})

test("edits preserve unrelated content and reject invalid values before writes in both formats", () => {
  for (const [key, path] of [["orders.checkout", base], ["flags", join(root, "flags.config.json")]]) {
    const original = read(path)
    for (const [field, value] of [["count", "501"], ["label", "123"], ["missing", "1"], ["nested.bad", "1"], ["$schema", "no"]]) {
      cli(["set", key, field, value, "--base"], 1)
      expect(read(path)).toBe(original)
    }
    cli(["set", key, "label", "123", "--string", "--base"])
    cli(["set", key, "nested.code", "ABC", "--base"])
    cli(["set", key, "items", "[1,2]", "--base"])
    cli(["set", key, "items[1]", "7", "--base"])
    cli(["set", key, "items[2]", "9", "--base"])
    cli(["unset", key, "/items/0", "--base"])
    const got = json(["show", key]).value
    expect(got.label).toBe("123")
    expect(got.nested.code).toBe("ABC")
    expect(got.items).toEqual([7, 9])
    expect(read(path)).toContain(key === "flags" ? '"count" : 7' : "count = 5 # limit")
    cli(["unset", key, "nested.code", "--base"])
    expect(json(["show", key]).value.nested?.code).toBeUndefined()
  }
})

test("secret bindings reject file values without printing them; JSON numbers and shell text survive edits", () => {
  const path = join(root, "common.config.json")
  const custom = {type:"object", properties:{
    amount:{type:"integer"}, handle:{"x-encore-secret":"SharedToken"}, note:{type:"string"},
  }}
  const resources = app.resources.map(x => x.name === "common" ? {...x, config_schema:JSON.stringify(custom)} : x)
  resources.push({kind:"secret", name:"SharedToken", service:"", secret_scope:"shared"})
  write(plan, JSON.stringify({...app, resources}))
  try {
    write(path, '{"amount":9007199254740993,"handle":"never-print-me"}')
    expect(json(["show", "common"], 1).value).toBeNull()
    cli(["unset", "common", "handle", "--base"])
    cli(["set", "common", "handle", "never-print-me", "--base"], 1)
    const input = `$(touch ${root}/bad); \`echo hi\` "$HOME" \n`
    cli(["set", "common", "note", input])
    expect(existsSync(join(root, "bad"))).toBe(false)
    expect(JSON.parse(read(join(root, "common.user.config.json"))).note).toBe(input)
    expect(cli(["show", "common", "--json"])).toContain('"amount":9007199254740993')
    expect(json(["show", "common"]).defaulted).not.toContain("handle")
  } finally {
    write(plan, JSON.stringify(app))
  }
})

test("TOML arrays of tables preserve their neighbours across append, replacement and removal", () => {
  write(base, "count = 5\n[[rows]]\nid = 1\n[[rows]] # keep\nid = 2\n[nested]\nflag = true\n")
  const set = (key, value) => cli(["set", "orders.checkout", key, value, "--base"])
  set("rows[0].id", "3")
  set("rows[1]", '{"id":4}')
  set("rows[2]", '{"id":5}')
  expect(show().value.rows).toEqual([{id:3}, {id:4}, {id:5}])
  expect(read(base)).toContain("[[rows]] # keep")
  cli(["unset", "orders.checkout", "rows[0]", "--base"])
  expect(show().value.rows).toEqual([{id:4}, {id:5}])
  expect(read(base)).toContain("[nested]\nflag = true")
})

test("link checks are read-only; selected links update stale metadata without changing values", () => {
  const flags = join(root, "flags.config.json")
  write(flags, '{"$schema":"file:///old", "count":7}')
  write(base, `#:schema file:///old\n${read(base)}`)
  const before = [read(base), read(flags)]
  const changes = cli(["link", "--check"], 1)
  expect(changes).toContain("checkout.config.toml")
  expect(changes).toContain("flags.config.json")
  expect([read(base), read(flags)]).toEqual(before)
  cli(["link", "flags"])
  expect(read(base)).toBe(before[0])
  expect(JSON.parse(read(flags)).$schema).toBe(cli(["schema", "flags", "--url"]).trim())
  const pending = cli(["link", "--check"], 1)
  expect(pending).not.toContain("flags.config.json")
  cli(["link", "orders.checkout"])
  expect(read(base)).toStartWith("#:schema file:///")
  expect(show().value.count).toBe(5)
  expect(cli(["link", "--check"])).toContain("No change")
})

test("no preview, out-of-checkout inputs, symlinks, duplicate keys, unignored writes or unsafe selectors", () => {
  run([...command, "list", "--settings", root], 1, {SENKETSU_PREVIEW_HOST:"preview"})
  run([process.execPath, "bin/config.mjs", join(directory,"config"), plan, "list"], 1)
  cli(["validate", "flags", "--value-file", "/tmp/input.json"], 1)
  for (const args of [["--env", "../bad"], ["--env-type", "live"], ["--env", "name", "--user"], ["--base", "--base"]]) {
    cli(["set", "flags", "count", "4", ...args], 1)
  }
  write(join(root, ".gitignore"), "!*.user.config.*\n")
  cli(["set", "flags", "count", "4"], 1)
  const archive = join(root, "secret.config.json")
  write(archive, '{"count":3,"count":4}')
  expect(json(["validate", "flags", "--value-file", archive], 1).valid).toBe(false)
  rmSync(base)
  symlinkSync(archive, base)
  cli(["set", "orders.checkout", "count", "4", "--base"], 1)
  cli(["show", "orders.checkout"], 1)
  expect(read(archive)).toBe('{"count":3,"count":4}')
  rmSync(orders, {recursive:true})
  symlinkSync(root, orders)
  cli(["set", "orders.checkout", "count", "4", "--base"], 1)
})
