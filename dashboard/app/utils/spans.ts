import type { Span, Trace } from '~/types'
import { resourcePage, sectionFor } from './catalog'

export function spanIcon(span: Span) {
  if (/pubsub|consumer|producer/i.test(span.kind)) return 'i-lucide-radio'
  if (/sql|postgres|database|^db/i.test(span.kind)) return 'i-lucide-database'
  if (/http|rpc|request|route|server|api/i.test(span.kind)) return 'i-lucide-globe'
  if (span.kind === 'log') return 'i-lucide-text-align-start'
  const kind = span.kind as keyof typeof resourcePage
  return Object.hasOwn(resourcePage, kind) ? sectionFor(resourcePage[kind]).icon : 'i-lucide-circle-dot'
}

export function stitchTraces(entries: Trace[]): Trace[] {
  const groups = new Map<string, Trace[]>()
  for (const entry of entries) {
    const group = groups.get(entry.id)
    if (group) group.push(entry)
    else groups.set(entry.id, [entry])
  }
  return Array.from(groups.values(), (group) => {
    const first = group[0]!
    if (group.length === 1) return first
    group.sort((a, b) => a.started_ms - b.started_ms)
    const root = group.find(entry => !entry.spans[0]?.parent) ?? group[0]!
    const start = group[0]!.started_ms
    const spans = group.flatMap(entry => entry.spans.map(span => ({
      ...span, start_us: (entry.started_ms - start) * 1000 + span.start_us,
    })))
    const end = spans.reduce((max, span) => Math.max(max, span.start_us + span.duration_us), root.duration_us)
    return {
      ...root, spans, started_ms: start, duration_us: end, request_us: root.duration_us,
      downstream_errors: group.filter(entry => entry !== root && entry.status >= 400).length,
    }
  })
}

export function orderSpans(spans: Span[]) {
  const children = new Map<string, Span[]>()
  for (const span of spans) {
    if (!children.has(span.parent)) children.set(span.parent, [])
    children.get(span.parent)!.push(span)
  }
  const ordered: { span: Span, depth: number, branch: boolean }[] = []
  const visited = new Set<Span>()
  function visit(span: Span, depth: number) {
    if (visited.has(span)) return
    visited.add(span)
    ordered.push({ span, depth, branch: children.has(span.id) })
    children.get(span.id)?.forEach(child => visit(child, depth + 1))
  }
  children.get('')?.forEach(root => visit(root, 0))
  spans.forEach(span => visit(span, 0))
  return ordered
}
