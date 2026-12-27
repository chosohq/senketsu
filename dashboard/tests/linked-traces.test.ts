import { expect, test } from 'bun:test'
import type { Trace } from '../app/types'
import { orderSpans, stitchTraces } from '../app/utils/spans'

function segment(id: string, spanId: string, parent: string, started_ms: number, status: number): Trace {
  const service = parent ? 'receipts' : 'orders'
  const method = parent ? 'SUB' : 'POST'
  return {
    id, service, method, started_ms, status, path: '/orders', duration_us: 200,
    spans: [{ id: spanId, parent, service, name: method, kind: parent ? 'consumer' : 'server',
      resource: '', detail: '', start_us: 10, duration_us: 190, ok: status < 400 }],
  }
}

test('out-of-order delivery and retry extend a request without changing its response', () => {
  const retry = segment('a', 'retry', 'request', 1200, 200)
  const unrelated = segment('b', 'other', '', 1150, 200)
  const linked = stitchTraces([
    retry, unrelated, segment('a', 'delivery', 'request', 1100, 503), segment('a', 'request', '', 1000, 201),
  ])
  expect(linked).toHaveLength(2)
  expect(linked[0]).toMatchObject({ method: 'POST', status: 201, duration_us: 200200, request_us: 200, downstream_errors: 1 })
  expect(orderSpans(linked[0]!.spans).map(row => [row.span.id, row.depth, row.span.start_us])).toEqual([
    ['request', 0, 10], ['delivery', 1, 100010], ['retry', 1, 200010],
  ])
  expect(linked[1]).toBe(unrelated)
  expect(retry.spans[0]!.start_us).toBe(10)
})
