export function useTask<T, A extends unknown[]>(task: (signal: AbortSignal, ...args: A) => Promise<T>) {
  const data = shallowRef<T>()
  const pending = ref(false)
  const error = ref('')
  let controller: AbortController | undefined

  function cancel() {
    controller?.abort()
    pending.value = false
  }

  async function run(...args: A) {
    cancel()
    controller = new AbortController()
    const { signal } = controller
    pending.value = true
    error.value = ''
    try {
      const result = await task(signal, ...args)
      if (!signal.aborted) {
        data.value = result
        return result
      }
    } catch (cause) {
      if (!signal.aborted) error.value = cause instanceof Error ? cause.message : String(cause)
    } finally {
      if (!signal.aborted) pending.value = false
    }
  }

  onScopeDispose(cancel)
  return { data, pending, error, run, cancel }
}
