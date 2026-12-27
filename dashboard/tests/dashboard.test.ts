import { expect, test } from 'bun:test'
import type { Catalog, Service, Span } from '../app/types'
import { entities, parseHash, publicRoutes, requestLink, resourceDetail } from '../app/utils/catalog'
import { csvText, projectRows } from '../app/utils/database'
import { orderSpans } from '../app/utils/spans'
import { topology } from '../app/utils/topology'

function service(name: string, calls: string[]): Service {
  return { name, calls, routes: [], description: '', domain: '', folder: '' }
}

const catalog: Catalog = {
  app: 'shop',
  services: [
    { ...service('orders', ['pricing']), routes: [{ method: 'GET', path: '/orders/{id}', public: true }] },
    { ...service('pricing', []), routes: [{ method: 'POST', path: '/quote', public: false }] },
  ],
  resources: [],
}

test('public endpoint links round-trip existing encoded hash paths', () => {
  const routes = publicRoutes(catalog)
  expect(routes).toHaveLength(1)
  const link = requestLink(routes[0]!)
  expect(link).toBe('#requests/orders/GET/%2Forders%2F%7Bid%7D')
  expect(parseHash(link).params).toEqual(['orders', 'GET', '/orders/{id}'])
  expect(parseHash('#unknown/%').section.key).toBe('overview')
})

test('secret details stay out of the interface', () => {
  expect(resourceDetail({ kind: 'secret', service: 'orders', name: 'Token', detail: 'metadata' })).toBe('Value hidden')
})

test('the gateway connects only to exposed services and grouped internal calls stay inside the group', () => {
  const services = entities(catalog)
  const graph = topology(services, 'none')
  expect(graph.nodes).toHaveLength(3)
  expect(graph.edges.map(edge => [edge.source, edge.target])).toEqual([['0', '1'], ['1', '2']])
  const grouped = topology(services.map(s => ({ ...s, domain: s.gateway ? '' : 'shop' })), 'domain')
  expect(grouped.nodes).toHaveLength(2)
  expect(grouped.edges).toHaveLength(1)
})

test('cycles, reciprocal calls, and filtered targets produce a finite graph', () => {
  const graph = topology([
    service('a', ['b', 'missing']), service('b', ['a', 'c']), service('c', ['a']),
  ], 'none')
  expect(graph.edges).toHaveLength(3)
  expect(graph.edges.filter(edge => edge.markerStart && edge.markerEnd)).toHaveLength(1)
  expect(new Set(graph.nodes.map(node => node.position.x)).size).toBe(3)
})

test('the span tree orders children after parents and keeps orphaned spans', () => {
  const spans = [{ id: 'b', parent: 'a' }, { id: 'a', parent: '' }, { id: 'c', parent: 'missing' }] as Span[]
  expect(orderSpans(spans).map(row => [row.span.id, row.depth])).toEqual([['a', 0], ['b', 1], ['c', 0]])
})

test('only visible cells are searched and exported, quoting CSV metacharacters and formula prefixes', () => {
  const grid = { columns: ['name', 'hidden', 'notes'], rows: [['=A1', 'private', 'a,"b"'], ['Lee', 'other', null]] }
  const hidden = new Set([1])
  expect(projectRows(grid, hidden, 'private').rows).toHaveLength(0)
  expect(csvText(projectRows(grid, hidden, 'a1'))).toBe('"name","notes"\r\n"\'=A1","a,""b"""')
})
