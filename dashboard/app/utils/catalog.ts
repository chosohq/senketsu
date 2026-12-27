import type { Catalog, Endpoint, GroupBy, Resource, Service } from '~/types'

export const sections = [
  { key: 'overview', label: 'Overview', icon: 'i-lucide-house' },
  { key: 'requests', label: 'Requests', icon: 'i-lucide-send' },
  { key: 'traces', label: 'Traces', icon: 'i-lucide-activity' },
  { key: 'catalog', label: 'Service catalog', icon: 'i-lucide-library' },
  { key: 'compute', label: 'Compute', icon: 'i-lucide-cpu' },
  { key: 'databases', label: 'Databases', icon: 'i-lucide-database' },
  { key: 'buckets', label: 'Buckets', icon: 'i-lucide-folder-open' },
  { key: 'pubsub', label: 'Pub/Sub', icon: 'i-lucide-radio' },
  { key: 'caches', label: 'Caches', icon: 'i-lucide-zap' },
  { key: 'cron', label: 'Cron jobs', icon: 'i-lucide-clock' },
  { key: 'secrets', label: 'Secrets', icon: 'i-lucide-key-round' },
  { key: 'config', label: 'Config', icon: 'i-lucide-sliders-horizontal' },
] as const

export type Section = typeof sections[number]
export type Page = Section['key']

export const resourcePage = {
  database: 'databases', bucket: 'buckets', cache: 'caches',
  topic: 'pubsub', subscription: 'pubsub', cron: 'cron', secret: 'secrets', config: 'config',
} as const satisfies Record<Resource['kind'], Page>

export const sectionFor = (page: Page) => sections.find(section => section.key === page)!
export const hash = (page: Page, ...parts: string[]) => `#${[page, ...parts].map(encodeURIComponent).join('/')}`
export const requestLink = (route: Endpoint) => hash('requests', route.service, route.method, route.path)
export const resourceLink = (item: Resource) => hash(resourcePage[item.kind], resourceName(item), item.service, item.kind)
export const resourceDetail = (item: Resource) => item.kind === 'secret' ? 'Value hidden' : item.detail

export function parseHash(fragment: string) {
  const [key, ...params] = fragment.slice(1).split('/').map((part) => {
    try { return decodeURIComponent(part) } catch { return part }
  })
  return { section: sections.find(section => section.key === key) ?? sections[0], params }
}

export function publicRoutes(catalog: Catalog): Endpoint[] {
  return catalog.services.flatMap(service => service.routes
    .filter(route => route.public).map(route => ({ ...route, service: service.name })))
}

export function entities(catalog: Catalog): Service[] {
  const services = [...catalog.services].sort((a, b) => a.name.localeCompare(b.name))
  const routes = publicRoutes(catalog)
  if (routes.length) {
    const calls = [...new Set(routes.map(route => route.service))]
    services.unshift({
      name: 'api', gateway: true, routes, calls, domain: '', folder: '',
      description: `Routes to ${calls.join(', ')}`,
    })
  }
  return services
}

export function groupServices(services: Service[], by: GroupBy) {
  const groups = new Map<string, Service[]>()
  for (const service of services) {
    const name = by === 'none' ? '' : service[by]
    if (!groups.has(name)) groups.set(name, [])
    groups.get(name)!.push(service)
  }
  return [...groups].sort(([a], [b]) => Number(!a) - Number(!b) || a.localeCompare(b))
}

export function findResource(items: Resource[], [name, service, kind]: string[]) {
  const matches = items.filter(r => (!kind || kind === r.kind) && (r.name === name || resourceName(r) === name))
  if (matches.filter(r => r.kind === 'subscription').length > 1) return
  const targets = service ? matches.filter(r => service === r.service) : matches
  return targets.length === 1 ? targets[0] : undefined
}

export function selectedQueue(items: Resource[], params: string[]) {
  const selected = findResource(items, params)
  if (selected?.kind === 'subscription') return selected
  if (params.length && !selected) return
  const queues = items.filter(r => r.kind === 'subscription' && (!selected || r.detail === selected.name))
  return queues.length === 1 ? queues[0] : undefined
}

export const resourceName = (item: Resource) => item.kind === 'subscription' ? `${item.detail}.${item.name}` : item.name
