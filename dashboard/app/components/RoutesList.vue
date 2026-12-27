<script setup lang="ts">
import type { Catalog, Endpoint } from '~/types'
defineProps<{ routes: Endpoint[], catalog: Catalog }>()
</script>

<template>
  <div class="divided">
    <div v-for="route in routes" :key="requestLink(route)" class="entry">
      <span class="method" :data-method="route.method">{{ route.method }}</span>
      <code>{{ route.path }}</code>
      <ServiceLink :catalog :name="route.service" />
      <span class="badge">{{ route.public ? 'Public' : 'Private' }}</span>
      <a v-if="route.public" class="link ml-auto inline-row" :href="requestLink(route)">Call <UIcon name="i-lucide-arrow-right" /></a>
    </div>
    <StateMessage v-if="!routes.length" text="No routes declared." />
  </div>
</template>
