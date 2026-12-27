<script setup lang="ts">
import type { Catalog } from '~/types'
defineProps<{ catalog: Catalog }>()
const emit = defineEmits(['close'])
</script>

<template>
  <UModal open title="api · Gateway" description="Public routes exposed by the local application." @update:open="emit('close')">
    <template #body><RoutesList :catalog :routes="publicRoutes(catalog)" /></template>
  </UModal>
</template>
