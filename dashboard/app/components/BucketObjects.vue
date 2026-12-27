<script setup lang="ts">
const { name } = defineProps<{ name: string }>()
const { data, error, pending, run } = useTask(signal =>
  dev<{ key: string, size: number }[]>(`buckets/${encodeURIComponent(name)}`, signal))
run()
</script>

<template>
  <section class="panel divided">
    <div class="panel-head">
      <h2>{{ name }}</h2>
      <UButton color="neutral" variant="ghost" aria-label="Reload objects" icon="i-lucide-refresh-cw" :loading="pending" @click="run()" />
    </div>
    <StateMessage v-if="error" :error @retry="run()" />
    <StateMessage v-else-if="pending" loading text="Loading objects…" />
    <StateMessage v-else-if="!data?.length" text="This bucket is empty." />
    <template v-else>
      <div v-for="item in data" :key="item.key" class="entry">
        <UIcon name="i-lucide-file" class="muted" /><code>{{ item.key }}</code>
        <small class="muted ml-auto">{{ item.size }} bytes</small>
        <CopyButton :value="item.key" title="Copy object key" />
      </div>
    </template>
  </section>
</template>
