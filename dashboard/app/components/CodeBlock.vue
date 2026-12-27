<script setup lang="ts">
defineProps<{ text: string }>()
</script>

<template>
  <div class="code-block"><pre>{{ text }}</pre><CopyButton :value="text" /></div>
</template>

<style scoped>
.code-block { display: flex; align-items: start; gap: 6px; padding: 10px 10px 10px 15px; background: var(--subtle); border-radius: 6px; }
pre { font-size: 12px; line-height: 1.65; overflow: auto; flex: 1; padding-block: 4px; }
</style>
