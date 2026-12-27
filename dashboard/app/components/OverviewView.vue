<script setup lang="ts">
import type { Catalog } from '~/types'

const { catalog } = defineProps<{ catalog: Catalog }>()
const routes = publicRoutes(catalog)
const services = computed(() => entities(catalog))
const resources = (kind: string) => catalog.resources.filter(item => item.kind === kind)
const domains = new Set(catalog.services.map(service => service.domain).filter(Boolean))
const databases = resources('database')
const jobs = resources('cron')
const metrics = [
  { page: 'compute', label: 'Services', value: catalog.services.length, detail: count(domains.size, 'domain') },
  { page: 'requests', label: 'Public routes', value: routes.length,
    detail: count(catalog.services.reduce((total, s) => total + s.routes.length, 0) - routes.length, 'private route') },
  { page: 'databases', label: 'Databases', value: databases.length,
    detail: databases.length === 1 ? databases[0]!.detail || databases[0]!.name : count(new Set(databases.map(db => db.service)).size, 'service') },
  { page: 'cron', label: 'Cron jobs', value: jobs.length, detail: jobs.length === 1 ? jobs[0]!.name : count(new Set(jobs.map(job => job.service)).size, 'service') },
] as const
const { traces, pending, error, refresh, now } = useLiveTraces()
</script>

<template>
  <PageHeader :title="catalog.app" subtitle="Local application overview">
    <UButton to="#catalog" external color="neutral" variant="outline" label="Service catalog" />
    <UButton to="#requests" external icon="i-lucide-play" label="Make request" />
  </PageHeader>
  <section aria-label="Application summary" class="panel metrics">
    <a v-for="item in metrics" :key="item.page" :href="hash(item.page)" :aria-label="`${item.label}: ${item.value}, ${item.detail}`">
      <span>{{ item.label }}</span>
      <strong>{{ item.value }}</strong>
      <small class="truncate">{{ item.detail }}</small>
    </a>
  </section>
  <section class="panel">
    <div class="panel-head">
      <h2>Recent traces</h2>
      <a href="#traces" class="link inline-row">All traces <UIcon name="i-lucide-arrow-right" /></a>
    </div>
    <TraceTable :catalog :traces="traces.slice(0, 5)" :now :pending :error @retry="refresh" />
  </section>
  <ServiceTable :catalog />
  <ArchitecturePanel :services by="domain" :catalog />
</template>

<style scoped>
.metrics { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); overflow: hidden; }
.metrics a { display: grid; gap: 2px; padding: 11px 15px; font-size: 12px; color: var(--muted); }
.metrics a:hover { background: var(--subtle); }
.metrics a + a { border-left: 1px solid var(--line); }
.metrics strong { color: var(--text); font-weight: 590; font-size: 22px; line-height: 1.25; }
.metrics small { font-size: 11.5px; }
@media (max-width: 600px) {
  .metrics { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .metrics a { padding: 10px 14px; }
  .metrics a:nth-child(3) { border-left: 0; }
  .metrics a:nth-child(n+3) { border-top: 1px solid var(--line); }
}
</style>
