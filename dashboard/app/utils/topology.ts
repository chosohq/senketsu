import { MarkerType, type Edge, type Node } from '@xyflow/vue'
import type { GroupBy, Service } from '~/types'
import { groupServices } from './catalog'

type Cluster = { name: string, members: Service[] }
export type ClusterNode = Node<Cluster, 'cluster'>

export function topology(services: Service[], by: GroupBy) {
  const groups = groupServices(services, by).flatMap(([name, members]) =>
    name ? [{ name, members }] : members.map(service => ({ name, members: [service] })))
  const nodes: ClusterNode[] = groups.map((data, index) => ({
    id: String(index), data, type: 'cluster', position: { x: 0, y: 0 },
    width: data.name ? 204 : 170, height: data.name ? 42 + 36 * data.members.length : 40,
  }))
  const owner = new Map<string, ClusterNode>()
  for (const node of nodes) {
    for (const service of node.data.members) if (!service.gateway) owner.set(service.name, node)
  }
  const incoming = new Map(nodes.map(n => [n, 0]))
  const outgoing = new Map(nodes.map(n => [n, new Set<ClusterNode>()]))
  for (const node of nodes) {
    const targets = outgoing.get(node)!
    for (const call of node.data.members.flatMap(service => service.calls)) {
      const target = owner.get(call)
      if (target && target !== node && !targets.has(target)) {
        targets.add(target)
        incoming.set(target, incoming.get(target)! + 1)
      }
    }
  }

  const rank = new Map<ClusterNode, number>()
  const remaining = new Set(nodes)
  const gateway = nodes.find(node => node.data.members[0]?.gateway)
  let layer = gateway ? [gateway] : nodes.filter(n => !incoming.get(n))
  let x = 0
  let top = 0
  let column = 0
  while (remaining.size) {
    if (!layer.length) layer = [[...remaining].reduce((a, b) => incoming.get(a)! <= incoming.get(b)! ? a : b)]
    let y = -(layer.reduce((sum, n) => sum + n.height! + 30, -30)) / 2
    top = Math.min(top, y)
    const next: ClusterNode[] = []
    for (const node of layer) {
      node.position = { x, y }
      rank.set(node, column)
      y += node.height! + 30
      remaining.delete(node)
      for (const target of outgoing.get(node)!) incoming.set(target, incoming.get(target)! - 1)
    }
    x += Math.max(...layer.map(n => n.width!)) + 76
    column++
    for (const node of remaining) if (!incoming.get(node)) next.push(node)
    layer = next
  }

  const edges: Edge[] = []
  const arrow = { type: MarkerType.ArrowClosed, color: 'var(--muted)', width: 16, height: 16 }
  for (const [node, targets] of outgoing) {
    for (const target of targets) {
      const distance = rank.get(target)! - rank.get(node)!
      const both = outgoing.get(target)!.has(node)
      if (both && distance < 0) continue
      const [from, to] = distance < 0 ? [target, node] : [node, target]
      const skip = Math.abs(distance) > 1
      edges.push({
        id: `${node.id}-${target.id}`, source: from.id, target: to.id,
        type: skip ? 'bridge' : 'default',
        data: skip ? { lane: top -= 18 } : undefined,
        class: node === gateway ? 'gateway-route' : '',
        markerStart: both || distance < 0 ? arrow : undefined,
        markerEnd: node === gateway ? { ...arrow, color: 'var(--accent)' } : distance > 0 ? arrow : undefined,
      })
    }
  }
  return { nodes, edges }
}
