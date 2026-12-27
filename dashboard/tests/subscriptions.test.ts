import { expect, test } from 'bun:test'
import { findResource, parseHash, resourceLink, selectedQueue } from '../app/utils/catalog'

test('queue links and selection keep the resolved topic, even under one owner', () => {
  const created = { name: 'notify', kind: 'subscription', service: 'mail', detail: 'orders.created' } as const
  const paid = { ...created, detail: 'orders.paid' }
  const topic = { name: paid.detail, kind: 'topic', service: 'orders', detail: 'json:standard' } as const
  const items = [created, paid, topic]
  for (const queue of [created, paid]) {
    const params = parseHash(resourceLink(queue)).params
    expect(selectedQueue(items, params)).toBe(queue)
    expect(findResource(items, params)).toBe(queue)
  }
  expect(selectedQueue(items, parseHash(resourceLink(topic)).params)).toBe(paid)
  expect(selectedQueue(items, [])).toBeUndefined()
  expect(selectedQueue(items, ['notify', 'mail', 'subscription'])).toBeUndefined()
  expect(selectedQueue(items, ['other.notify'])).toBeUndefined()
  expect(selectedQueue([paid], ['notify', 'mail', 'subscription'])).toBe(paid)
  expect(selectedQueue([paid], [])).toBe(paid)
})
