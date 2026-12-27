<script setup lang="ts">
import type { Column } from '~/utils/database'
const { database, table } = defineProps<{ database: string, table: string }>()
const view = ref('Rows')
const tabs = [
  { label: 'Rows', value: 'Rows', icon: 'i-lucide-table' },
  { label: 'Structure', value: 'Structure', icon: 'i-lucide-list-tree' },
]
const page = ref(1)
const limit = ref(50)
const offset = computed(() => (page.value - 1) * limit.value)
const hidden = reactive(new Set<number>())
const columnsOpen = ref(false)
const insertOpen = ref(false)
const filterOpen = ref(false)
const filter = ref('')

const { data, pending, error, run } = useTask(async (signal) => {
  const [structure, rows] = await Promise.all([
    databaseRequest(database, signal, { action: 'structure', table }),
    view.value === 'Rows' && databaseRequest(database, signal, { action: 'rows', table, limit: limit.value, offset: offset.value }),
  ])
  return { result: rows || structure, schema: structure.rows as Column[] }
})
const total = computed(() => data.value?.result.total ?? 0)
const pages = computed(() => Math.max(1, Math.ceil(total.value / limit.value)))
const visible = computed(() => data.value && projectRows(data.value.result, hidden, filter.value))
async function refresh() {
  const previous = data.value?.result.columns
  const loaded = await run()
  if (!loaded) return
  if (previous?.length !== loaded.result.columns.length || previous.some((name, i) => name !== loaded.result.columns[i])) hidden.clear()
  if (view.value === 'Rows' && page.value > pages.value) page.value = pages.value
}
watch(view, () => {
  hidden.clear()
  filterOpen.value = false
  filter.value = ''
})
watch([view, page, limit], refresh, { immediate: true })

function jump(event: Event) {
  const input = event.target as HTMLInputElement
  const n = input.valueAsNumber
  if (Number.isInteger(n) && n >= 1 && n <= pages.value) page.value = n
  else input.value = String(page.value)
}
</script>

<template>
  <div class="panel-body toolbar">
    <UTabs v-model="view" :items="tabs" :content="false" aria-label="Table view" />
    <UButton color="neutral" variant="outline" icon="i-lucide-list-filter" label="Filter" :aria-pressed="filterOpen"
      @click="filterOpen = !filterOpen; filter = ''" />
    <UButton color="neutral" variant="outline" icon="i-lucide-columns-3" label="Columns" :disabled="pending || !data || !!error" @click="columnsOpen = true" />
    <UButton icon="i-lucide-plus" label="Add row" class="sm:ml-auto" :disabled="pending || !data || !!error" @click="insertOpen = true" />
    <UButton color="neutral" variant="outline" icon="i-lucide-download" title="Download visible rows as CSV" aria-label="Download visible rows as CSV"
      :disabled="pending || !visible || !!error" @click="visible && downloadCSV(table, visible)" />
    <UButton color="neutral" variant="outline" icon="i-lucide-refresh-cw" title="Refresh" aria-label="Refresh" :loading="pending" @click="refresh" />
    <UInput v-if="filterOpen" v-model="filter" type="search" autofocus icon="i-lucide-search" class="w-full" placeholder="Filter this page" aria-label="Filter this page" />
  </div>
  <StateMessage v-if="pending" loading text="Loading table…" />
  <StateMessage v-else-if="error" :error @retry="refresh" />
  <template v-else-if="data && visible">
    <DataGrid :grid="visible" :schema="view === 'Rows' ? data.schema : undefined" :offset="view === 'Rows' ? offset : 0" />
    <div v-if="view === 'Rows'" class="toolbar panel-body text-xs">
      <span>{{ total ? offset + 1 : 0 }}–{{ Math.min(total, offset + limit) }} of {{ total }}</span>
      <div class="row sm:ml-auto">Rows per page
        <USelect v-model="limit" aria-label="Rows per page" class="w-20" :items="[10, 25, 50, 100]" @update:model-value="page = 1" />
      </div>
      <label class="row">Page <UInput :model-value="page" aria-label="Page" type="number" :min="1" :max="pages" class="w-16" @change="jump" /> of {{ pages }}</label>
      <UButton color="neutral" variant="outline" icon="i-lucide-chevron-left" aria-label="Previous page" :disabled="page === 1" @click="page--" />
      <UButton color="neutral" variant="outline" icon="i-lucide-chevron-right" aria-label="Next page" :disabled="page === pages" @click="page++" />
    </div>
    <LazyUModal v-if="columnsOpen" v-model:open="columnsOpen" title="Columns" description="Choose which columns to show and include in the CSV.">
      <template #body>
        <UCheckbox v-for="(name, index) in data.result.columns" :key="index" class="py-2" :label="name"
          :model-value="!hidden.has(index)" :disabled="visible.columns.length === 1 && !hidden.has(index)"
          @update:model-value="shown => shown ? hidden.delete(index) : hidden.add(index)" />
      </template>
    </LazyUModal>
    <LazyInsertRow v-if="insertOpen" :database :table :schema="data.schema" @close="insertOpen = false" @inserted="refresh" />
  </template>
</template>
