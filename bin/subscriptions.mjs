export function queueNames(resources) {
  const queues = resources.filter(r => r.kind === "subscription")
  const groups = Map.groupBy(queues, r => r.name)
  const names = new Map()
  for (const {name, detail} of queues) {
    const key = `${detail}.${name}`
    names.set(key, groups.get(name).length === 1 ? name : key)
  }
  return names
}
