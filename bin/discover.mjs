import { spawnSync } from "node:child_process"
import { readFileSync, realpathSync, statSync } from "node:fs"
import { join, relative, resolve } from "node:path"
import { queueNames } from "./subscriptions.mjs"
import { select } from "./envset.mjs"

const [compiler, directory, mode, compiled] = process.argv.slice(2)
const types = {
  Database: { read: "read read_primary", write: "open pool" },
  Cache: { read: "read read_primary", "read write": "connect pool" },
  Bucket: {
    read: "attrs attrs_version exists download download_if_etag download_range download_range_if_match download_range_if_etag download_version download_version_range",
    write: "upload upload_with upload_if_absent upload_if_match upload_if_etag upload_stream replace_metadata_if_match replace_metadata_if_etag extend_retention release_expired_retention",
    delete: "delete delete_if_match delete_if_etag",
    list: "list list_page",
  },
  Secret: { read: "value optional read" },
  OptionalSecret: { read: "value" },
  TypedConfig: { read: "open deployed access" },
  Topic: { publish: "publish publish_batch publish_ordered" },
  Subscription: { consume: "claim deliver deliver_renewing dead_letters replay release register register_filtered register_expression set_paused inspect" },
  Job: { run: "durable manual" },
}
const actions = new Map()
for (const [type, groups] of Object.entries(types)) {
  for (const [permissions, methods] of Object.entries(groups)) {
    for (const method of methods.split(" ")) actions.set(`senketsu.${type}.${method}`, permissions.split(" "))
  }
}

class Invalid extends Error {}
function fail(location, reason) {
  throw new Invalid(`${location}: ${reason}`)
}
function run(cmd, args, label) {
  const result = spawnSync(cmd, args, { encoding: "utf8", maxBuffer: 32 << 20 })
  if (result.status !== 0) {
    if (cmd === compiler && result.stdout?.startsWith("{")) {
      const {diagnostics = [], message} = JSON.parse(result.stdout)
      const diagnostic = diagnostics.find(d => d.startsWith("[load] rejected syntax_error:")) ?? diagnostics[0] ?? message ?? ""
      const at = diagnostic.match(/(?: --> |^)([\w./-]+\.blood(?::\d+:\d+)?)/m)?.[1] ?? label
      const duplicate = diagnostic.match(/syntax_error: duplicate field `\w+`, first written at byte (\d+)/)
      if (duplicate) fail(at, `duplicate resource option or field, first written at byte ${duplicate[1]}`)
      fail(at, `${label} failed; run bin/senketsu check`)
    }
    fail(label, `command failed; check the workspace with bin/senketsu check`)
  }
  return result.stdout
}
function blood(...args) {
  return JSON.parse(run(compiler, ["--frozen", "--json", ...args], `blood ${args[0]}`))
}
function symbols(names, ...args) {
  const result = []
  const all = [...new Set(names)]
  for (let i = 0; i < all.length; i += 96) {
    const batch = all.slice(i, i + 96)
    const response = blood("show", ...args, ...batch)
    const items = response.items ?? [response]
    if (items.length !== batch.length || items.some(item => item.ok === false)) fail("blood show", "unresolved symbol")
    result.push(...items)
  }
  return result
}

const label = /^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$/
const slug = name => typeof name === "string" && name.length <= 63 && label.test(name)
const within = (path, root) => root === "." ? relative(process.cwd(), path) === path && !path.startsWith("..") : path.startsWith(root + "/")
const under = (path, root) => path === root || within(path, root)
const location = item => `${item.file}:${item.line}`
const testOnly = item => item.kind === "test" || /(?:\/tests|_tests|_spec)\.blood$/.test(item.file)
const sorted = xs => xs.map(x => [JSON.stringify(x), x]).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0).map(([, x]) => x)

function expressions(text, at) {
  const tokens = /\/\/[^\n]*|\/\*[\s\S]*?\*\/|\br(#+)"[\s\S]*?"\1|"(?:\\[\s\S]|[^"\\])*"|'(?:\\.|[^'\\])*'/g
  return text.replace(tokens, token => {
    if (token.startsWith('"') && token.includes("$")) fail(at, "move string interpolation out of resource access functions")
    return token.replace(/[^\n]/g, " ")
  })
}

function workspace(root) {
  const members = new Map()
  for (const name of blood("check").packages) {
    const {source, deps, test_only} = blood("pkg", "info", name)
    if (source.kind === "workspace" && !test_only && name !== "senketsu") {
      members.set(name, {name, root:source.path, deps})
    }
  }
  const packages = [...members.values()].filter(p => under(p.root, root))
  if (!packages.length) fail(root, "expected a local Blood workspace member or a directory of members")
  const selected = new Set(packages)
  for (const p of selected) {
    for (const dep of p.deps) if (members.has(dep)) selected.add(members.get(dep))
  }
  const sources = [...selected]
  function production(item) {
    return !testOnly(item) && sources.some(p => within(item.file, p.root))
  }
  return {packages, production}
}

function readManifest(path) {
  const file = statSync(path, {throwIfNoEntry:false})
  if (!file?.isFile() || file.size > 1048576 || realpathSync(path) !== resolve(path)) fail(path, "expected a small local manifest")
  run("jq", ["-ne", "--stream", `
    reduce inputs as $e ({};
      ($e[0] | if ($e|length)==1 then .[:-1] else . end | tojson) as $p
      | if has($p) then error("duplicate key") else .[$p] = true end) | has("[]")`, path], path)
  const doc = JSON.parse(readFileSync(path, "utf8"))
  if (!doc || typeof doc !== "object" || Array.isArray(doc)) fail(path, "expected a JSON object")
  return doc
}

function manifest(root, packages) {
  const path = `${root}/senketsu.app.json`
  const doc = readManifest(path)
  if (!slug(doc.app) || (doc.services !== undefined && !Array.isArray(doc.services)) ||
      Object.keys(doc).some(k => !["app", "services"].includes(k))) fail(path, "expected app and services")
  const roots = new Map()
  function add({name, calls = [], ...extra}, folder, at) {
    if (!slug(name) || ["all", "shared"].includes(name) || Object.keys(extra).length ||
        !Array.isArray(calls) || new Set(calls).size !== calls.length) fail(at, "invalid service")
    if (roots.has(name)) fail(at, `duplicate service, first declared at ${roots.get(name).at}`)
    if (!statSync(folder, {throwIfNoEntry:false})?.isDirectory() || realpathSync(folder) !== resolve(folder) ||
        !packages.some(p => under(folder, p.root) || within(p.root, folder))) fail(at, "invalid service directory or workspace membership")
    for (const other of roots.values()) {
      if (under(folder, other.root) || within(other.root, folder)) fail(at, `overlapping service roots with ${other.at}`)
    }
    roots.set(name, {name, root:folder, calls:calls.sort(), at})
  }
  for (const [i, service] of (doc.services ?? []).entries()) {
    const at = `${path}:services[${i}]`
    const {root:dir, ...component} = service ?? {}
    if (typeof dir !== "string" || !/^[a-zA-Z0-9_-]+(?:\/[a-zA-Z0-9_-]+)*$/.test(dir)) fail(at, "invalid service directory")
    add(component, join(root, dir), at)
  }
  for (const pkg of packages) {
    const at = `${pkg.root}/senketsu.service.json`
    if (statSync(at, {throwIfNoEntry:false})) add(readManifest(at), pkg.root, at)
  }
  if (!roots.size) fail(path, "expected at least one service")
  const services = sorted([...roots.values()].map(({name, calls}) => ({name, calls})))
  for (const s of services) {
    if (s.calls.some(n => n === s.name || !roots.has(n))) fail(roots.get(s.name).at, "invalid service call")
  }
  function owner(item, required = true) {
    for (const [name, component] of roots) if (within(item.file, component.root)) return name
    if (required) fail(location(item), "resource use outside a service")
    return null
  }
  return { app: doc.app, services, owner, roots }
}

function settingFields(body, binding, doc) {
  const {resource, service, type, at} = binding
  const kind = resource.kind
  const fields = body.match(/^senketsu\.(\w+)\s*\{([\s\S]*)\}$/)
  if (!fields || fields[1] !== type) fail(at, `expected a direct literal ${kind} constructor`)
  const options = new Map()
  const field = /\s*(\w+)\s*:\s*("(?:[^"\\$]|\\["\\])*"|r#"(?:[^"]|"(?!#))*"#|\.\w+|senketsu\.env\.\w+|\[(?:\s*"[a-z0-9_-]+:[a-z0-9_-]*"\s*,?)*\s*\])\s*(?:,|$)/y
  let pos = 0
  while (fields[2].slice(pos).trim()) {
    field.lastIndex = pos
    const match = field.exec(fields[2])
    if (!match || options.has(match[1])) fail(at, "expected unique literal secret options")
    const [, key, raw] = match
    pos = field.lastIndex
    if (key === "scope" && [".Shared", ".Global", ".Private"].includes(raw)) options.set(key, raw.slice(1).toLowerCase())
    else if (key === "tags" && raw.startsWith("[")) options.set(key, JSON.parse(raw.replace(/,\s*\]/, "]")))
    else if (key === "required_in" && /^senketsu\.env\.(?:PRODUCTION|DEVELOPMENT|PREVIEW|LOCAL|TEST|DEPLOYED|ALL|NONE)$/.test(raw)) {
      options.set(key, raw.split(".").at(-1).toLowerCase())
    } else if (["name", "service", "description", "required_in"].includes(key) && (raw[0] === '"' || raw.startsWith('r#"'))) {
      options.set(key, raw[0] === '"' ? JSON.parse(raw) : raw.slice(3, -2))
    } else fail(at, "invalid secret option or environment constant")
  }
  resource.name = options.get("name")
  const scope = options.get("scope") ?? "private"
  if (scope === "private") {
    if (!service || options.get("service") !== service) fail(at, `${kind} must belong to the enclosing service`)
  } else {
    if (options.has("service")) fail(at, `app ${kind}s cannot name a private service`)
    resource[`${kind}_scope`] = scope
    resource.service = ""
  }
  if (type === "OptionalSecret") resource.required_in = options.get("required_in") ?? "none"
  else if (options.has("required_in")) fail(at, "required_in requires OptionalSecret")
  const detail = doc || options.get("description")
  if (detail) resource.detail = detail
  const tags = options.get("tags") ?? []
  if (tags.length > 32 || new Set(tags.map(t => t.split(":")[0])).size !== tags.length ||
      tags.some(t => !/^(?!encore)[a-z][a-z0-9_-]{0,62}:[a-z0-9_-]{0,63}$/.test(t))) fail(at, "invalid or duplicate secret tag")
  if (tags.length) resource[`${kind}_tags`] = tags
}

const schemas = new Map()
function configDocument(type, at) {
  if (schemas.has(type)) return schemas.get(type)
  const expansion = blood("show", "--expanded", type)
  const body = expansion.items.find(item => item.name.includes(".ConfigType_for_"))?.source
  const literal = body?.match(/fn config_document\(\) -> str \{\s*("(?:[^"\\]|\\.)*")\s*\}/)?.[1]
  if (!literal) fail(at, "config requires a derived ConfigType")
  const schema = JSON.parse(literal.replace(/\\u\{([a-f0-9]+)\}|\\.|\$\$/gi, (token, code) =>
    code ? String.fromCodePoint(parseInt(code, 16)) : token === "$$" ? "$" : token))
  JSON.parse(schema)
  schemas.set(type, schema)
  return schema
}

function configSecrets(binding, resources, key) {
  const {config_schema, config_scope, service} = binding.resource
  const keys = new Set()
  function visit(node, optional = false) {
    if (!node || typeof node !== "object") return
    if (Object.hasOwn(node, "x-encore-secret")) {
      const name = node["x-encore-secret"]
      const declared = resources.get(key({kind:"secret", name, service}))?.resource
      if (!declared || declared.secret_scope !== config_scope ||
          (!optional && !node["x-encore-secret-optional"] && declared.required_in !== undefined)) {
        fail(binding.at, "config secret requires a matching declaration and scope")
      }
      keys.add(name)
    }
    for (const field of Object.values(node.properties ?? {})) visit(field)
    for (const def of Object.values(node.$defs ?? {})) visit(def)
    for (const branch of node.anyOf ?? []) visit(branch, true)
  }
  visit(JSON.parse(config_schema))
  return keys
}

function declaration(item, type, source, service, root) {
  const at = location(item)
  const kind = type === "TypedConfig" ? "config" : type === "Job" ? "cron" : type === "OptionalSecret" ? "secret" : type.toLowerCase()
  const doc = []
  if (kind === "secret" || kind === "config") source = source.replace(/^\/\/\/([^\n]*)\n/gm, (_, line) => { doc.push(line.trim()); return "" })
  const fn = item.name.split(".").at(-1)
  const match = source.match(/^(?:namespace [\w.]+;\s*)?(?:(?:pub|priv) )?fn (\w+)\(\)\s*->\s*senketsu\.(\w+)(?:<[\w.]+(?:<u8>)?>)?\s*\{([\s\S]*)\}$/)
  if (item.kind !== "fn" || !match || match[1] !== fn || match[2] !== type) fail(at, "expected a top-level zero-argument resource binding")
  const body = match[3].trim()
  const resource = {kind, name: "", service}
  const binding = {symbol: item.name, type, at, service, resource, named: false}
  const named = body.match(/^senketsu\.Database\.named\("([\w-]+)"\)$/)
  if (type === "Database" && named) {
    resource.name = named[1]
    binding.named = true
  } else if (kind === "secret" || kind === "config") {
    settingFields(body, binding, doc.join("\n"))
    if (kind === "config") {
      const value = source.match(/->\s*senketsu\.TypedConfig<([\w.]+)>/)?.[1]
      if (!value) fail(at, "expected explicit config type")
      const namespace = item.name.slice(0, item.name.lastIndexOf("."))
      resource.config_schema = configDocument(value.includes(".") ? value : `${namespace}.${value}`, at)
    }
  } else if (!service) {
    fail(at, "resource declaration outside a service")
  } else if (type === "Topic") {
    const topic = body.match(/^senketsu\.Topic\.(new|protobuf|raw|utf8)(?:<[\w.]+>)?\("([\w.-]+)"\)(\.exactly_once\(\))?$/)
    resource.name = topic?.[2]
    if (topic) {
      const wire = {new:"json", protobuf:"protobuf", raw:"raw", utf8:"raw"}[topic[1]]
      resource.detail = `${wire}:${topic[3] ? "confirmed" : "standard"}`
    }
  } else if (type === "Subscription") {
    const sub = body.match(/^([\w.]+)\(\)\.subscription\("([\w-]+)"\)$/)
    resource.name = sub?.[2]
    binding.topic = sub?.[1]
  } else {
    const fields = body.match(/^senketsu\.(\w+)\s*\{([\s\S]*)\}$/)
    if (!fields || fields[1] !== type) fail(at, "expected a direct literal constructor")
    const options = new Map()
    const allowed = {Database:["migrations"], Bucket:["versioned", "object_retention"], Job:["path", "schedule", "run_in_local"]}
    const field = /\s*(\w+)\s*:\s*(?:"([a-zA-Z0-9_./* -]+)"|(true|false))\s*(,|$)/y
    let pos = 0
    while (fields[2].slice(pos).trim()) {
      field.lastIndex = pos
      const option = field.exec(fields[2])
      if (!option || (option[1] !== "name" && !allowed[type]?.includes(option[1])) || options.has(option[1])) {
        fail(at, "expected unique literal resource options")
      }
      options.set(option[1], option[2] ?? (option[3] === "true"))
      pos = field.lastIndex
    }
    resource.name = options.get("name")
    if (type === "Job") {
      if (!options.get("path")?.startsWith("/") || !options.get("schedule")) fail(at, "expected cron path and schedule")
      resource.detail = options.get("schedule")
    }
    if (options.has("migrations")) {
      const dir = options.get("migrations")
      if (!within(dir, root) || !statSync(dir, {throwIfNoEntry:false})?.isDirectory() ||
          relative(process.cwd(), realpathSync(dir)) !== dir) fail(at, "expected an existing package migration directory")
      if (mode === "--locations") resource.migrations = dir
    }
  }
  if (typeof resource.name !== "string") fail(at, "invalid or nonliteral resource name")
  return binding
}

function validateName({type, at, resource}) {
  const pattern = {
    TypedConfig:/^[a-zA-Z_]\w*$/,
    Secret:/^[a-zA-Z_]\w*$/, OptionalSecret:/^[a-zA-Z_]\w*$/, Database:/^[a-z](?:[a-z0-9_]*[a-z0-9])?$/, Topic:/^[a-z](?:[a-z0-9.-]*[a-z0-9])?$/,
  }[type] ?? label
  if (resource.name.length > 63 || !pattern.test(resource.name) ||
      (type === "Database" && resource.name.startsWith("senketsu_"))) fail(at, "invalid or nonliteral resource name")
}

function sourceLocation(item, body, index) {
  const lines = body.slice(0, index).split("\n").length - 1
  return `${item.file}:${item.line + Math.max(0, lines - (body.startsWith("namespace ") ? 1 : 0))}`
}

function analyze() {
  const root = relative(process.cwd(), realpathSync(directory)) || "."
  if (root !== "." && !/^[a-zA-Z0-9_/-]+$/.test(root)) fail("ROOT", "expected a local application directory")
  const {packages, production} = workspace(root)
  const {app, services, owner, roots} = manifest(root, packages)
  const callers = (names, kind) => symbols(names, "--callers", "--kind", kind)
    .flatMap(result => result.callers.filter(production).map(c => ({...c, target:result.target})))
  const refs = callers(Object.keys(types).map(t => `senketsu.${t}`), "types")
  const methods = callers([...actions.keys(), "senketsu.Database.named", "senketsu.Topic.new", "senketsu.Topic.utf8",
    "senketsu.Topic.raw", "senketsu.Topic.protobuf", "senketsu.Topic.exactly_once", "senketsu.Topic.subscription",
    "senketsu.Catalog.resolve", "senketsu.Catalog.client", "senketsu.Catalog.resolve_peer"], "all")
  const invoked = new Set(methods.map(m => `${m.name}:${m.target}`))
  const sources = names => new Map(symbols(names).map(x => [x.name, x.text]))
  const text = sources(refs.map(c => c.name))
  const bindings = new Map()
  const resources = new Map()
  const key = r => {
    const scope = r.kind === "subscription" ? r.detail : ["secret", "config"].includes(r.kind) ? r.service : ""
    return `${r.kind}:${scope}:${r.name.replaceAll("_", "-")}`
  }
  for (const ref of refs) {
    const binding = declaration(ref, ref.target.split(".")[1], text.get(ref.name), owner(ref, false), root)
    bindings.set(ref.name, binding)
  }
  const calls = callers(bindings.keys(), "all")
  for (const binding of bindings.values()) {
    if (binding.named) continue
    if (binding.topic) {
      const topics = calls.filter(c => c.name === binding.symbol && bindings.get(c.target)?.type === "Topic")
      if (topics.length !== 1) fail(binding.at, `unresolved subscription topic: ${binding.topic}`)
      binding.resource.detail = bindings.get(topics[0].target).resource.name
    }
    const id = key(binding.resource)
    const prior = resources.get(id)
    if (prior) {
      const {detail, name} = binding.resource
      const target = binding.topic ? ` subscription ${detail}.${name}` : ""
      fail(binding.at, `duplicate resource${target}, first declared at ${prior.at}`)
    }
    resources.set(id, binding)
  }
  const optional = [...bindings.values()].filter(b => b.type === "OptionalSecret")
  const checked = select(compiler, optional.map(b => b.resource.required_in), "local", "local")
  checked.forEach((match, i) => { if (match === null) fail(optional[i].at, "invalid required_in environment selector") })
  for (const b of bindings.values()) {
    validateName(b)
    if (["secret", "config"].includes(b.resource.kind) && b.resource.service && resources.has(key({...b.resource, service:""}))) {
      fail(b.at, `${b.resource.kind} name has multiple scopes`)
    }
    if (b.type === "TypedConfig") b.secrets = configSecrets(b, resources, key)
    if (b.named) {
      const target = resources.get(key(b.resource))
      if (!target || target.resource.name !== b.resource.name) fail(b.at, "unresolved named resource")
      b.resource = target.resource
    }
  }
  const queues = queueNames([...resources.values()].map(b => b.resource))
  const bodies = sources([...calls, ...methods].map(c => c.name))
  const helpers = [...bodies].filter(([name, body]) => !bindings.has(name) && /^(?:namespace [\w.]+;\s*)?(?:priv )?fn /.test(body))
  const tests = new Set(symbols(helpers.map(([name]) => name), "--callers", "--kind", "all")
    .filter(item => item.callers.length && item.callers.every(testOnly)).map(item => item.target))
  const uses = new Map()
  const sites = []
  const recognized = new Set()
  for (const call of calls) {
    if (tests.has(call.name) || bindings.get(call.name)?.topic) continue
    const binding = bindings.get(call.target)
    const {kind, name: local, service: owning, detail} = binding.resource
    const name = kind === "subscription" ? queues.get(`${detail}.${local}`) : local
    const service = owner(call, kind !== "secret" && kind !== "config")
    const body = expressions(bodies.get(call.name), location(call))
    const namespace = body.match(/^namespace ([\w.]+);/)?.[1]
    const matches = [...body.matchAll(/\b\w+(?:\s*\.\s*\w+)*\b/g)].filter(m => {
      const path = m[0].replace(/\s/g, "")
      return path === call.target || (!path.includes(".") && `${namespace}.${path}` === call.target)
    })
    if (!matches.length) fail(location(call), "cannot attribute binding")
    for (const match of matches) {
      const suffix = body.slice(match.index + match[0].length)
      const operation = suffix.match(/^\s*\(\s*\)\s*\.\s*(\w+)\s*\(/)?.[1]
      const target = `senketsu.${binding.type}.${operation}`
      const at = sourceLocation(call, body, match.index)
      if ((kind === "secret" || kind === "config") && operation === "resource") continue
      if (!service) fail(at, "resource use outside a service")
      if (!actions.has(target) || !invoked.has(`${call.name}:${target}`)) {
        fail(at, "expected a direct tracked operation; pass a restricted handle instead of the resource")
      }
      if (["secret", "config", "subscription", "cron"].includes(kind) && !binding.resource.secret_scope && !binding.resource.config_scope && service !== owning) fail(at, "wrong service for scoped operation")
      recognized.add(`${call.name}:${target}`)
      if (binding.resource.config_scope === "global") continue
      for (const secret of binding.secrets ?? []) {
        const use = {service, kind:"secret", name:secret, action:"read"}
        uses.set(JSON.stringify(use), use)
        sites.push({...use, binding:call.target, operation:"config", at})
      }
      for (const action of actions.get(target)) {
        const use = {service, kind, name, action}
        uses.set(JSON.stringify(use), use)
        sites.push({...use, ...(kind === "subscription" ? {topic:detail} : {}), binding:call.target, operation, at})
      }
    }
  }
  for (const method of methods) {
    if (tests.has(method.name) || bindings.has(method.name) || recognized.has(`${method.name}:${method.target}`)) continue
    if (method.target === "senketsu.Catalog.resolve") {
      const service = owner(method)
      const calls = services.find(s => s.name === service).calls
      const body = bodies.get(method.name)
      const targets = [...expressions(body, location(method)).matchAll(/\.\s*resolve\b/g)]
      for (const m of targets) {
        const pair = body.slice(m.index).match(/^\.\s*resolve\s*\(\s*"([\w-]+)"\s*,\s*"([\w-]+)"\s*\)/)
        if (!pair || pair[1] !== service || !calls.includes(pair[2])) {
          fail(sourceLocation(method, body, m.index), "undeclared or indirect service lookup")
        }
      }
      if (targets.length) continue
    }
    fail(location(method), "unattributed SDK operation or indirect service lookup")
  }
  const catalog = {app, services, resources:sorted([...resources.values()].map(b => b.resource)), uses:sorted([...uses.values()])}
  if (mode === "--check") {
    const other = JSON.parse(readFileSync(compiled, "utf8"))
    const mismatch = at => fail(at, "compiled catalog does not match source permissions or ownership")
    const path = `${root}/senketsu.app.json`
    if (catalog.app !== other.app) mismatch(path)
    const check = (field, identity, at) => {
      if (!Array.isArray(other[field])) mismatch(path)
      const ids = new Set(other[field].map(item => JSON.stringify(identity(item))))
      for (const item of catalog[field]) {
        if (!ids.delete(JSON.stringify(identity(item)))) mismatch(at(item))
      }
      if (other[field].length !== catalog[field].length) mismatch(path)
    }
    check("services", ({name, calls = []}) => ({name, calls:calls.sort()}), s => roots.get(s.name).at)
    check("resources", ({kind, name, service, detail, secret_scope, required_in, secret_tags, config_scope, config_schema, config_tags}) => ({
      kind, name, service, detail:["subscription","topic","cron"].includes(kind) ? detail : "",
      secret_scope:secret_scope ?? "", required_in:required_in ?? null, secret_tags:secret_tags ?? [],
      config_scope:config_scope ?? "", config_schema:config_schema ?? "", config_tags:config_tags ?? [],
    }), r => resources.get(key(r)).at)
    const use = ({service, kind, name, action}) => ({service, kind, name, action})
    check("uses", use, u => sites.find(site => JSON.stringify(use(site)) === JSON.stringify(u)).at)
    return
  }
  if (mode === "--locations") {
    catalog.packages = sorted(packages.map(({name, root}) => ({name, root})))
    catalog.components = sorted([...roots.values()])
    catalog.bindings = sorted([...bindings.values()].map(({symbol, at, service, named, resource}) => ({symbol, at, service, named, resource})))
    catalog.sites = sorted(sites)
  }
  console.log(JSON.stringify(catalog, null, 2))
}

try {
  analyze()
} catch (error) {
  console.error("senketsu discover:", error instanceof Invalid ? error.message : "invalid manifest, source or compiler output")
  process.exitCode = 1
}
