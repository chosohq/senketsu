<script setup lang="ts">
const { database } = defineProps<{ database: string }>()
const sql = defineModel<string>({ required: true })
const { data, pending, error, run } = useTask(signal => databaseRequest(database, signal, { action: 'query', sql: sql.value }))
function execute() {
  if (!pending.value && sql.value.trim()) run()
}
</script>

<template>
  <form class="panel-body stack" @submit.prevent="execute">
    <div class="toolbar">
      <h2>SQL console</h2><span class="badge">Read only</span>
      <UButton type="submit" class="ml-auto" icon="i-lucide-play" :loading="pending" :disabled="!sql.trim()" label="Run query" />
    </div>
    <UTextarea v-model="sql" autofocus aria-label="SQL statement" :rows="6" required spellcheck="false"
      placeholder="SELECT …" @keydown.ctrl.enter.prevent="execute" @keydown.meta.enter.prevent="execute" />
    <small class="muted">Requires local query access. Run with Ctrl or ⌘ + Enter.</small>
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
