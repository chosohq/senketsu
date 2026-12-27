<script setup lang="ts">
import type { Catalog } from '~/types'

const { catalog } = defineProps<{ catalog: Catalog }>()
const emit = defineEmits(['close'])
const item = (label: string, icon: string, to: string) => ({
  label, icon, onSelect() {
    location.hash = to
    emit('close')
  },
})
const groups = [
  { id: 'pages', label: 'Pages', items: sections.map(s => item(s.label, s.icon, hash(s.key))) },
  { id: 'services', label: 'Services', items: catalog.services.map(s => item(s.name, 'i-lucide-server', hash('compute', s.name))) },
  { id: 'routes', label: 'Public routes', items: publicRoutes(catalog).map(r => item(`${r.method} ${r.path}`, 'i-lucide-send', requestLink(r))) },
  { id: 'resources', label: 'Resources', items: catalog.resources.map(r =>
    item(`${resourceName(r)} · ${r.kind} · ${r.service}`, sectionFor(resourcePage[r.kind]).icon, resourceLink(r))) },
]
</script>

<template>
  <UModal open title="Search" @update:open="emit('close')">
    <template #content>
      <UCommandPalette :groups placeholder="Search pages, services, routes and resources…" autofocus />
    </template>
  </UModal>
</template>
