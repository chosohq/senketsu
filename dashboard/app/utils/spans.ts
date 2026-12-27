import type { Span } from '~/types'
import { resourcePage, sectionFor } from './catalog'

export function spanIcon(span: Span) {
  if (/sql|postgres|database|^db/i.test(span.kind)) return 'i-lucide-database'
  if (/http|rpc|request|route|server|api/i.test(span.kind)) return 'i-lucide-globe'
  if (span.kind === 'log') return 'i-lucide-text-align-start'
  const kind = span.kind as keyof typeof resourcePage
  return Object.hasOwn(resourcePage, kind) ? sectionFor(resourcePage[kind]).icon : 'i-lucide-circle-dot'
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
