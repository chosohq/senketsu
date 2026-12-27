<script setup lang="ts">
import type { Catalog, Trace } from '~/types'
const { id } = defineProps<{ id: string, catalog: Catalog }>()
const { data: trace, error, pending, run } = useTask(async (signal) => {
  const entries = await dev<Trace[]>('traces', signal)
  return entries.find(item => item.id === id)
})
const prompt = computed(() => `Analyze this Senketsu trace, identify any errors or bottlenecks, and suggest next steps.\n\n${pretty(trace.value)}`)
run()
</script>

<template>
  <StateMessage v-if="pending" loading text="Loading trace…" />
  <StateMessage v-else-if="error" :error @retry="run()" />
  <PageHeader v-else-if="!trace" title="Trace unavailable" subtitle="This trace is no longer in local history.">
    <UButton to="#traces" external variant="outline" color="neutral" label="All traces" />
  </PageHeader>
  <template v-else>
    <PageHeader :title="`${trace.method} ${trace.path}`">
      <template #subtitle>
        <div class="toolbar">
          <span class="badge dot" :class="{ failed: trace.status >= 400 }">{{ trace.status }}</span>
          <span>{{ duration(trace.duration_us) }}</span> ·
          <span>{{ clockTime(trace.started_ms) }} ({{ ago(trace.started_ms) }})</span> ·
          <span>{{ count(trace.spans.length, 'span') }}</span>
        </div>
      </template>
      <a class="link" href="#traces">All traces</a>
      <code>{{ id.slice(0, 8) }}…</code><CopyButton :value="id" title="Copy trace ID" />
      <CopyButton :value="prompt" label="Copy agent prompt" />
    </PageHeader>
    <TraceWaterfall v-if="trace.spans.length" :trace :catalog />
    <StateMessage v-else text="No recorded spans." />
  </template>
</template>
