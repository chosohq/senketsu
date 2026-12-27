<script setup lang="ts">
import type { Catalog, Trace } from '~/types'

const { traces } = defineProps<{ catalog: Catalog, traces: Trace[], pending: boolean, error: string, now: number, filtered?: boolean }>()
const emit = defineEmits(['retry'])
const longest = computed(() => Math.max(1, ...traces.map(t => t.duration_us)))
</script>

<template>
  <StateMessage v-if="error" :error @retry="emit('retry')" />
  <StateMessage v-else-if="pending" loading text="Loading traces…" />
  <StateMessage v-else-if="!traces.length" icon="i-lucide-activity" :text="filtered ? 'No matching traces.' : 'No requests recorded yet.'">
    <a v-if="!filtered" href="#requests" class="link">Make a request</a>
  </StateMessage>
  <div v-else class="scroll-x">
    <table class="table trace-table">
      <thead><tr><th>Request</th><th>Service</th><th>Status</th><th>Duration</th><th>Spans</th><th>Started</th></tr></thead>
      <tbody>
        <tr v-for="trace in traces" :key="trace.id">
          <td>
            <a :href="hash('traces', trace.id)" class="stretch inline-row" :aria-label="`${trace.method} ${trace.path}`">
              <span class="method" :data-method="trace.method">{{ trace.method }}</span>
              <code class="truncate" :title="trace.path">{{ trace.path }}</code>
            </a>
          </td>
          <td><span class="inline-row"><ServiceIcon :name="trace.service" :catalog />{{ trace.service }}</span></td>
          <td>
            <span class="badge dot" :class="{ failed: trace.status >= 400 }">{{ trace.status }}</span>
            <UIcon v-if="trace.downstream_errors" name="i-lucide-triangle-alert" class="text-error"
              :aria-label="count(trace.downstream_errors, 'downstream error')" />
          </td>
          <td>
            <div class="row">
              <span aria-hidden="true" class="meter"><span :style="{ width: `${trace.duration_us / longest * 100}%` }" /></span>
              {{ duration(trace.duration_us) }}
            </div>
          </td>
          <td>{{ trace.spans.length }}</td>
          <td class="muted" :title="clockTime(trace.started_ms)">{{ ago(trace.started_ms, now) }}</td>
        </tr>
      </tbody>
    </table>
  </div>
</template>

<style scoped>
th:first-child { width: 27%; }
th:nth-child(4) { width: 26%; }
th:last-child, td:last-child { text-align: right; }
.method { min-width: 35px; }
code { max-width: clamp(125px, 14vw, 260px); }
.meter { display: block; flex: 1; min-width: 55px; background: var(--hover); border-radius: 3px; margin-right: 4px; }
.meter span { display: block; height: 4px; min-width: 3px; border-radius: inherit; background: var(--accent); }
@media (max-width: 640px) {
  thead, td:nth-child(5), .meter { display: none; }
  .trace-table, tbody { display: block; }
  tr { padding: 10px 12px; display: grid; grid-template-columns: minmax(0, 1fr) auto auto; align-items: center; gap: 4px 12px; border-top: 1px solid var(--line); }
  td { border: 0 !important; padding: 0 !important; }
  td:first-child { grid-column: span 2; }
  td:nth-child(2) { grid-row: 2; overflow: hidden; }
  td:nth-child(3) { text-align: right; }
  td:nth-child(4), td:last-child { font-size: 11px; }
  .stretch { max-width: 100%; }
  code { max-width: none; }
}
</style>
