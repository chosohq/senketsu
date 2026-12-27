<script setup lang="ts">
import { useDocumentVisibility, useIntervalFn } from '@vueuse/core'

type View = 'history' | 'queue' | 'failed'
type Change = 'pause' | 'resume' | 'release'
type Entry = { id: string, state: string, attempt: number, at_ms: number, bytes: number, trace_id: string }
type Snapshot = {
  paused: boolean, can_control: boolean, waiting: number, active: number, failed: number,
  topic: string, subscription: string, entries: Entry[],
  release?: 'woken' | 'requeued' | 'discarded',
}

const { name, topic } = defineProps<{ name: string, topic: string }>()
const tabs = [
  { label: 'History', value: 'history' }, { label: 'Queue', value: 'queue' }, { label: 'Dead letters', value: 'failed' },
]
const view = ref<View>('history')
const message = ref('')
const confirm = ref('')
const now = ref(Date.now())
const visibility = useDocumentVisibility()
const toast = useToast()
const target = `${topic}.${name}`
const path = `pubsub/${encodeURIComponent(target)}`
async function inspect(signal: AbortSignal, action: View | 'show' | Change, id: string) {
  const snapshot = await dev<Snapshot>(path, signal, { action, id })
  if (snapshot.topic !== topic || snapshot.subscription !== name) throw new Error('Queue identity mismatch')
  return snapshot
}
const { data, pending, error, run } = useTask(async (signal, tab: View, id: string) => {
  const snapshot = await inspect(signal, id ? 'show' : tab, id)
  return { ...snapshot, tab, id }
})
const mutation = useTask((signal, action: Change, id: string) => inspect(signal, action, id))
const changing = mutation.pending
const rows = computed(() => data.value?.tab === view.value && data.value.id === message.value ? data.value.entries : [])
function releasable(row: Entry) {
  return !message.value && data.value?.can_control && (
    (view.value === 'failed' && row.state === 'failed')
    || (view.value === 'queue' && row.state === 'delayed' && row.attempt > 0)
  )
}
const showActions = computed(() => rows.value.some(releasable))
const selected = computed(() => rows.value.find(row => row.id === confirm.value && releasable(row)))
const releaseSummary = computed(() => selected.value?.state === 'delayed'
  ? 'End the retry delay without changing queue position or retention. Attempts will reset.'
  : 'Return this dead letter to the back of its key with fresh attempts and retention.')
const empty = computed(() => ({
  history: 'No events recorded yet.', queue: 'No outstanding deliveries.', failed: 'No failed deliveries to release.',
})[view.value])

async function refresh() {
  if (await run(view.value, message.value)) now.value = Date.now()
}
async function change(action: Change, id = '') {
  if (changing.value || !data.value?.can_control) return
  if (action === 'release' && (!id || selected.value?.id !== id)) return
  const updated = await mutation.run(action, id)
  confirm.value = ''
  if (updated) {
    if (action === 'release') {
      const titles = {
        woken: `Message ${id} ready to retry`,
        requeued: `Message ${id} requeued`,
        discarded: `Message ${id} discarded by the current filter`,
      }
      toast.add({
        title: updated.release ? titles[updated.release] : 'Refresh to check the release outcome',
        color: updated.release === 'discarded' ? 'warning' : 'neutral',
      })
    } else {
      toast.add({ title: updated.paused ? 'Delivery paused' : 'Delivery resumed', icon: 'i-lucide-check' })
    }
  }
  await refresh()
}
watch([view, message], refresh, { immediate: true })
watch(selected, row => { if (!row) confirm.value = '' })
useIntervalFn(() => {
  if (!pending.value && !changing.value && !confirm.value && visibility.value === 'visible') refresh()
}, 4000)
</script>

<template>
  <section class="panel divided">
    <div class="panel-head">
      <div class="row">
        <h2>{{ target }}</h2>
        <span v-if="data" class="badge dot" :class="{ paused: data.paused }">{{ data.paused ? 'Paused' : 'Active' }}</span>
      </div>
      <div class="toolbar">
        <UButton v-if="data?.can_control" color="neutral" variant="outline"
          :icon="data.paused ? 'i-lucide-play' : 'i-lucide-pause'" :loading="changing"
          :label="data.paused ? 'Resume delivery' : 'Pause delivery'" @click="change(data.paused ? 'resume' : 'pause')" />
        <small v-else-if="data" class="muted">Read only</small>
        <UButton color="neutral" variant="ghost" aria-label="Refresh subscription" icon="i-lucide-refresh-cw"
          :loading="pending" :disabled="changing" @click="refresh()" />
      </div>
    </div>
    <dl v-if="data" class="summary">
      <div><dt>Waiting</dt><dd>{{ data.waiting }}</dd></div>
      <div><dt>In flight</dt><dd>{{ data.active }}</dd></div>
      <div><dt>Dead letters</dt><dd :class="{ 'text-error': data.failed }">{{ data.failed }}</dd></div>
    </dl>
    <p v-if="data?.paused" class="panel-body muted">New messages will wait. Deliveries already in flight can finish.</p>
    <div>
      <div class="panel-head">
        <UButton v-if="message" color="neutral" variant="outline" icon="i-lucide-arrow-left"
          :label="`Message ${message}`" @click="message = ''" />
        <UTabs v-else v-model="view" :items="tabs" :content="false" aria-label="Subscription view" />
        <small class="muted">{{ view === 'queue' && !message ? 'First' : 'Latest' }} 50 · Updates every 4s</small>
      </div>
      <StateMessage v-if="mutation.error.value" :error="mutation.error.value" />
      <StateMessage v-if="error" :error @retry="refresh()" />
      <StateMessage v-else-if="!data" loading text="Loading deliveries…" />
      <StateMessage v-else-if="!rows.length" :text="pending ? 'Loading…' : empty" />
      <div v-else class="scroll-x">
        <table class="table">
          <thead><tr>
            <th>Message</th><th>State</th><th>Attempt</th><th>Size</th>
            <th>{{ message ? 'Observed' : view === 'history' ? 'Recorded' : 'Published' }}</th><th>Trace</th>
            <th v-if="showActions">Action</th>
          </tr></thead>
          <tbody>
            <tr v-for="(row, index) in rows" :key="`${row.id}:${row.at_ms}:${index}`">
              <td>
                <code v-if="message">{{ row.id }}</code>
                <button v-else class="link mono" :aria-label="`Show history of message ${row.id}`" @click="message = row.id">{{ row.id }}</button>
              </td>
              <td>
                <span class="badge dot state-badge" :class="row.state">{{ row.state }}</span>
              </td>
              <td>{{ row.attempt || '—' }}</td>
              <td>{{ row.bytes }} B</td>
              <td class="muted" :title="new Date(row.at_ms).toLocaleString()">{{ ago(row.at_ms, now) }}</td>
              <td>
                <a v-if="row.trace_id" class="inline-row link mono" :href="hash('traces', row.trace_id)" :title="row.trace_id">
                  {{ row.trace_id.slice(0, 8) }}<UIcon name="i-lucide-arrow-up-right" />
                </a>
                <span v-else class="muted">—</span>
              </td>
              <td v-if="showActions">
                <UButton v-if="releasable(row)" color="neutral" variant="outline" icon="i-lucide-rotate-ccw" label="Release"
                  :disabled="changing" @click="confirm = row.id" />
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    <LazyUModal v-if="selected" open :title="`Release message ${confirm} on ${target}?`"
      :description="`${releaseSummary} If the current filter excludes this message, it will be discarded instead.`"
      @update:open="confirm = ''">
      <template #footer>
        <UButton label="Cancel" color="neutral" variant="outline" @click="confirm = ''" />
        <UButton label="Release message" :loading="changing" @click="change('release', confirm)" />
      </template>
    </LazyUModal>
  </section>
</template>

<style scoped>
.summary { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); }
.summary > div { padding: 12px 15px; }
.summary > div + div { border-left: 1px solid var(--line); }
dt { font-size: 12px; }
dd { font-size: 21px; font-weight: 570; font-variant-numeric: tabular-nums; }
.paused, .retried, .delayed { --dot: #ce9228; }
.state-badge { text-transform: capitalize; }
.published, .claimed, .waiting { --dot: var(--muted); }
.released, .active { --dot: #5481db; }
.expired, .discarded { --dot: var(--red); }
button.link:hover { text-decoration: underline; }
.link .iconify { font-size: 13px; }
</style>
