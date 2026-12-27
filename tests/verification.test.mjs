import { expect, test } from 'bun:test'
import { readFileSync } from 'node:fs'
import { coverage, inventory } from '../bin/verify.mjs'

const first = 'storage-create-race'
const filename = 'sdk/verification/storage_tests.blood'
const mapping = inventory()
const mutate = change => () => inventory(path => {
  const text = readFileSync(path, 'utf8')
  return path === filename ? change(text) : text
})

test('the inventory is independent of the model declarations', () => {
  expect(mutate(text => text.replace(/^test "proof storage-create-race"[^]*?\n\}\n/m, ''))).toThrow(`Missing proof for ${first}`)
  expect(mutate(text => text.replace('"storage-name",', `"${first}",`))).toThrow(`Duplicate mapping for ${first}`)
  expect(mutate(text => text.replace('ConditionalRace { replace: true }', 'ConditionalRace {}'))).toThrow('Duplicate')
})

function run() {
  const choices = [...mapping.tests, ['senketsu.removing exclusive access permits two create winners', []]]
    .map(([name, ids]) => ({
      name, refusal: '', cached: false,
      observation: {
        engine: 'native', stop: 'Complete', ran: 1, budget_reached: false,
        stderr: ids.map(id => `Proved ${id} 3 states 2 edges\n`).join(''),
      },
    }))
  return { ok: true, listing: false, exit_code: 0, failed: 0, refused: 0, cached: 0, omitted: 0, choices }
}

test('a listed, skipped, failed, cached or missing execution is not a proof', () => {
  const report = run()
  expect(coverage(mapping, report)).toContain(`${mapping.rules.size}/${mapping.rules.size}`)
  for (const patch of [{ listing: true }, { failed: 1 }, { omitted: 1 }, { refused: 1 }, { cached: 1 }]) {
    expect(() => coverage(mapping, { ...report, ...patch })).toThrow()
  }
  for (const patch of [{ stop: 'Skipped' }, { ran: 0 }, { budget_reached: true }, { engine: 'vm' }]) {
    const result = run()
    Object.assign(result.choices[0].observation, patch)
    expect(() => coverage(mapping, result)).toThrow('Not executed')
  }
  report.choices.shift()
  expect(() => coverage(mapping, report)).toThrow('Missing execution')
})

test('even a completed native test needs a unique exact receipt for each rule', () => {
  for (const verdict of ['Bounded', 'Sampled', 'Violated', 'Unknown', '']) {
    const report = run()
    const observation = report.choices[0].observation
    observation.stderr = observation.stderr.replace('Proved', verdict)
    expect(() => coverage(mapping, report)).toThrow('Proof.Proved')
  }
  const report = run()
  report.choices[0].observation.stderr = ''
  expect(() => coverage(mapping, report)).toThrow()
  const duplicate = run()
  duplicate.choices.push(duplicate.choices[0])
  expect(() => coverage(mapping, duplicate)).toThrow('Repeated test')
})
