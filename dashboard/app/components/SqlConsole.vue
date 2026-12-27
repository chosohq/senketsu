<script setup lang="ts">
const { database } = defineProps<{ database: string, tables?: string[] }>()
const sql = defineModel<string>({ required: true })
const { data, pending, error, run } = useTask(signal => databaseRequest(database, signal, { action: 'query', sql: sql.value }))
function execute() {
  if (!pending.value && sql.value.trim()) run()
}
</script>

<template>
  <form class="panel-body stack" @submit.prevent="execute">
    <div class="toolbar">
      <h2>SQL console</h2>
      <UBadge color="neutral" variant="subtle" icon="i-lucide-lock-keyhole" label="Read only" />
      <UButton type="submit" class="ml-auto" icon="i-lucide-play" :loading="pending" :disabled="!sql.trim()" label="Run query" />
    </div>
    <SqlEditor v-model="sql" :tables @execute="execute" />
    <div class="toolbar muted text-xs">
      <span>Requires local query access.</span>
      <span class="inline-row sm:ml-auto"><UKbd value="Ctrl Space" /> Complete</span>
      <span class="inline-row"><UKbd value="Ctrl / ⌘ Enter" /> Run</span>
    </div>
  </form>
  <div aria-live="polite">
    <StateMessage v-if="pending" loading text="Running query…" />
    <StateMessage v-else-if="error" :error />
    <template v-else-if="data">
      <DataGrid :grid="data" />
      <p class="muted panel-body">{{ count(data.rows.length, 'row') }} returned<span v-if="data.total > data.rows.length"> of {{ data.total }}</span></p>
    </template>
  </div>
</template>
