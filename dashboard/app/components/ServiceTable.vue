<script setup lang="ts">
import type { Catalog } from '~/types'
const { catalog } = defineProps<{ catalog: Catalog, detailed?: boolean }>()
const rows = catalog.services.map(service => ({
  ...service,
  resources: catalog.resources.filter(r => r.service === service.name),
}))
</script>

<template>
  <section class="panel">
    <div class="panel-head">
      <h2>Services</h2>
      <a v-if="!detailed" href="#compute" class="link inline-row">Compute <UIcon name="i-lucide-arrow-right" /></a>
    </div>
    <div class="scroll-x">
      <table class="table">
        <thead><tr><th>Service</th><th v-if="detailed">Description</th><th>Domain</th><th>Routes</th><th>Calls</th><th>Resources</th></tr></thead>
        <tbody>
          <tr v-for="row in rows" :key="row.name">
            <td>
              <a class="inline-row stretch font-medium" :href="hash('compute', row.name)">
                <ServiceIcon :catalog :name="row.name" />{{ row.name }}
              </a>
            </td>
            <td v-if="detailed" class="muted min-w-44 whitespace-normal description">{{ row.description }}</td>
            <td class="muted domain">{{ row.domain || '—' }}</td>
            <td class="routes">{{ row.routes.length }}<span class="sm:hidden"> {{ row.routes.length === 1 ? 'route' : 'routes' }}</span></td>
            <td class="muted calls"><span class="sm:hidden">Calls: </span>{{ row.calls.join(', ') || '—' }}</td>
            <td class="resources">
              <div class="row muted">
                <UIcon v-for="item in row.resources" :key="`${item.kind}:${item.name}`"
                  :name="sectionFor(resourcePage[item.kind]).icon" :title="`${item.kind}: ${item.name}`" />
                <span v-if="!row.resources.length">—</span>
              </div>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
  </section>
</template>

<style scoped>
@media (max-width: 639px) {
  table, tbody { display: block; }
  thead { display: none; }
  tr { display: grid; grid-template-columns: minmax(0, 1fr) auto auto; gap: 6px 12px; align-items: center; padding: 10px 12px; border-top: 1px solid var(--line); }
  .table td { border: none; padding: 0; white-space: normal; overflow-wrap: anywhere; }
  td:first-child { grid-column: span 2; }
  .domain { font-size: 11px; grid-row: 2; }
  .routes { grid-area: 1 / 3; text-align: right; }
  .calls { font-size: 11px; grid-area: 2 / 2; }
  .resources { grid-area: 2 / 3; }
  .resources .row { justify-content: flex-end; flex-wrap: wrap; gap: 5px; max-width: 84px; }
  .description { grid-column: 1 / -1; grid-row: 3; }
}
</style>
