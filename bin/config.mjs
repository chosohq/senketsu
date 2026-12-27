import { spawnSync } from "node:child_process"
import { closeSync, fsyncSync, lstatSync, mkdirSync, openSync, readdirSync, renameSync, unlinkSync, writeFileSync } from "node:fs"
import { basename, dirname, join, relative, resolve } from "node:path"
import { pathToFileURL } from "node:url"
import { read, services, settingsRoot } from "./settings.mjs"

const [native, catalog, command, ...args] = process.argv.slice(2)
const action = command === "ls" ? "list" : command === "check" ? "validate" : command
const limit = 262144
const types = ["local", "test", "development", "preview", "production"]
const slug = s => s.length <= 63 && /^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$/.test(s)
const environment = ["env-type", "env", "user", "no-user"]
const layer = ["base", "env-type", "env", "user"]
const flags = {
  list:["json"], show:[...environment, "json"], schema:["url"], link:["check"],
  validate:[...environment, "value-file", "layer", "json"], set:[...layer, "string"], unset:layer,
}

class Invalid extends Error {}
function require(ok, message) {
  if (!ok) throw new Invalid(message)
}

function parse() {
  require(Object.hasOwn(flags, action), "expected list, show, schema, validate, set, unset or link")
  const options = Object.create(null)
  const fields = []
  for (let i = 0; i < args.length; i++) {
    const arg = args[i]
    if (arg === "--") { fields.push(...args.slice(i + 1)); break }
    if (!arg.startsWith("--")) { fields.push(arg); continue }
    const key = arg.slice(2).split("=", 1)[0]
    require((key === "settings" || flags[action].includes(key)) && !(key in options), "unknown or repeated option")
    if (["settings", "env-type", "env", "value-file"].includes(key)) {
      const value = arg.includes("=") ? arg.slice(key.length + 3) : args[++i]
      require(value && !value.startsWith("-"), `expected a value for --${key}`)
      options[key] = value
    } else {
      require(!arg.includes("="), "boolean flags do not take values")
      options[key] = true
    }
  }
  require(options.settings, "specify --settings ROOT")
  require(!options["env-type"] || types.includes(options["env-type"]), "invalid environment type")
  require(!options.env || slug(options.env), "invalid environment name")
  require(!options.user || !options["no-user"], "conflicting user selectors")
  require(!options.layer || options["value-file"], "--layer requires --value-file")
  const count = {list:0, show:1, schema:1, set:3, unset:2}[action]
  require(count === undefined || fields.length === count, "wrong number of arguments")
  if (action === "set" || action === "unset") {
    require(layer.filter(k => options[k]).length <= 1, "select only one layer")
  }
  if (options["value-file"]) {
    require(fields.length === 1 && !environment.some(k => options[k]), "expected one name and no environment flags with --value-file")
  }
  return {options, names:count ? fields.slice(0, 1) : fields, key:fields[1], input:fields[2]}
}

function declarations(root, names) {
  const plan = JSON.parse(read(catalog, "catalog", 4194304))
  const all = services(root, plan)
  const configs = new Map()
  for (const {kind, name, service, config_scope:scope = "", config_schema:schema} of plan.resources) {
    if (kind !== "config" || !schema) continue
    const key = scope ? name : `${service}.${name}`
    require(typeof name === "string" && /^[A-Za-z_][A-Za-z0-9_]{0,62}$/.test(name) &&
      ["", "global", "shared"].includes(scope) && (scope ? service === "" : service !== "shared" && all.has(service)) &&
      !configs.has(key) && typeof schema === "string", "invalid config declaration")
    const folder = scope ? "" : all.get(service).folder
    const dir = folder ?? service
    const config = {name, service, scope:scope || "service", dir}
    configs.set(key, {key, config, schema, root, directory:join(root, dir), required:folder !== undefined})
  }
  const selected = new Set()
  for (const name of names) {
    if (configs.has(name)) selected.add(name)
    else {
      const matches = [...configs.values()].filter(item => item.config.name === name)
      require(matches.length, "unknown typed config")
      require(matches.length === 1, `ambiguous name; use one of ${matches.map(item => item.key).join(", ")}`)
      selected.add(matches[0].key)
    }
  }
  return [...(names.length ? selected : configs.keys())].sort().map(key => configs.get(key))
}

function target(options) {
  if (action === "validate" && !environment.some(k => options[k])) return {}
  const kind = options["env-type"] ?? "local"
  const name = options.env ?? (["local", "test"].includes(kind) ? kind : "")
  const user = options.user || (!options["no-user"] && kind === "local")
  return {kind, name, user}
}

function layers(item, focus) {
  const {directory, required, config:{name, dir}} = item
  if (!required && !lstatSync(directory, {throwIfNoEntry:false})) return []
  settingsRoot(directory)
  const files = []
  for (const file of readdirSync(directory).sort()) {
    if (!file.startsWith(name + ".") || !/\.config\.(?:toml|json|ya?ml)$/.test(file)) continue
    const match = file.match(/^[^.]+(?:\.([^.]+))?\.config\.(json|toml)$/)
    const layer = match?.[1]
    require(match && (!layer || layer === "user" || types.includes(layer) || layer.startsWith("@") && slug(layer.slice(1))),
      `${item.key}: unexpected file format or environment layer`)
    if (focus.kind && layer && layer !== focus.kind && layer !== `@${focus.name}` && !(focus.user && layer === "user")) continue
    files.push({path:join(dir, file), layer:layer ?? "base"})
  }
  return files
}

function source(item, file) {
  const text = read(join(item.root, file.path), file.path, limit)
  require(text !== undefined, "file changed during read")
  return {...file, text}
}

function run(item, request) {
  const input = JSON.stringify({schema:item.schema, action, ...request})
  require(Buffer.byteLength(input) <= 33554432, "config input exceeds 32 MiB")
  const p = spawnSync(native, [], {env:{}, input, encoding:"utf8", maxBuffer:33554432})
  require(p.status === 0, "native config command failed")
  return JSON.parse(p.stdout)
}

function replace(path, before, after, max) {
  const dir = settingsRoot(dirname(path))
  const tmp = join(dir, `.config-${crypto.randomUUID()}.tmp`)
  const fd = openSync(tmp, "wx", 0o600)
  try {
    try {
      writeFileSync(fd, after)
      fsyncSync(fd)
    } finally {
      closeSync(fd)
    }
    require(read(path, basename(path), max) === before, "file changed during update")
    renameSync(tmp, path)
  } catch (error) {
    unlinkSync(tmp)
    throw error
  }
}

function publishSchema(item, check) {
  const base = join(process.cwd(), ".senketsu")
  const dir = join(base, "schemas", new Bun.CryptoHasher("sha256").update(item.root).digest("hex"))
  const path = join(dir, `${item.key}.json`)
  for (const part of [base, dirname(dir), dir]) {
    if (!lstatSync(part, {throwIfNoEntry:false})) {
      if (check) return {url:pathToFileURL(path).href, changed:true}
      mkdirSync(part, {mode:0o700})
    }
    settingsRoot(part)
  }
  const original = read(path, "schema", 4194304)
  const text = item.schema + "\n"
  const changed = text !== original
  if (changed && !check) replace(path, original, text, 4194304)
  return {url:pathToFileURL(path).href, changed}
}

function writable(item, file) {
  if (file.layer !== "user") return
  const ignored = spawnSync("git", ["check-ignore", "-q", "--", file.path], {
    cwd:item.root, stdio:"ignore", env:{PATH:process.env.PATH, HOME:process.env.HOME},
  })
  require(ignored.status === 0, "user overrides must be untracked and ignored by Git")
}

function edit(item, {key, input, options}) {
  const layer = options.base ? "base" : options.env ? `@${options.env}` : options["env-type"] ?? "user"
  const files = layers(item, {})
  const matches = files.filter(f => f.layer === layer)
  require(matches.length < 2, "multiple files for one layer")
  const creating = !matches.length
  if (creating && action === "unset") return console.log("No change")
  const json = files.some(f => f.layer === "base" && f.path.endsWith(".json"))
  const suffix = layer === "base" ? "" : `.${layer}`
  const file = creating ? {
    layer, path:join(item.config.dir, `${item.config.name}${suffix}.config.${json ? "json" : "toml"}`), text:json ? "{}\n" : "",
  } : source(item, matches[0])
  writable(item, file)
  const url = creating ? publishSchema(item, true).url : ""
  const {diagnostics, value} = run(item, {key, input, literal:options.string, url, files:[file]})
  require(!diagnostics.length, `${file.path}: ${diagnostics[0]?.message}`)
  if (!creating && value === file.text) return console.log("No change")
  if (creating) {
    publishSchema(item, false)
    if (!item.required && !lstatSync(item.directory, {throwIfNoEntry:false})) mkdirSync(item.directory, {mode:0o700})
  }
  replace(join(item.root, file.path), creating ? undefined : file.text, value, limit)
  console.log(`Updated ${file.path}`)
}

function link(items, check) {
  let changed = false
  for (const item of items) {
    const files = layers(item, {})
    if (!files.length) continue
    const schema = publishSchema(item, check)
    for (const entry of files) {
      const file = source(item, entry)
      const {diagnostics, value} = run(item, {url:schema.url, files:[file]})
      require(!diagnostics.length, `${file.path}: ${diagnostics[0]?.message}`)
      if (!schema.changed && value === file.text) continue
      changed = true
      if (!check && value !== file.text) {
        writable(item, file)
        replace(join(item.root, file.path), file.text, value, limit)
      }
      console.log(`${check ? "Would link" : "Linked"} ${file.path}`)
    }
  }
  if (check && changed) process.exitCode = 1
  if (!changed) console.log("No change")
}

function inspect(item, options) {
  const file = options["value-file"]
  if (file) {
    const path = resolve(file)
    settingsRoot(dirname(path))
    require(/\.(?:json|toml)$/.test(path) && !/^secrets(?:\.|$)/.test(basename(path)) && !/[\u0000-\u001f]/.test(path),
      "expected a checkout TOML or JSON value file")
    const text = read(path, "value file", limit)
    require(text !== undefined, "missing value file")
    return run(item, {action:"file", partial:options.layer, files:[{path:relative(process.cwd(), path), text}]})
  }
  const focus = target(options)
  let size = 0
  const files = layers(item, focus).map(file => {
    const input = source(item, file)
    size += Buffer.byteLength(input.text)
    require(size <= 33554432, "config input exceeds 32 MiB")
    return input
  })
  return run(item, {...focus, files})
}

function defaults(schema, value) {
  const root = schema.$ref?.startsWith("#/$defs/") ? schema.$defs[schema.$ref.slice(8)] : schema
  return Object.entries(root.properties ?? {}).filter(([key, spec]) =>
    !root.required?.includes(key) && !spec["x-encore-secret"] && !spec.anyOf?.some(t => t["x-encore-secret"]) &&
    !Object.hasOwn(value ?? {}, key)).map(([key]) => key)
}

function report(items, options) {
  const configs = [], checked = new Set(), diagnostics = []
  for (const item of items) {
    let result
    try {
      result = inspect(item, options)
    } catch (error) {
      const message = error instanceof Invalid ? error.message : "cannot read config file or directory"
      result = {diagnostics:[{message}], checked:[], files:[], origins:[]}
    }
    for (const label of result.checked) checked.add(label)
    for (const d of result.diagnostics) diagnostics.push({config:item.key, ...d})
    const valid = !result.diagnostics.length
    const config = item.config
    configs.push({config, valid, files:result.files})
    if (action === "list" && !options.json) console.log(`${item.key}\t${config.scope}\t${valid ? "valid" : "INVALID"}\t${result.files.join(", ")}`)
    if (action !== "show") continue
    const {kind:type, name, user:userOverrides} = target(options)
    const environment = {type, name, userOverrides}
    const layers = result.files.map(file => ({file}))
    const origins = result.origins
    const defaulted = valid ? defaults(JSON.parse(item.schema), JSON.parse(result.value)) : []
    if (options.json) {
      const meta = JSON.stringify({config, environment, valid, layers, origins, defaulted, diagnostics})
      console.log(`${meta.slice(0, -1)},"value":${valid ? result.value : "null"}}`)
    } else if (valid) {
      console.log(`${item.key} (${type}${name ? " @" + name : ""}${userOverrides ? ", with user overrides" : ""})\n${result.value}`)
      for (const origin of origins) console.log(`${JSON.stringify(origin.pointer)} ← ${layers[origin.layer].file}:${origin.line}:${origin.column}`)
      if (defaulted.length) console.log(`Defaults from code: ${JSON.stringify(defaulted)}`)
    }
  }
  if (action === "list") {
    if (options.json) console.log(JSON.stringify({configs}))
    else if (!configs.length) console.log("No typed configs")
    return
  }
  const valid = !diagnostics.length
  if (options.json && action === "validate") console.log(JSON.stringify({valid, checked:[...checked], diagnostics}))
  if (!options.json) {
    for (const d of diagnostics) console.error(`${d.config} ${d.file ?? ""}: ${d.message} ${d.environments?.join(", ") ?? ""}`)
    if (action === "validate" && valid) console.log(`Valid: ${items.length} config(s) ${[...checked].join(", ")}`)
  }
  if (!valid) process.exitCode = 1
}

try {
  const request = parse()
  const {options, names} = request
  const items = declarations(settingsRoot(options.settings), names)
  if (action === "schema") console.log(options.url ? publishSchema(items[0], false).url : items[0].schema)
  else if (action === "set" || action === "unset") edit(items[0], request)
  else if (action === "link") link(items, options.check)
  else report(items, options)
} catch (error) {
  console.error("senketsu config:", error instanceof Invalid ? error.message : "invalid file, directory or catalog")
  process.exitCode = 1
}
