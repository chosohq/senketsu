<script setup lang="ts">
import type { Catalog } from '~/types'
defineProps<{ catalog: Catalog, id?: string }>()
</script>

<template>
  <LazyTraceDetail v-if="id" :catalog :id />
  <TraceHistory v-else :catalog />
</template>
