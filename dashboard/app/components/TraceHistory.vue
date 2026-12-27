<script setup lang="ts">
import type { Catalog } from '~/types'
const { catalog } = defineProps<{ catalog: Catalog }>()
const { traces, paused, pending, error, refresh, now } = useLiveTraces()
const query = ref('')
const service = ref('All services')
const status = ref('All statuses')
const services = ['All services', ...catalog.services.map(item => item.name)]
const statuses = ['All statuses', 'Successful', 'Errors']
const filtered = computed(() => traces.value.filter(trace =>
  (service.value === 'All services' || service.value === trace.service || trace.spans.some(span => span.service === service.value))
  && (status.value === 'All statuses' || (status.value === 'Errors') === (trace.status >= 400 || !!trace.downstream_errors))
  && (!query.value || matches(query.value, trace.method, trace.path, trace.id, trace.service, trace.status, ...trace.spans.map(span => span.name)))))
</script>

<template>
  <PageHeader title="Traces" :subtitle="`Local request history · ${paused ? 'Paused' : 'Updates every 4 seconds'}`">
    <UButton color="neutral" variant="outline" :icon="paused ? 'i-lucide-play' : 'i-lucide-pause'"
      :label="paused ? 'Resume' : 'Pause'" @click="paused = !paused" />
  </PageHeader>
  <div class="toolbar">
    <UInput v-model="query" type="search" icon="i-lucide-search" placeholder="Filter traces" aria-label="Filter traces" />
    <USelect v-model="service" class="w-36" icon="i-lucide-box" aria-label="Service" :items="services" />
    <USelect v-model="status" class="w-36" icon="i-lucide-circle-dot" aria-label="Status" :items="statuses" />
  </div>
  <section class="panel pt-2">
    <TraceTable :catalog :traces="filtered" :pending :error :now
      :filtered="!!query || service !== 'All services' || status !== 'All statuses'" @retry="refresh" />
  </section>
</template>
