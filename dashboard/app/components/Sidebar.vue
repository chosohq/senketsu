<script setup lang="ts">
import type { Catalog } from '~/types'

const props = defineProps<{
  catalog?: Catalog
  route: ReturnType<typeof parseHash>
  compact?: boolean
  pending: boolean
}>()
defineEmits(['toggle', 'navigate', 'reload'])
const host = location.host
const groups = [
  { label: '', items: sections.slice(0, 4) },
  { label: 'Infrastructure', items: sections.slice(4) },
]
const totals = computed(() => {
  const result: Record<string, number> = { compute: props.catalog?.services.length ?? 0 }
  for (const item of props.catalog?.resources ?? []) {
    const page = resourcePage[item.kind]
    result[page] = (result[page] ?? 0) + 1
  }
  return result
})
</script>

<template>
  <aside aria-label="Dashboard" :class="{ mini: compact }">
    <div class="brand">
      <a v-if="!compact" href="#overview" @click="$emit('navigate')">
        <img :src="'/_nuxt/favicon.svg'" width="25" height="25" alt=""> Senketsu
      </a>
      <UButton color="neutral" variant="ghost" icon="i-lucide-panel-left" title="Toggle sidebar" aria-label="Toggle sidebar" @click="$emit('toggle')" />
    </div>
    <nav aria-label="Main">
      <div v-for="group in groups" :key="group.label" class="group-block">
        <h2 v-if="group.label">{{ group.label }}</h2>
        <a v-for="item in group.items" :key="item.key" :href="hash(item.key)"
          :aria-current="route.section.key === item.key && !(item.key === 'compute' && route.params[0]) ? 'page' : undefined"
          :title="item.label" :aria-label="item.label" @click="$emit('navigate')">
          <UIcon :name="item.icon" />
          <template v-if="!compact">
            {{ item.label }}
            <small v-if="totals[item.key]">{{ totals[item.key] }}</small>
          </template>
        </a>
      </div>
      <div v-if="catalog?.services.length && !compact" class="group-block">
        <h2>Services</h2>
        <a v-for="service in catalog.services.slice(0, 8)" :key="service.name" :href="hash('compute', service.name)"
          :aria-current="route.section.key === 'compute' && route.params[0] === service.name ? 'page' : undefined"
          :title="service.name" @click="$emit('navigate')">
          <ServiceIcon :name="service.name" :catalog />
          <span class="truncate">{{ service.name }}</span>
        </a>
        <a v-if="catalog.services.length > 8" href="#compute" @click="$emit('navigate')">
          <UIcon name="i-lucide-boxes" /> View all services
        </a>
      </div>
    </nav>
    <footer>
      <button type="button" :disabled="pending" title="Reload catalog" aria-label="Reload catalog" @click="$emit('reload')">
        <UIcon name="i-lucide-refresh-cw" :class="{ 'animate-spin': pending }" />
        <template v-if="!compact">Reload catalog</template>
      </button>
      <div class="server" :title="host"><UIcon name="i-lucide-monitor" />
        <template v-if="!compact"><span>Local</span><small class="truncate">{{ host }}</small></template>
      </div>
    </footer>
  </aside>
</template>

<style scoped>
aside { position: sticky; top: 0; height: 100dvh; display: flex; flex-direction: column; background: var(--rail-bg); border-right: 1px solid var(--line); padding: 0 8px 8px; }
.brand, .brand a, nav a, footer button, .server { display: flex; align-items: center; gap: 9px; }
.brand { height: 42px; flex-shrink: 0; padding: 0 1px 0 7px; justify-content: space-between; }
.brand a { font-size: 14px; font-weight: 640; letter-spacing: -.025em; }
nav { flex: 1; overflow-y: auto; padding: 1px; scrollbar-width: thin; }
.group-block + .group-block { margin-top: 20px; }
h2 { color: var(--muted); font-size: 10px; letter-spacing: .065em; text-transform: uppercase; margin: 0 0 5px 9px; }
nav a, footer button, .server { padding: 0 9px; min-height: 30px; color: var(--nav-text); border-radius: 6px; font-size: 13px; }
aside :deep(.iconify) { flex: none; font-size: 15px; color: var(--muted); }
nav a:hover, footer button:hover { background: var(--hover); }
nav a[aria-current] { background: var(--ui-bg); box-shadow: 0 0 0 1px var(--line), 0 1px 2px #00000008; color: var(--text); font-weight: 540; }
nav a[aria-current] :deep(.iconify) { color: var(--accent); }
small { margin-left: auto; font-size: 11px; color: var(--muted); font-variant-numeric: tabular-nums; }
footer { padding-top: 8px; }
footer button { width: 100%; }
.server { margin-top: 4px; font-weight: 500; }
.server small { font-weight: 400; }
.mini h2 { font-size: 0; margin: 0 0 10px; border-top: 1px solid var(--divider); }
.mini .brand, .mini nav a, .mini footer > * { justify-content: center; padding: 0; }
</style>
