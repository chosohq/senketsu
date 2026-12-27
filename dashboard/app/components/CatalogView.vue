<script setup lang="ts">
import type { Catalog, GroupBy } from '~/types'

const { catalog } = defineProps<{ catalog: Catalog }>()
const all = entities(catalog)
const by = ref<GroupBy>('domain')
const tabs = [
  { label: 'Domain', value: 'domain' },
  { label: 'Folder', value: 'folder' },
  { label: 'None', value: 'none' },
] satisfies { label: string, value: GroupBy }[]
const filters = ['All types', 'Services', 'Gateways', 'Public routes', 'No public routes']
const query = ref('')
const filter = ref('All types')
const closed = reactive(new Set<string>())
const gateway = ref(false)
const diagram = useTemplateRef('diagram')
const visible = computed(() => all.filter((service) => {
  if (filter.value === 'Services' && service.gateway) return false
  if (filter.value === 'Gateways' && !service.gateway) return false
  if (filter.value.endsWith('routes')
    && (service.gateway || service.routes.some(route => route.public) !== (filter.value === 'Public routes'))) return false
  return matches(query.value, service.name, service.description, service.domain, service.folder,
    ...service.calls, ...service.routes.map(r => `${r.method} ${r.path}`))
}))
const groups = computed(() => groupServices(visible.value, by.value))
const summary = computed(() => [
  count(visible.value.filter(s => !s.gateway).length, 'service'),
  count(visible.value.filter(s => s.gateway).length, 'gateway'),
  by.value !== 'none' && count(groups.value.filter(([name]) => name).length, by.value),
].filter(Boolean).join(' · '))

watch([by, query, filter], () => closed.clear())
</script>

<template>
  <PageHeader title="Service catalog" :subtitle="summary">
    <UButton color="neutral" variant="outline" icon="i-lucide-network" label="Architecture" :disabled="!visible.length"
      @click="diagram?.expand()" />
  </PageHeader>
  <div class="toolbar">
    <UInput v-model="query" class="max-sm:flex-1" type="search" icon="i-lucide-search" placeholder="Filter catalog" aria-label="Filter catalog" />
    <USelect v-model="filter" class="w-36 sm:w-44" icon="i-lucide-list-filter" aria-label="Filter type" :items="filters" />
    <div class="row sm:ml-auto">
      <small class="muted">Group by</small>
      <UTabs v-model="by" aria-label="Group by" :items="tabs" :content="false" />
    </div>
  </div>
  <StateMessage v-if="!visible.length" text="No matching services." icon="i-lucide-search" />
  <section v-for="[name, members] in groups" :key="name">
    <h2 v-if="by !== 'none'" class="mb-2">
      <button class="row w-full" type="button" :aria-expanded="!closed.has(name)" @click="closed.has(name) ? closed.delete(name) : closed.add(name)">
        <UIcon :name="closed.has(name) ? 'i-lucide-chevron-right' : 'i-lucide-chevron-down'" class="muted" />
        {{ name || `No ${by}` }} <span class="font-normal muted">{{ members.length }}</span>
        <small class="ml-auto font-normal muted">{{ count(members.reduce((n, s) => n + s.routes.length, 0), 'route') }}</small>
      </button>
    </h2>
    <div v-if="!closed.has(name)" class="panel divided">
      <template v-for="service in members" :key="`${service.gateway}:${service.name}`">
        <component :is="service.gateway ? 'button' : 'a'" class="entry catalog-item"
          :href="service.gateway ? undefined : hash('compute', service.name)" @click="service.gateway && (gateway = true)">
          <span class="inline-row font-medium">
            <UIcon v-if="service.gateway" name="i-lucide-globe" class="muted" />
            <ServiceIcon v-else :name="service.name" :catalog />
            {{ service.name }}
            <span v-if="service.gateway" class="badge">Gateway</span>
          </span>
          <span class="muted">{{ service.description }}</span>
          <small class="muted">{{ count(service.routes.length, 'route') }}</small>
          <UIcon name="i-lucide-chevron-right" class="muted" />
        </component>
      </template>
    </div>
  </section>
  <ArchitecturePanel v-if="visible.length" ref="diagram" :catalog :services="visible" :by />
  <LazyGatewayModal v-if="gateway" :catalog @close="gateway = false" />
</template>

<style scoped>
.catalog-item { display: grid; grid-template-columns: minmax(155px, 1fr) 3fr auto auto; }
@media (max-width: 650px) {
  .catalog-item { grid-template-columns: 1fr auto auto; }
  .catalog-item > span:nth-child(2) { grid-area: 2 / 1 / 3 / -1; }
}
</style>
