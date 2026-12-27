<script setup lang="ts">
import type { Catalog } from '~/types'

const { catalog, name } = defineProps<{ catalog: Catalog, name?: string }>()
const databases = catalog.resources.filter(item => item.kind === 'database')
const resource = databases.find(item => item.name === name) ?? databases[0]
const choices = databases.map(db => ({
  value: db.name, label: db.name, description: db.detail, icon: 'i-lucide-database',
}))
const tabs = [
  { label: 'Overview', value: 'overview', icon: 'i-lucide-layout-dashboard' },
  { label: 'Explorer', value: 'explorer', icon: 'i-lucide-panels-top-left' },
]
const tab = ref('explorer')
const search = ref('')
const table = ref<string>()
const consoleOpen = ref(false)
const sql = ref('')
const { data, pending, error, run } = useTask(async (signal) => {
  const result = await databaseRequest(resource!.name, signal, { action: 'tables' })
  return result.rows.map(row => row[0]!)
})
const visible = computed(() => data.value?.filter(item => matches(search.value, item)))

function selectDatabase(value: string) {
  location.hash = hash('databases', value)
}

async function reload() {
  const tables = await run()
  if (tables && (!table.value || !tables.includes(table.value))) table.value = tables[0]
}
if (resource) reload()
</script>

<template>
  <PageHeader title="Databases" :subtitle="count(databases.length, 'database')">
    <CopyButton v-if="resource" :value="resource.name" label="Copy database name" />
  </PageHeader>
  <StateMessage v-if="!resource" icon="i-lucide-database" text="No databases declared." />
  <template v-else>
    <div class="toolbar database-bar">
      <USelect aria-label="Database" class="w-full sm:w-56" icon="i-lucide-database"
        :ui="{ leadingIcon: 'text-primary' }" :items="choices" :model-value="resource.name" @update:model-value="selectDatabase" />
      <UTabs v-model="tab" :items="tabs" :content="false" aria-label="Database view" />
    </div>
    <dl v-if="tab === 'overview'" class="facts panel divided">
      <div><dt>Database</dt><dd>{{ resource.name }}</dd></div>
      <div><dt>Service</dt><dd><ServiceLink :catalog :name="resource.service" /></dd></div>
      <div><dt>Detail</dt><dd>{{ resource.detail }}</dd></div>
    </dl>
    <div v-show="tab === 'explorer'" class="panel explorer">
      <aside aria-label="Database tables">
        <UButton icon="i-lucide-square-terminal" variant="ghost" color="neutral" class="w-full" :class="{ selected: consoleOpen }"
          label="SQL console" @click="consoleOpen = true" />
        <div class="row justify-between my-2 pl-2">
          <h2 class="row">public <UBadge size="sm" variant="subtle" color="neutral">{{ data?.length }}</UBadge></h2>
          <UButton color="neutral" variant="ghost" aria-label="Reload tables" icon="i-lucide-refresh-cw" :loading="pending" @click="reload" />
        </div>
        <UInput v-model="search" class="w-full mb-2" type="search" icon="i-lucide-search" aria-label="Search tables" placeholder="Search tables" />
        <StateMessage v-if="error" :error @retry="reload" />
        <div class="tables">
          <UButton v-for="item in visible" :key="item" :title="item" :label="item" icon="i-lucide-table-2" class="w-full"
            :class="{ selected: !consoleOpen && table === item }" variant="ghost" color="neutral"
            @click="table = item; consoleOpen = false" />
          <small v-if="search && !visible?.length" class="muted">No matching tables.</small>
        </div>
      </aside>
      <section class="min-w-0">
        <LazySqlConsole v-if="consoleOpen" v-model="sql" :database="resource.name" :tables="data" />
        <StateMessage v-else-if="pending" loading text="Loading tables…" />
        <TableBrowser v-else-if="table" :key="table" :database="resource.name" :table />
        <StateMessage v-else-if="!error" text="No public tables." />
      </section>
    </div>
  </template>
</template>

<style scoped>
.database-bar { gap: 12px; }
.explorer { display: grid; grid-template-columns: 224px minmax(0, 1fr); min-height: 420px; overflow: hidden; }
aside { padding: 12px; border-right: 1px solid var(--line); background: var(--subtle); }
aside button { gap: 8px; }
aside button.selected { background: var(--highlight); color: var(--accent); }
.tables { max-height: 55vh; overflow-y: auto; }
@media (max-width: 960px) {
  .explorer { display: block; }
  aside { border-right: 0; border-bottom: 1px solid var(--line); }
  .tables { max-height: 120px; }
}
</style>
