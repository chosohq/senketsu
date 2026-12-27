export const count = (n: number, name: string) => `${n} ${name}${n === 1 ? '' : 's'}`
export const matches = (query: string, ...values: unknown[]) =>
  values.join(' ').toLowerCase().includes(query.trim().toLowerCase())
export const pretty = (value: unknown) => JSON.stringify(value, null, 2)
export const clockTime = (ms: number) => `${new Date(ms).toTimeString().slice(0, 8)}.${String(ms % 1000).padStart(3, '0')}`

export function duration(us: number) {
  if (!us) return '0s'
  if (us < 1000) return `${Math.round(us)}µs`
  if (us < 1000000) return `${Number((us / 1000).toPrecision(3))}ms`
  return `${Number((us / 1000000).toPrecision(3))}s`
}

export function ago(ms: number, now = Date.now()) {
  const seconds = Math.floor((now - ms) / 1000)
  if (seconds < 1) return 'just now'
  if (seconds < 60) return `${seconds}s ago`
  if (seconds < 3600) return `${Math.floor(seconds / 60)}m ago`
  if (seconds < 86400) return `${Math.floor(seconds / 3600)}h ago`
  return new Date(ms).toLocaleDateString()
}
