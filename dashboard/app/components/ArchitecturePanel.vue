<script setup lang="ts">
import type { Catalog, GroupBy, Service } from '~/types'
defineProps<{ services: Service[], by: GroupBy, catalog: Catalog }>()
const open = ref(false)
const full = ref(false)
const gateway = ref(false)
defineExpose({ expand: () => { full.value = true } })
</script>

<template>
  <section class="panel">
    <div class="panel-head">
      <h2>
        <button type="button" class="row" :aria-expanded="open" @click="open = !open">
          <UIcon name="i-lucide-network" class="muted" />Architecture
          <UIcon :name="open ? 'i-lucide-chevron-down' : 'i-lucide-chevron-right'" class="muted" />
        </button>
      </h2>
      <UButton variant="ghost" color="neutral" aria-label="Fullscreen architecture" title="Fullscreen architecture" icon="i-lucide-maximize-2" @click="full = true" />
    </div>
    <LazyServiceGraph v-if="open" :services :by :catalog @gateway="gateway = true" />
    <LazyUModal v-if="full" v-model:open="full" fullscreen title="Architecture" :ui="{ body: 'p-0 sm:p-0' }">
      <template #body>
        <LazyServiceGraph :services :by :catalog fullscreen @gateway="gateway = true" />
      </template>
    </LazyUModal>
    <LazyGatewayModal v-if="gateway" :catalog @close="gateway = false" />
  </section>
</template>
