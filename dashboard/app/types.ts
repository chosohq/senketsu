export interface Route {
  method: string
  path: string
  public: boolean
}

export interface Endpoint extends Route {
  service: string
}

export interface Service {
  name: string
  description: string
  domain: string
  folder: string
  calls: string[]
  routes: Route[]
  gateway?: boolean
}

export interface Resource {
  name: string
  kind: 'database' | 'bucket' | 'cache' | 'topic' | 'subscription' | 'cron' | 'secret' | 'config'
  service: string
  detail: string
}

export interface Catalog {
  app: string
  services: Service[]
  resources: Resource[]
}

export interface Span {
  id: string
  parent: string
  service: string
  kind: string
  resource: string
  name: string
  detail: string
  start_us: number
  duration_us: number
  ok: boolean
}

export interface Trace {
  id: string
  service: string
  method: string
  path: string
  started_ms: number
  duration_us: number
  status: number
  spans: Span[]
  request_us?: number
  downstream_errors?: number
}

export type GroupBy = 'domain' | 'folder' | 'none'
