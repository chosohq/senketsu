import { closeSync, constants, fstatSync, fsyncSync, lstatSync, openSync, readSync, realpathSync, renameSync, unlinkSync, writeFileSync } from "node:fs"
import { dirname, join, resolve } from "node:path"
import { select } from "./envset.mjs"

const [directory, catalog, action, option, compiler, targetName = ""] = process.argv.slice(2)
const slug = name => typeof name === "string" && name.length <= 63 && /^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$/.test(name)
const tag = name => name.toUpperCase().replaceAll("-", "_")
const secretKey = (service, name, scope) => scope ? `SENKETSU_SECRET_${tag(scope)}__${name}` :
  `SENKETSU_SECRET_SERVICE_${tag(service)}__${name}`
const envName = /^APP_[A-Z][A-Z0-9_]{0,58}$/
const limit = 65536

class Invalid extends Error {}
function fail(at, reason) {
  throw new Invalid(`${at}: ${reason}`)
}

export function read(path, at, max = limit) {
  let fd
  try {
    fd = openSync(path, constants.O_RDONLY | constants.O_NONBLOCK | constants.O_NOFOLLOW)
  } catch (error) {
    if (error.code === "ENOENT") return
    fail(at, "expected a readable regular file, not a symlink")
  }
  try {
    const file = fstatSync(fd)
    if (!file.isFile() || file.size > max) fail(at, "not a regular file or too large")
    if (at.endsWith(".user.toml") && (file.uid !== process.getuid() || (file.mode & 0o077) || file.nlink !== 1)) {
      fail(at, "expected a private file owned by this user (0600)")
    }
    const bytes = Buffer.alloc(file.size + 1)
    let n = 0
    while (n < bytes.length) {
      const count = readSync(fd, bytes, n, bytes.length - n, null)
      if (!count) break
      n += count
    }
    const contents = bytes.subarray(0, n)
    if (n !== file.size || contents.includes(0)) fail(at, "changed during read or contains NUL")
    return new TextDecoder("utf-8", {fatal:true}).decode(contents)
  } finally {
    closeSync(fd)
  }
}

export function services(root, plan) {
  const all = new Map()
  for (const {name} of plan.services) {
    if (!slug(name) || ["all", "shared"].includes(name) || all.has(name)) fail("catalog", "invalid service")
    all.set(name, {name, secrets:new Map(), values:new Map()})
  }
  if (!slug(plan.app) || !all.size) fail("catalog", "invalid application")
  const shared = {name:"shared", secrets:new Map(), values:new Map()}
  const privateKeys = new Set()
  for (const {service, kind, name, secret_scope:scope = "", required_in:selector} of plan.resources) {
    if (kind !== "secret") continue
    const owner = scope ? shared : all.get(service)
    if (!owner || !["", "shared", "global"].includes(scope) || (scope && service !== "") ||
        typeof name !== "string" || !/^[A-Za-z_][A-Za-z0-9_]{0,62}$/.test(name) ||
        owner.secrets.has(name) || (scope ? privateKeys.has(name) : shared.secrets.has(name)) ||
        (selector !== undefined && typeof selector !== "string")) {
      fail("catalog", "invalid secret declaration")
    }
    if (!scope) privateKeys.add(name)
    owner.secrets.set(name, {scope, selector, key:secretKey(service, name, scope)})
  }
  function declarations() {
    if (shared.secrets.size) all.set("shared", shared)
    return all
  }
  if (import.meta.main && action === "check") return declarations()
  const manifest = read(join(root, "senketsu.app.json"), "senketsu.app.json")
  if (manifest === undefined) return declarations()
  const doc = JSON.parse(manifest)
  if (doc.app !== plan.app) fail("senketsu.app.json", "wrong application")
  const folders = new Set()
  function assign(name, folder) {
    if (!all.has(name) || all.get(name).folder || typeof folder !== "string" ||
        !/^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+)*$/.test(folder)) fail("manifest", "invalid service mapping")
    for (const other of folders) {
      if (folder === other || folder.startsWith(other + "/") || other.startsWith(folder + "/")) {
        fail("manifest", "overlapping service directories")
      }
    }
    folders.add(folder)
    all.get(name).folder = folder
  }
  for (const {name, root:folder} of doc.services ?? []) assign(name, folder)
  if (folders.size !== all.size) {
    const files = new Bun.Glob("**/senketsu.service.json")
    for (const path of files.scanSync({cwd:root, followSymlinks:false})) {
      const component = JSON.parse(read(join(root, path), "senketsu.service.json"))
      assign(component.name, dirname(path))
    }
  }
  if (folders.size !== all.size) fail("manifest", "missing service directory")
  return declarations()
}

function secrets(text, all, file = "secrets.user.toml") {
  if (text === undefined) return
  let tables
  try {
    tables = Bun.TOML.parse(text)
  } catch {
    fail(file, "invalid TOML")
  }
  for (const [name, table] of Object.entries(tables)) {
    const service = all.get(name)
    if (!service || !table || typeof table !== "object" || Array.isArray(table)) fail(file, "invalid service table")
    for (const [key, value] of Object.entries(table)) {
      if (!service.secrets.has(key) || typeof value !== "string" || value.includes("\0")) {
        fail(file, "expected a declared service secret and string value")
      }
      service.values.set(key, value)
    }
  }
}

function listSecrets(all) {
  const entries = []
  const missing = action === "check" || option === "--missing"
  const selectors = [...all.values()].flatMap(({secrets}) =>
    [...secrets.values()].flatMap(({selector}) => selector === undefined ? [] : [selector]))
  const matches = select(compiler, selectors, action === "check" ? option : "local", action === "check" ? targetName : "local")
  if (matches.includes(null)) fail("catalog", "invalid required_in environment selector")
  let index = 0
  for (const {name:service, secrets, values} of all.values()) {
    for (const [name, {key, scope, selector}] of secrets) {
      const required = selector === undefined || matches[index++]
      const source = process.env[key] !== undefined ? "environment" :
        values.has(name) ? "file" : "missing"
      if (!missing || (required && source === "missing")) entries.push({service, name, source,
        ...(scope && {scope}), ...(selector !== undefined && {required_in:selector})})
    }
  }
  console.log(JSON.stringify(entries))
  if (missing && entries.length) process.exitCode = 1
}

function inputValue() {
  const bytes = Buffer.alloc(limit + 1)
  let n = 0
  while (n < bytes.length) {
    const count = readSync(0, bytes, n, bytes.length - n, null)
    if (!count) break
    n += count
  }
  const input = bytes.subarray(0, n)
  if (n > limit || input.includes(0)) fail("stdin", "expected at most 64 KiB of text without NUL")
  return new TextDecoder("utf-8", {fatal:true, ignoreBOM:true}).decode(input).replace(/\r?\n$/, "")
}

function setSecret(path, original, all) {
  const file = "secrets.user.toml"
  const [service, key] = option.includes(".") ? option.split(".") : ["shared", option]
  const target = all.get(service)
  if (!target?.secrets.has(key)) fail("set", "expected a declared service secret")
  const value = inputValue()
  const literal = JSON.stringify(value).replaceAll("\x7f", "\\u007f")
  const lines = original?.split(/\r?\n/) ?? []
  let table, insert, replaced = false
  for (let i = 0; i < lines.length; i++) {
    if (/^\s*(?:#|$)/.test(lines[i])) continue
    const header = lines[i].match(/^\s*\[([a-z][a-z0-9-]*)\]\s*(?:#.*)?$/)
    if (header) {
      table = header[1]
      if (table === service) insert = i + 1
      continue
    }
    const pair = lines[i].match(/^(\s*([A-Za-z_]\w*)\s*=\s*)(?:"(?:[^"\\]|\\.)*"|'[^']*')(\s*(?:#.*)?)$/)
    if (!table || !pair) fail(file, "automatic edits require simple service tables and one quoted string per line")
    if (table === service && pair[2] === key) {
      lines[i] = pair[1] + literal + pair[3]
      replaced = true
    }
  }
  if (!replaced) {
    const assignment = `${key} = ${literal}`
    if (insert === undefined) lines.push(`[${service}]`, assignment, "")
    else lines.splice(insert, 0, assignment)
  }
  const updated = lines.join(original?.includes("\r\n") ? "\r\n" : "\n")
  if (Buffer.byteLength(updated) > limit || Bun.TOML.parse(updated)[service]?.[key] !== value) {
    fail(file, "cannot encode the updated file within the size limit")
  }
  const temp = join(dirname(path), `secrets.${crypto.randomUUID()}.toml`)
  const fd = openSync(temp, "wx", 0o600)
  try {
    try {
      writeFileSync(fd, updated)
      fsyncSync(fd)
    } finally {
      closeSync(fd)
    }
    if (read(path, file) !== original) fail(file, "changed during update")
    renameSync(temp, path)
  } catch (error) {
    unlinkSync(temp)
    throw error
  }
}

function parse(raw, values, local, at) {
  const quote = raw[0]
  if (quote === '"' || quote === "'") {
    const end = raw.indexOf(quote, 1)
    if (end < 0 || !/^(?:\s*#.*)?$/.test(raw.slice(end + 1))) fail(at, "invalid quoted value")
    raw = raw.slice(1, end)
    if (quote === "'") return raw
  } else {
    raw = raw.split(/\s#/, 1)[0].trimEnd()
    if (/["']/.test(raw)) fail(at, "invalid unquoted value")
  }
  if (raw.includes("`")) fail(at, "unsupported substitution")
  let size = 0
  return raw.replace(/\$(?:\{([^}]*)\}|([A-Za-z0-9_]+))?/g, (_, braced, plain) => {
    const key = braced ?? plain
    const value = key?.startsWith("secret:") ? local?.get(key.slice(7)) : values.get(key)
    if (value === undefined) fail(at, "unknown or unsupported reference")
    size += value.length
    if (size > limit) fail(at, "expanded value too large")
    return value
  })
}

function layers(dir, values, service) {
  for (const file of [".env", ".env.local"]) {
    const label = `${service?.name ?? "app"}/${file}`
    const text = read(join(dir, file), label)
    if (text === undefined) continue
    const seen = new Set()
    let total = 0
    for (const [i, line] of text.split(/\r?\n/).entries()) {
      const input = line.trim()
      if (!input || input.startsWith("#")) continue
      const at = `${label}:${i + 1}`
      const equals = input.indexOf("=")
      const key = input.slice(0, equals).trim()
      if (equals < 0 || !envName.test(key) || seen.has(key)) fail(at, "expected a unique APP_ assignment")
      if (line.length > 8192) fail(at, "line too long")
      seen.add(key)
      const value = parse(input.slice(equals + 1).trim(), values, service?.values, at)
      total += Buffer.byteLength(value)
      if (total > limit) fail(at, "expanded settings too large")
      values.set(key, value)
    }
  }
  return values
}

export function settingsRoot(directory) {
  const root = resolve(directory)
  if ((root !== process.cwd() && !root.startsWith(process.cwd() + "/")) ||
      realpathSync(root) !== root || !lstatSync(root).isDirectory()) fail("root", "expected a checkout directory")
  return root
}

function load() {
  const root = settingsRoot(directory)
  const plan = JSON.parse(read(catalog, "catalog", 4194304))
  const all = services(root, plan)
  if (action === "check") return listSecrets(all)
  const path = join(root, "secrets.user.toml")
  const original = read(path, "secrets.user.toml")
  secrets(original, all)
  if (action === "list") return listSecrets(all)
  if (action === "set") return setSecret(path, original, all)
  if (action === "test") {
    for (const file of ["secrets.test.toml", "secrets.test.user.toml"]) secrets(read(join(root, file), file), all, file)
  } else if (action !== undefined) fail("action", "unknown operation")
  const app = action === "test" ? new Map() : layers(root, new Map())
  const typed = plan.resources.some(r => r.kind === "config" && r.config_schema)
  const output = []
  const directories = new Map([["", root]])
  let total = 0
  function add(key, value) {
    if (process.env[key] !== undefined) return
    const entry = `${key}=${value}\0`
    total += Buffer.byteLength(entry)
    if (total > 262144) fail("environment", "too large")
    output.push(entry)
  }
  for (const [key, value] of app) add(key, value)
  for (const service of all.values()) {
    const {name, folder, values} = service
    for (const [key, value] of values) add(service.secrets.get(key).key, value)
    if (name === "shared" || (action === "test" && !typed)) continue
    const dir = join(root, folder ?? name)
    const info = lstatSync(dir, {throwIfNoEntry:false})
    if (info ? !info.isDirectory() || realpathSync(dir) !== dir : folder) fail(name, "invalid service directory")
    if (info) directories.set(name, dir)
    if (action === "test") continue
    const scoped = info ? layers(dir, new Map(app), service) : app
    for (const [key, value] of scoped) add(`SENKETSU_ENV_SERVICE_${tag(name)}__${key}`, process.env[key] ?? value)
  }
  if (typed) {
    add("SENKETSU_CONFIG_DIRS", JSON.stringify(Object.fromEntries(directories)))
  }
  writeFileSync(3, output.join(""))
}

if (import.meta.main) try {
  load()
} catch (error) {
  console.error("senketsu settings:", error instanceof Invalid ? error.message : "invalid settings file, directory or catalog")
  process.exitCode = 1
}
