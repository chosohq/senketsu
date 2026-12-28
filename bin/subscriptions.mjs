export function subscriptionDeclaration(body, binding, fail) {
  const sub = body.match(/^([\w.]+)\(\)\.subscription\("([\w-]+)"\)([\s\S]*)$/)
  if (!sub) fail(binding.at, "invalid or nonliteral resource name")
  const [, topic, name, options] = sub
  binding.topic = topic
  binding.resource.name = name
  if (!options) return
  const literal = options.match(/^\s*\.max_concurrency\(\s*(\d(?:_?\d)*)\s*\)$/)
  const limit = literal && Number(literal[1].replaceAll("_", ""))
  if (!limit || limit > 2147483647) {
    fail(binding.at, "ENC0008: max_concurrency must be set once to an integer literal between 1 and 2147483647")
  }
  binding.resource.max_concurrency = limit
}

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
