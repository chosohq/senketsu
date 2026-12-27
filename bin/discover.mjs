import { spawnSync } from "node:child_process"
import { readFileSync, realpathSync, statSync } from "node:fs"
import { relative, resolve } from "node:path"

const [compiler, directory, mode, compiled] = process.argv.slice(2)
const types = {
  Database: { read: "read read_primary", write: "open pool" },
  Cache: { "read write": "connect pool" },
  Bucket: {
    read: "attrs attrs_version exists download download_if_etag download_range download_range_if_match download_range_if_etag download_version download_version_range",
    write: "upload upload_with upload_if_absent upload_if_match upload_if_etag upload_stream replace_metadata_if_match replace_metadata_if_etag extend_retention release_expired_retention",
    delete: "delete delete_if_match delete_if_etag",
    list: "list list_page",
  },
  Secret: { read: "value optional" },
  Topic: { publish: "publish publish_batch publish_ordered" },
  Subscription: { consume: "claim deliver deliver_renewing dead_letters replay register register_filtered" },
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
  if (result.status !== 0) fail(label, `command failed; check the workspace with bin/senketsu check`)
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
const within = (path, root) => path.startsWith(root + "/")
const location = item => `${item.file}:${item.line}`
const sorted = xs => xs.map(x => [JSON.stringify(x), x]).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0).map(([, x]) => x)

function expressions(text, at) {
  const tokens = /\/\/[^\n]*|\/\*[\s\S]*?\*\/|\br(#+)"[\s\S]*?"\1|"(?:\\[\s\S]|[^"\\])*"|'(?:\\.|[^'\\])*'/g
  return text.replace(tokens, token => {
    if (token.startsWith('"') && token.includes("$")) fail(at, "move string interpolation out of resource access functions")
    return token.replace(/[^\n]/g, " ")
  })
}

function manifest(root) {
  const path = `${root}/senketsu.app.json`
  if (!statSync(`${root}/package.blood`).isFile() || statSync(path).size > 1048576) fail(path, "expected a Blood package and small manifest")
  run("jq", ["-ne", "--stream", `
    reduce inputs as $e ({};
      ($e[0] | if ($e|length)==1 then .[:-1] else . end | tojson) as $p
      | if has($p) then error("duplicate key") else .[$p] = true end) | has("[]")`, path], path)
  const doc = JSON.parse(readFileSync(path, "utf8"))
  if (!slug(doc.app) || !Array.isArray(doc.services) || !doc.services.length ||
      Object.keys(doc).some(k => !["app", "services"].includes(k))) fail(path, "expected app and services")
  const roots = new Map()
  const services = doc.services.map(({name, root: dir, calls = [], ...extra}) => {
    if (!slug(name) || ["all", "shared"].includes(name) || roots.has(name) || Object.keys(extra).length ||
        typeof dir !== "string" || !/^[a-zA-Z0-9_-]+(?:\/[a-zA-Z0-9_-]+)*$/.test(dir) ||
        !Array.isArray(calls) || new Set(calls).size !== calls.length) fail(path, "invalid or duplicate service")
    const folder = `${root}/${dir}`
    if (realpathSync(folder) !== resolve(folder) || !statSync(folder).isDirectory()) fail(path, "invalid service directory")
    for (const other of roots.values()) {
      if (folder === other || within(folder, other) || within(other, folder)) fail(path, "overlapping service roots")
    }
    roots.set(name, folder)
    return { name, calls: calls.sort() }
  })
  for (const s of services) {
    if (s.calls.some(n => n === s.name || !roots.has(n))) fail(path, "invalid service call")
  }
  function owner(item) {
    for (const [name, dir] of roots) if (within(item.file, dir)) return name
    fail(location(item), "resource use outside a service")
  }
  return { app: doc.app, services: sorted(services), owner }
}

function declaration(item, type, source, service, root) {
  const at = location(item)
  const kind = type === "Job" ? "cron" : type.toLowerCase()
  const fn = item.name.split(".").at(-1)
  const match = source.match(/^(?:namespace [\w.]+;\s*)?(?:(?:pub|priv) )?fn (\w+)\(\)\s*->\s*senketsu\.(\w+)(?:<[\w.]+(?:<u8>)?>)?\s*\{([\s\S]*)\}$/)
  if (item.kind !== "fn" || !match || match[1] !== fn || match[2] !== type) fail(at, "expected a top-level zero-argument resource binding")
  const body = match[3].trim()
  const resource = {kind, name: "", service}
  const binding = {symbol: item.name, type, at, resource, named: false}
  const named = body.match(/^senketsu\.Database\.named\("([\w-]+)"\)$/)
  if (type === "Database" && named) {
    resource.name = named[1]
    binding.named = true
  } else if (type === "Topic") {
    const topic = body.match(/^senketsu\.Topic\.(new(?:<[\w.]+>)?|raw|utf8)\("([\w.-]+)"\)(\.exactly_once\(\))?$/)
    resource.name = topic?.[2]
    if (topic) resource.detail = `${topic[1].startsWith("new") ? "json" : "raw"}:${topic[3] ? "confirmed" : "standard"}`
  } else if (type === "Subscription") {
    const sub = body.match(/^([\w.]+)\(\)\.subscription\("([\w-]+)"\)$/)
    resource.name = sub?.[2]
    binding.topic = sub?.[1]
  } else {
    const fields = body.match(/^senketsu\.(\w+)\s*\{([\s\S]*)\}$/)
    if (!fields || fields[1] !== type) fail(at, "expected a direct literal constructor")
    const options = new Map()
    const allowed = {Database:["migrations"], Bucket:["versioned", "object_retention"], Secret:["service"], Job:["path", "schedule", "run_in_local"]}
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
    if (type === "Secret" && options.get("service") !== service) fail(at, "secret must belong to the enclosing service")
    if (type === "Job") {
      if (!options.get("path")?.startsWith("/") || !options.get("schedule")) fail(at, "expected cron path and schedule")
      resource.detail = options.get("schedule")
    }
    if (options.has("migrations")) {
      const dir = options.get("migrations")
      if (!within(dir, root) || !statSync(dir, {throwIfNoEntry:false})?.isDirectory() ||
          relative(process.cwd(), realpathSync(dir)) !== dir) fail(at, "expected an existing package migration directory")
    }
  }
  const pattern = {
    Secret:/^[a-zA-Z_]\w*$/, Database:/^[a-z](?:[a-z0-9_]*[a-z0-9])?$/, Topic:/^[a-z](?:[a-z0-9.-]*[a-z0-9])?$/,
  }[type] ?? label
  if (typeof resource.name !== "string" || resource.name.length > 63 || !pattern.test(resource.name) ||
      (type === "Database" && resource.name.startsWith("senketsu_"))) fail(at, "invalid or nonliteral resource name")
  return binding
}

function analyze() {
  const root = relative(process.cwd(), realpathSync(directory))
  if (!root || root.startsWith(".") || !/^[a-zA-Z0-9_/-]+$/.test(root)) fail("ROOT", "expected a local workspace package")
  const {app, services, owner} = manifest(root)
  blood("check")
  const callers = (names, kind) => symbols(names, "--callers", "--kind", kind)
    .flatMap(result => result.callers.filter(c => c.kind !== "test" && within(c.file, root)).map(c => ({...c, target:result.target})))
  const refs = callers(Object.keys(types).map(t => `senketsu.${t}`), "types")
  const methods = callers([...actions.keys(), "senketsu.Database.named", "senketsu.Topic.new", "senketsu.Topic.utf8",
    "senketsu.Topic.raw", "senketsu.Topic.exactly_once", "senketsu.Topic.subscription",
    "senketsu.Catalog.resolve", "senketsu.Catalog.client", "senketsu.Catalog.resolve_peer"], "calls")
  const invoked = new Set(methods.map(m => `${m.name}:${m.target}`))
  const sources = names => new Map(symbols(names).map(x => [x.name, x.text]))
  const text = sources(refs.map(c => c.name))
  const bindings = new Map()
  const resources = new Map()
  const key = r => `${r.kind}:${r.kind === "secret" ? r.service + ":" : ""}${r.name.replaceAll("_", "-")}`
  for (const ref of refs) {
    const binding = declaration(ref, ref.target.split(".")[1], text.get(ref.name), owner(ref), root)
    bindings.set(ref.name, binding)
    if (binding.named) continue
    const id = key(binding.resource)
    const prior = resources.get(id)
    if (prior) fail(binding.at, `duplicate resource, first declared at ${prior.at}`)
    resources.set(id, binding)
  }
  const calls = callers(bindings.keys(), "all")
  for (const b of bindings.values()) {
    if (!resources.has(key(b.resource))) fail(b.at, "unresolved named resource")
    if (b.topic) {
      const edge = calls.find(c => c.name === b.symbol && bindings.get(c.target)?.type === "Topic")
      if (!edge) fail(b.at, "unresolved subscription topic")
      b.resource.detail = bindings.get(edge.target).resource.name
    }
  }
  const bodies = sources([...calls, ...methods].map(c => c.name))
  const uses = new Map()
  const sites = []
  const recognized = new Set()
  for (const call of calls) {
    if (bindings.get(call.name)?.topic) continue
    const service = owner(call)
    const binding = bindings.get(call.target)
    const {kind, name, service: owning} = binding.resource
    const symbol = call.target.split(".").at(-1)
    const body = expressions(bodies.get(call.name), location(call))
    const matches = [...body.matchAll(new RegExp(`\\b${symbol}\\b`, "g"))]
    if (!matches.length) fail(location(call), "cannot attribute binding")
    for (const match of matches) {
      const suffix = body.slice(match.index + symbol.length)
      const operation = suffix.match(/^\s*\(\s*\)\s*\.\s*(\w+)\s*\(/)?.[1]
      const target = `senketsu.${binding.type}.${operation}`
      const at = `${call.file}:${call.line + Math.max(0, body.slice(0, match.index).split("\n").length - 2)}`
      if (!actions.has(target) || !invoked.has(`${call.name}:${target}`)) {
        fail(at, "expected a direct tracked operation; pass a restricted handle instead of the resource")
      }
      if (["secret", "subscription", "cron"].includes(kind) && service !== owning) fail(at, "wrong service for scoped operation")
      recognized.add(`${call.name}:${target}`)
      for (const action of actions.get(target)) {
        const use = {service, kind, name, action}
        uses.set(JSON.stringify(use), use)
        sites.push({...use, binding:call.target, operation, at})
      }
    }
  }
  for (const method of methods) {
    if (bindings.has(method.name) || recognized.has(`${method.name}:${method.target}`)) continue
    if (method.target === "senketsu.Catalog.resolve") {
      const service = owner(method)
      const calls = services.find(s => s.name === service).calls
      const body = bodies.get(method.name)
      const targets = [...expressions(body, location(method)).matchAll(/\.resolve\s*\(([^)]*)\)/g)]
      if (targets.length && targets.every(m => {
        const original = body.slice(m.index, m.index + m[0].length)
        const pair = original.match(/^\.resolve\s*\(\s*"([\w-]+)"\s*,\s*"([\w-]+)"\s*\)$/)
        return pair && pair[1] === service && calls.includes(pair[2])
      })) continue
    }
    fail(location(method), "unattributed SDK operation or indirect service lookup")
  }
  const catalog = {app, services, resources:sorted([...resources.values()].map(b => b.resource)), uses:sorted([...uses.values()])}
  if (mode === "--check") {
    const other = JSON.parse(readFileSync(compiled, "utf8"))
    const identity = ({kind, name, service, detail}) => ({kind,name,service,detail:["subscription","topic","cron"].includes(kind) ? detail : ""})
    const model = c => ({
      app:c.app, services:sorted(c.services.map(s => ({name:s.name, calls:(s.calls ?? []).sort()}))),
      resources:sorted(c.resources.map(identity)), uses:sorted(c.uses.map(({service,kind,name,action}) => ({service,kind,name,action}))),
    })
    if (JSON.stringify(model(catalog)) !== JSON.stringify(model(other))) fail(root, "compiled catalog does not match source permissions or ownership")
    return
  }
  if (mode === "--locations") {
    catalog.bindings = sorted([...bindings.values()].map(({symbol, at, named, resource}) => ({symbol, at, named, resource})))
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
