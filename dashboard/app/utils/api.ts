export async function dev<T>(path: string, signal: AbortSignal, body?: object): Promise<T> {
  const response = await fetch(`/dev/${path}`, {
    signal,
    cache: 'no-store',
    redirect: 'error',
    ...(body && {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Senketsu': 'dashboard' },
      body: path.startsWith('cron/') ? '' : JSON.stringify(body),
    }),
  })
  const text = await response.text()
  let result
  try {
    result = JSON.parse(text)
  } catch {
    if (response.ok && !path.startsWith('cron/')) throw new Error(`Invalid response from /dev/${path}`)
  }
  if (!response.ok || result?.error) throw new Error(result?.error || text || `${response.status} ${response.statusText}`)
  return result
}
