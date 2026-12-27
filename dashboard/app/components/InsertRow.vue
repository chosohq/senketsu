<script setup lang="ts">
import type { Column } from '~/utils/database'
const { database, table, schema } = defineProps<{ database: string, table: string, schema: Column[] }>()
const emit = defineEmits(['close', 'inserted'])
const toast = useToast()
const fields = reactive(schema.map(([name, type, nullable]) => ({
  name, type, nullable: /^(yes|true|t|1)$/i.test(nullable), mode: 'Default', value: '',
})))
const { pending, error, run } = useTask(async (signal) => {
  const supplied = fields.filter(field => field.mode !== 'Default')
  await databaseRequest(database, signal, {
    action: 'insert', table, columns: supplied.map(field => field.name),
    values: supplied.map(field => field.mode === 'NULL' ? null : field.value),
  })
  if (!signal.aborted) {
    toast.add({ title: 'Row inserted', icon: 'i-lucide-check' })
    emit('close')
    emit('inserted')
  }
})
</script>

<template>
  <UModal open :title="`Add row · ${table}`" description="Requires local insert access. Default fields are omitted."
    :dismissible="!pending" :close="!pending" @update:open="emit('close')">
    <template #body>
      <form class="stack" @submit.prevent="!pending && run()">
        <div v-for="(field, index) in fields" :key="field.name" class="field-row">
          <label :for="`value-${index}`">{{ field.name }} <small class="block muted">{{ field.type }}</small></label>
          <USelect v-model="field.mode" :aria-label="`${field.name} mode`" :items="field.nullable ? ['Default', 'Value', 'NULL'] : ['Default', 'Value']" />
          <UInput :id="`value-${index}`" v-model="field.value" class="value-field min-w-0" :disabled="field.mode !== 'Value'" />
        </div>
        <StateMessage v-if="error" :error />
        <UButton type="submit" icon="i-lucide-plus" :loading="pending" label="Insert row" class="self-end" />
      </form>
    </template>
  </UModal>
</template>

<style scoped>
.field-row { display: grid; align-items: center; gap: 10px; grid-template-columns: minmax(100px, 1fr) 95px minmax(80px, 2fr); overflow-wrap: anywhere; }
.value-field :deep(input:disabled) { background: var(--subtle); }
@media (max-width: 540px) {
  .field-row { grid-template-columns: 1fr 100px; }
  .value-field { grid-column: span 2; }
}
</style>
