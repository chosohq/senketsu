<script setup lang="ts">
import type { Catalog } from '~/types'
defineProps<{ name: string, catalog: Catalog }>()
</script>

<template>
  <a class="inline-row hover:underline" :href="hash('compute', name)">
    <ServiceIcon :name :catalog /> {{ name }}
  </a>
</template>
