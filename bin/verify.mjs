import { spawnSync } from 'node:child_process'
import { readFileSync, readdirSync } from 'node:fs'

const directory = 'sdk/verification'
const prefix = 'senketsu.proof '
const control = 'senketsu.removing exclusive access permits two create winners'

function requireProof(ok, message) {
  if (!ok) throw new Error(message)
}

function unique(map, key, value) {
  requireProof(!map.has(key), `Duplicate ${key}`)
  map.set(key, value)
}

export function inventory(read = path => readFileSync(path, 'utf8')) {
  const sources = new Map()
  const rules = new Map()
  const models = new Map()
  const tests = new Map()
  const areas = new Set(['boundary', 'broker', 'cache', 'clickhouse', 'configcli', 'configdeploy', 'configduration', 'configlive', 'configschema',
    'declaration', 'delivery', 'environment', 'fixtures', 'ingress', 'lifecycle',
    'objects', 'operator', 'permissions', 'release', 'replicas', 'settings', 'shutdown', 'sql', 'storage', 'telemetry', 'tools', 'workloads'])
  for (const file of readdirSync(directory)) {
    if (file.endsWith('.md')) areas.add(file.slice(0, -3))
    if (file.endsWith('_tests.blood') && file !== 'proof_tests.blood') areas.add(file.slice(0, -12))
  }
  for (const area of areas) {
    const rows = read(`${directory}/${area}.md`).split('\n').filter(line => line.startsWith('|'))
    requireProof(rows.length > 2 && rows[0].includes('Rule') && rows[1].includes('---'), `Missing inventory for ${area}`)
    for (const row of rows.slice(2)) {
      const match = /^\| ([a-z][a-z0-9-]+) \| ([\w./-]+):([1-9]\d*) \| ([^|]+) \|$/.exec(row)
      requireProof(match && match[1].startsWith(`${area}-`), `Malformed rule in ${area}: ${row}`)
      const [, id, path, line] = match
      requireProof(!path.startsWith('/') && !path.includes('..'), `Invalid source for ${id}`)
      if (!sources.has(path)) sources.set(path, read(path).split('\n'))
      requireProof(sources.get(path)[Number(line) - 1]?.trim(), `Missing source for ${id}: ${path}:${line}`)
      unique(rules, id, area)
    }
    let test
    const text = read(`${directory}/${area}_tests.blood`)
    for (const line of text.split('\n')) {
      if (line.startsWith('test ')) {
        const name = /^test "proof ([a-z0-9-]+)" \{$/.exec(line)?.[1]
        test = name && prefix + name
        if (test) unique(tests, test, [])
      }
      const call = /^\s*(assert_inputs|assert_rule<[^()]+>)\("([a-z0-9-]+)", (.+)\)$/.exec(line)
      if (!call) continue
      const [, engine, id, model] = call
      requireProof(test && rules.get(id) === area, `Uninventoried mapping: ${id}`)
      const binding = engine === 'assert_inputs' ? model.slice(model.indexOf(',') + 1) : engine + model
      unique(models, binding.replace(/\s/g, ''), id)
      tests.get(test).push(id)
    }
  }
  const mapped = new Set()
  for (const [test, ids] of tests) {
    requireProof(ids.length && test === prefix + ids[0], `Empty or misnamed test: ${test}`)
    for (const id of ids) {
      requireProof(!mapped.has(id), `Duplicate mapping for ${id}`)
      mapped.add(id)
    }
  }
  requireProof(rules.size > 0, 'Empty rule inventory')
  for (const id of rules.keys()) requireProof(mapped.has(id), `Missing proof for ${id}`)
  return { rules, tests }
}

export function coverage({ rules, tests }, report) {
  requireProof(report.ok === true && report.exit_code === 0 && report.listing === false &&
    report.failed === 0 && report.refused === 0 && report.cached === 0 && report.omitted === 0,
    'Blood did not complete successfully')
  const completed = new Set()
  const proved = new Set()
  let states = 0
  let edges = 0
  for (const { name, cached, refusal, observation } of report.choices) {
    if (!name.startsWith(prefix) && name !== control) continue
    requireProof(!completed.has(name), `Repeated test: ${name}`)
    requireProof(cached === false && refusal === '' && observation?.engine === 'native' &&
      observation.stop === 'Complete' && observation.ran === 1 && observation.budget_reached === false,
      `Not executed to completion: ${name}`)
    completed.add(name)
    if (name === control) continue
    const expected = tests.get(name)
    requireProof(expected, `Unexpected proof test: ${name}`)
    const lines = observation.stderr.trim().split('\n')
    requireProof(lines.length === expected.length, `Expected ${expected.length} proof receipts from ${name}`)
    for (const [index, id] of expected.entries()) {
      const marker = /^Proved ([a-z0-9-]+) ([1-9]\d*) states ([1-9]\d*) edges$/.exec(lines[index])
      requireProof(marker?.[1] === id, `Missing or invalid Proof.Proved receipt: ${id}`)
      requireProof(!proved.has(id), `Repeated proof: ${id}`)
      proved.add(id)
      states += Number(marker[2])
      edges += Number(marker[3])
    }
  }
  for (const name of [control, ...tests.keys()]) requireProof(completed.has(name), `Missing execution: ${name}`)
  requireProof(proved.size === rules.size, `Incomplete coverage: ${proved.size}/${rules.size}`)
  return `Blood verification: ${proved.size}/${rules.size} framework rules proved (100%); ${states} states, ${edges} edges across exact explorations`
}

function run() {
  const mapping = inventory()
  const [blood, mode] = process.argv.slice(2)
  const args = ['--frozen', '--json', 'test', '--show-output', '--all-reaching']
  if (mode !== '--full') args.push('-k', prefix, '-k', control)
  const run = spawnSync(blood, args, {
    env: { ...process.env, BLOOD_NO_VERDICT_CACHE: '1' },
    stdio: ['ignore', 'pipe', 'inherit'],
    encoding: 'utf8',
    maxBuffer: 16 * 1024 * 1024,
  })
  if (run.error) throw run.error
  const report = JSON.parse(run.stdout)
  for (const choice of report.choices ?? []) {
    const result = choice.observation
    if (choice.refusal || result?.stop !== 'Complete') {
      console.error(choice.name, choice.refusal || result?.stop, result?.detail || result?.stderr || '')
    }
  }
  requireProof(run.status === 0, `Blood failed (${run.signal ?? run.status})`)
  const summary = coverage(mapping, report)
  console.log(`Blood tests: ${report.passed} passed, ${report.skipped} skipped`)
  console.log(summary)
}

if (import.meta.main) {
  try {
    run()
  } catch (error) {
    console.error(`Verification failed: ${error.message}`)
    process.exitCode = 1
  }
}
