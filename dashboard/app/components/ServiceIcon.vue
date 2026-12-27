<script setup lang="ts">
import type { Catalog } from '~/types'
const { name, catalog } = defineProps<{ name: string, catalog: Catalog }>()
const tone = computed(() => catalog.services.findIndex(service => service.name === name) % 5)
</script>

<template>
  <span class="service-icon" :data-tone="tone"><UIcon name="i-lucide-box" /></span>
</template>

<style scoped>
.service-icon { --tone: var(--accent); display: inline-grid; place-items: center; flex: none; width: 17px; height: 17px; border-radius: 5px; color: var(--tone); background: color-mix(in srgb, currentColor 12%, transparent); }
.service-icon[data-tone="1"] { --tone: var(--teal); }
.service-icon[data-tone="2"] { --tone: var(--rose); }
.service-icon[data-tone="3"] { --tone: var(--ochre); }
.service-icon[data-tone="4"] { --tone: var(--blue); }
.service-icon .iconify { color: inherit; font-size: 12px; }
</style>
