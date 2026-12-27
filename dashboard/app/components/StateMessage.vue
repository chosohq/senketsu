<script setup lang="ts">
defineProps<{ error?: string, loading?: boolean, text?: string, icon?: string, onRetry?: () => void }>()
</script>

<template>
  <div class="state" :class="{ failed: error }" :role="error ? 'alert' : 'status'">
    <UIcon :name="error ? 'i-lucide-circle-alert' : loading ? 'i-lucide-loader-circle' : icon || 'i-lucide-inbox'" :class="{ 'animate-spin': loading }" />
    {{ error || text || 'Loading…' }}
    <UButton v-if="error && onRetry" color="neutral" variant="outline" label="Retry" @click="onRetry()" />
    <slot />
  </div>
</template>
