import { useDocumentVisibility, useIntervalFn } from '@vueuse/core'
import type { Trace } from '~/types'

export function useLiveTraces() {
  const visibility = useDocumentVisibility()
  const paused = ref(false)
  const now = ref(Date.now())
  const { data, pending, error, run, cancel } = useTask(signal => dev<Trace[]>('traces', signal))
  const traces = computed(() => stitchTraces(data.value ?? []))

  async function refresh() {
    if (pending.value || visibility.value !== 'visible') return
    if (await run()) now.value = Date.now()
  }

  const timer = useIntervalFn(refresh, 4000, { immediate: false, immediateCallback: true })
  watch([visibility, paused], ([state, stopped]) => {
    if (state === 'visible' && !stopped) timer.resume()
    else {
      timer.pause()
      cancel()
    }
  }, { immediate: true })

  return { traces, pending: computed(() => pending.value && !data.value), error, paused, refresh, now }
}
