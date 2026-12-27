import { spawnSync } from 'node:child_process'
import { createHash, randomUUID } from 'node:crypto'
import { chmodSync, lstatSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { basename, dirname, isAbsolute, resolve } from 'node:path'
import { queueNames } from './subscriptions.mjs'

const [control, operation, action, ...args] = process.argv.slice(2)
const project = basename(control)
const statePath = `${control}/state.json`
const target = process.env.SENKETSU_TARGET
const split = process.env.SENKETSU_LAYOUT === 'split'
const version = 'senketsu.release.v1'
const limit = 1 << 20

class Refusal extends Error {}
function requireThat(valid, message) {
  if (!valid) throw new Refusal(message)
}

function ordered(value) {
  if (Array.isArray(value)) return value.map(ordered)
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.keys(value).sort().map(key => [key, ordered(value[key])]))
  }
  requireThat(typeof value !== 'number' || Number.isSafeInteger(value), 'unsafe manifest number')
  return value
}
const json = value => JSON.stringify(ordered(value))
const digest = bytes => createHash('sha256').update(bytes).digest('hex')
const hash = value => digest(json(value))
const same = (left, right) => json(left) === json(right)
const object = value => value !== null && typeof value === 'object' && !Array.isArray(value)
const exactKeys = (value, keys) => object(value) && same(Object.keys(value).sort(), [...keys].sort())

function run(command, argv, input, message, statuses = [0]) {
  const result = spawnSync(command, argv, { input, encoding: 'utf8', maxBuffer: 16 * limit, stdio: ['pipe', 'pipe', 'pipe'] })
  requireThat(!result.error && statuses.includes(result.status), message)
  return result.stdout
}

function read(path, max = limit) {
  const entry = lstatSync(path)
  requireThat(entry.isFile() && entry.size > 0 && entry.size <= max, 'expected a bounded nonempty regular file')
  const bytes = readFileSync(path)
  requireThat(bytes.length === entry.size, 'file changed while reading')
  return bytes
}

function manifest(path, max) {
  const text = new TextDecoder('utf-8', { fatal: true }).decode(read(path, max))
  run('jq', ['-ne', '--stream', `
    reduce inputs as $e ({};
      ($e[0] | if ($e | length) == 1 then .[:-1] else . end | tojson) as $path
      | if has($path) then error("duplicate") else .[$path] = true end)
    | has("[]")`], text, 'invalid JSON or duplicate key')
  return JSON.parse(text)
}

function write(path, value, mode = 0o600) {
  const temp = `${path}.${randomUUID()}`
  writeFileSync(temp, value, { flag: 'wx', mode: 0o600 })
  chmodSync(temp, mode)
  renameSync(temp, path)
}

function save(state, path = statePath) {
  const bytes = json({ ...state, checksum: hash(state) })
  requireThat(Buffer.byteLength(bytes) <= 16 * limit, 'release state too large')
  write(path, bytes)
}

function protect() {
  requireThat(isAbsolute(control) && args[0], 'expected an absolute state root and release file')
  const release = resolve(args[0])
  const initial = args.length === 3 ? resolve(args[2]) : null
  manifest(release)
  if (initial) manifest(initial, 8 * limit)
  mkdirSync(dirname(control), { recursive: true, mode: 0o700 })
  mkdirSync(control, { mode: 0o700 })
  save({ version, target, project, release, initial, revision: randomUUID(), baseline: null, decision: null, uncertain: false })
  console.log(`Protected ${project} (${target}). Preview the intended action before execution.`)
}

function packageAccess(release, compose, groups, policy, scratch, mounts) {
  const roles = Object.keys(groups)
  const workload = role => split ? role : 'storefront'
  const providers = split ? { api: compose.services.provider, worker: compose.services['worker-provider'] }
    : { api: compose.services.provider }
  const physical = {}
  const permissions = {}
  const identities = {}
  for (const role of roles) {
    const database = compose.services[role === 'worker' ? 'worker-postgres' : 'postgres-provider'].environment.PGUSER
    identities[role] = { database }
  }
  if (target === 'self-hosted') {
    requireThat(exactKeys(release, ['catalog', 'policy']), 'unexpected provider settings on self-hosted release')
    run('bin/senketsu', ['package', 'plan', scratch('catalog', release.catalog), scratch('topology', { groups }), 'development'],
      null, 'invalid self-hosted workload plan')
    return { identities, permissions, physical }
  }
  requireThat(exactKeys(release.identities, roles) && exactKeys(release.grants, roles),
    'specify an identity and grants for every workload')
  const principals = new Set()
  const grants = {}
  const bindings = Object.create(null)
  const placement = {}
  const scopes = JSON.parse(run('jq', ['-n', '-L', 'bin', 'include "object-scopes"; object_scopes'], null, 'object scope map unavailable'))
  if (release.scopes !== undefined) {
    requireThat(object(release.scopes) && Object.keys(release.scopes).every(role => roles.includes(role)),
      'unknown operation binding role')
  }
  for (const [role, service] of Object.entries(providers)) {
    const name = workload(role)
    const principal = release.identities[name]
    const valid = target === 'aws' ? /^arn:aws:iam::[0-9]{12}:role\/[a-zA-Z0-9+=,.@_/-]+[a-zA-Z0-9+=,.@_-]$/
      : /^[a-z][a-z0-9-]*@[a-z][a-z0-9-]*\.iam\.gserviceaccount\.com$/
    requireThat(typeof principal === 'string' && valid.test(principal), 'expected a workload role ARN or service account')
    const key = principal.toLowerCase().replace(/:role\/.*\//, ':role/')
    requireThat(!principals.has(key), 'workloads must not share a principal')
    principals.add(key)
    identities[name].principal = principal
    grants[role] = release.grants[name]
    placement[role] = groups[name]
    service.labels = { ...service.labels, 'io.senketsu.workload': name, 'io.senketsu.principal': principal }
    const volume = service.volumes.find(v => v.target === '/config/bindings.json')
    const input = manifest(volume.source)
    requireThat(!service.environment.SENKETSU_GCS_SIGNER, 'signed delegation is not supported by protected deployments')
    const extra = release.scopes?.[name] ?? {}
    requireThat(object(extra) && Object.keys(extra).every(key => Object.hasOwn(scopes, key) && !Object.hasOwn(input, key)),
      'expected only additional operation bindings')
    const map = { ...input, ...extra }
    for (const [kind, values] of Object.entries(map)) {
      if (['cache', 'database', 'dead_letter'].includes(kind)) continue
      requireThat(object(values), 'invalid resource identifiers')
      for (const [resource, id] of Object.entries(values)) {
        requireThat(!bindings[kind] || !Object.hasOwn(bindings[kind], resource) || bindings[kind][resource] === id,
          'conflicting physical resource identifiers')
        bindings[kind] ??= Object.create(null)
        bindings[kind][resource] = id
        if (['bucket', 'topic', 'subscription', 'secret'].includes(kind)) {
          const owner = policy.permissions.find(p => p.workload === name && p.kind === kind && p.name === resource)?.owner
          requireThat(owner && typeof id === 'string', 'unmatched physical binding')
          physical[kind === 'secret' ? `secret:${owner}:${resource}` : `${kind}:${resource}`] = id
        }
      }
    }
    mounts.set(volume, json(map))
    if (!split) {
      service.environment.SENKETSU_PROVIDER_ROLE = role
      service.environment.SENKETSU_GRANTS = '/config/grants.json'
      service.volumes.push({ type: 'bind', target: '/config/grants.json', read_only: true, bind: {} })
    }
    requireThat(service.environment.SENKETSU_PROVIDER_ROLE === role && service.environment.SENKETSU_TARGET === target &&
      service.environment.SENKETSU_GRANTS === '/config/grants.json' && service.environment.SENKETSU_BINDINGS === volume.target &&
      service.volumes.some(v => v.type === 'bind' && v.target === '/config/grants.json') && volume.type === 'bind',
      'bridge role or target mismatch')
  }
  for (const service of Object.values(providers)) {
    mounts.set(service.volumes.find(v => v.target === '/config/grants.json'), json(grants))
  }
  const topology = scratch('topology', { groups: placement })
  const catalog = scratch('catalog', release.catalog)
  const provider = scratch('bindings', bindings)
  const parameters = [catalog, topology, 'development', target, provider]
  const plan = JSON.parse(run('bin/senketsu', ['package', 'plan', ...parameters], null, 'invalid workload plan or bindings'))
  const result = JSON.parse(run('bin/senketsu', ['package', 'permissions', ...parameters, scratch('grants', grants)],
    null, 'invalid or unauthorized operation grants'))
  for (const [role, service] of Object.entries(providers)) {
    const map = JSON.parse(mounts.get(service.volumes.find(v => v.target === '/config/bindings.json')))
    for (const key of ['database', 'cache', 'dead_letter']) delete map[key]
    const expected = plan.workloads[role].provider_bindings
    for (const key of Object.keys(scopes)) if (!Object.hasOwn(map, key)) delete expected[key]
    requireThat(same(map, expected) && result.roles[role].operations.every(op =>
      !Object.hasOwn(scopes, op.action) || map[op.action]?.[op.name] === op.id), 'bindings must match this workload exactly')
    permissions[workload(role)] = result.roles[role]
  }
  return { identities, permissions, physical }
}

function difference(before, after) {
  const old = new Set(before.map(json))
  return after.filter(row => !old.has(json(row)))
}

function accessRows(policy, access) {
  const rows = []
  for (const [workload, identity] of Object.entries(access.identities)) {
    const role = access.permissions[workload]
    const add = (kind, grant) => rows.push({ workload, identity, kind, grant })
    for (const grant of policy.permissions) if (grant.workload === workload) add('declared', grant)
    for (const op of role?.operations ?? []) add('bridge', op)
    for (const statement of role?.policy?.Statement ?? []) add('aws', statement)
    for (const binding of role?.bindings ?? []) {
      for (const permission of binding.permissions) add('gcp', { resource: binding.resource, permission })
    }
  }
  return rows
}

function policyReview(release, baseline, scratch) {
  const groups = split ? manifest('deploy/isolated/topology.json').groups
    : { storefront: release.catalog.services.map(s => s.name) }
  const workloads = Object.keys(groups).sort().map(name => ({ name, services: [...groups[name]].sort() }))
  const policy = { workloads, ...release.policy }
  const parameters = ['policy', 'check', scratch('policy', policy), '--catalog', scratch('catalog', release.catalog)]
  if (baseline) parameters.push('--baseline', scratch('prior', baseline))
  const check = confirmations => JSON.parse(run('bin/senketsu', [...parameters, ...confirmations],
    null, 'invalid policy, catalog or successful baseline', [0, 1]))
  const report = check([])
  requireThat(report.app === 'storefront' && same(report.workloads, workloads), 'policy must match actual workload placement')
  return { report, groups, confirmed: () => check(report.pending_removals.flatMap(id => ['--confirm-remove', id])) }
}

function prepare(scratch) {
  const { checksum, ...state } = manifest(statePath, 16 * limit)
  requireThat(checksum === hash(state) && state.version === version && state.project === project && state.target === target,
    'invalid project state or target mismatch')
  const [host, count] = args.splice(0, 2)
  const compose = args.splice(0, Number(count)).slice(2)
  const requested = operation === 'execute' ? args[1] : args[0] ?? ''
  requireThat(operation === 'preview' ? !args.length : /^[0-9a-f]{64}$/.test(requested) &&
    (operation === 'approve' || args.length === (operation === 'execute' ? 2 : 1)), 'invalid review arguments')
  const confirmed = []
  if (operation === 'approve') {
    for (let i = 1; i < args.length; i += 2) {
      requireThat(args[i] === '--confirm-remove' && args[i + 1], 'expected --confirm-remove ID')
      confirmed.push(args[i + 1])
    }
  }
  const docker = (...argv) => run('docker', ['--host', host, ...argv], null, 'local Docker inspection failed').trim()
  const daemon = docker('info', '--format', '{{.ID}}')
  requireThat(daemon && (!state.daemon || daemon === state.daemon), 'Docker engine changed')
  const render = argv => JSON.parse(docker('compose', ...argv, '--profile', 'migrate', 'config', '--format', 'json'))
  const config = render(compose)
  requireThat(config.name === project, 'Compose project mismatch')
  const baseline = state.initial ? { policy: manifest(state.initial, 8 * limit) } : state.baseline
  const release = action === 'stop' ? null : manifest(state.release)
  requireThat(action === 'stop' || (object(release) && Object.keys(release).every(key =>
    ['catalog', 'policy', 'identities', 'grants', 'scopes'].includes(key))), 'invalid release descriptor')
  const policy = release && policyReview(release, baseline?.policy, scratch)
  const report = policy?.report
  const mounts = new Map()
  const access = action === 'up' ? packageAccess(release, config, policy.groups, report, scratch, mounts) : null
  const effective = access ? accessRows(report, access) : []
  const prior = baseline?.effective ?? []
  const removals = new Set(report?.pending_removals ?? [])
  const replacements = []
  if (access) {
    const current = queueNames(report.resources)
    const selectors = new Map()
    for (const [pair, name] of queueNames(baseline?.policy.resources ?? [])) {
      selectors.set(`subscription:${name}`, current.has(pair) ? `subscription:${current.get(pair)}` : null)
    }
    for (const [id, old] of Object.entries(baseline?.physical ?? {})) {
      const key = selectors.has(id) ? selectors.get(id) : id
      const after = key ? access.physical[key] ?? null : null
      if (after !== old) {
        removals.add(id)
        replacements.push({ id, before: old, after })
      }
    }
  }
  const staged = new Map()
  const images = {}
  for (const [name, service] of Object.entries(config.services)) {
    service.labels = { ...service.labels, 'io.senketsu.protected': 'true' }
    delete service.build
    if (action === 'stop') continue
    const reference = service.image
    if (!/@sha256:[0-9a-f]{64}$/.test(reference)) {
      service.image = docker('image', 'inspect', '--format', '{{.Id}}', reference)
      requireThat(/^sha256:[0-9a-f]{64}$/.test(service.image), 'expected a local image ID')
    }
    service.pull_policy = 'never'
    images[name] = { reference, pinned: service.image }
    for (const v of service.volumes ?? []) {
      if (v.type !== 'bind' || ['/run/pki', '/run/tls'].includes(v.target)) continue
      const bytes = mounts.get(v) ?? read(v.source)
      requireThat(v.read_only && Buffer.byteLength(bytes) <= limit, 'expected bounded read-only configuration')
      v.source = `${control}/files/${digest(bytes)}`
      staged.set(v.source, bytes)
    }
  }
  if (action === 'up' && split) {
    const pin = image => image.split('@').at(-1)
    requireThat(pin(images.storefront.pinned) !== pin(images.worker.pinned), 'API and worker images resolve to the same identity')
  }
  const infra = structuredClone(config)
  for (const name of ['storefront', 'worker', 'migrate']) {
    if (infra.services[name]) delete infra.services[name].image
  }
  const context = { project, target, host, daemon, layout: split ? 'split' : 'shared',
    region: config.services.provider?.environment.AWS_REGION ?? null,
    ingress: config.services.acme?.environment.SENKETSU_DOMAIN ?? null,
    issuer: config.services.acme?.environment.SENKETSU_ACME_MODE ?? 'off',
    data: process.env.SENKETSU_DATA_MODE ?? 'mtls',
    workers: config.services.worker ? Number(process.env.SENKETSU_WORKERS ?? 1) : 0,
    network: config.networks.private.name, release: hash(release) }
  const proposal = {
    version, ...context, action, images, compose: hash(config), revision: state.revision, baseline: hash(baseline),
    infrastructure: hash({ ...context, infra, effective }), previous: state.uncertain ? '' : baseline?.infrastructure ?? '',
    policy_allowed: !report || report.findings.every(f => f.effect === 'warn'),
    policy: report ?? null, access, grants: access ? { added: difference(prior, effective), removed: difference(effective, prior) } : null,
    replacements, removals: [...removals].sort()
  }
  const decision = operation === 'approve' ? { plan: requested, confirmed } : state.decision
  const result = JSON.parse(run(`${control}/gate`, [], json({ proposal: json(proposal), requested, decision }),
    'Blood admission failed'))
  if (operation === 'preview') {
    const status = !proposal.policy_allowed ? 'denied' : decision?.plan === result.id ? 'approved'
      : decision ? 'stale' : result.requires_approval ? 'proposed' : 'unchanged'
    console.log(JSON.stringify({ ...proposal, id: result.id, requires_approval: result.requires_approval, status }, null, 2))
    return
  }
  requireThat(result.id === requested, 'stale plan: preview again')
  if (operation === 'reject') {
    save({ ...state, revision: randomUUID(), decision: null })
    console.log('Rejected; prior approvals invalidated.')
    return
  }
  requireThat(result.accepted === true, 'policy denial, missing or stale approval, or unmatched removals')
  if (operation === 'approve') {
    save({ ...state, decision })
    console.log(`Approved ${result.id}; execution is separate.`)
    return
  }
  const accepted = policy?.confirmed()
  requireThat(!policy || accepted.ok, 'policy not satisfied')
  requireThat(same(render(['--project-name', project, '-f', scratch('compose', config)]), config),
    'Compose could not reproduce the reviewed configuration')
  mkdirSync(`${control}/files`, { recursive: true, mode: 0o700 })
  for (const [path, bytes] of staged) write(path, bytes, 0o444)
  write(`${control}/compose.json`, json(config))
  const attempted = { ...state, daemon, revision: randomUUID(), decision: null, uncertain: true }
  const next = { ...attempted, uncertain: state.uncertain || action === 'stop' }
  if (action === 'up') {
    next.initial = null
    next.uncertain = false
    next.baseline = { policy: accepted, effective, physical: access.physical, infrastructure: proposal.infrastructure }
  }
  save(next, `${control}/next.json`)
  save(attempted)
}

try {
  if (operation === 'protect') protect()
  else {
    const directory = `${control}/review-${randomUUID()}`
    mkdirSync(directory)
    try {
      prepare((name, value) => {
        const path = `${directory}/${name}.json`
        write(path, json(value))
        return path
      })
    } finally {
      rmSync(directory, { recursive: true })
    }
  }
} catch (error) {
  console.error(`senketsu release: ${error instanceof Refusal ? error.message : 'invalid input, inaccessible file or existing state'}`)
  process.exitCode = 1
}
