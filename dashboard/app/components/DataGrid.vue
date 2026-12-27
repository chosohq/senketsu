<script setup lang="ts">
import type { Column, Grid } from '~/utils/database'
const { grid, schema } = defineProps<{ grid: Grid, schema?: Column[], offset?: number }>()
const fields = computed(() => grid.columns.map(name => schema?.find(column => column[0] === name)))
</script>

<template>
  <div class="scroll-x grid-scroll" tabindex="0" role="region" aria-label="Database results">
    <table class="table">
      <thead>
        <tr>
          <th aria-label="Row number">#</th>
          <th v-for="(name, i) in grid.columns" :key="i">
            <UIcon v-if="fields[i]?.[4]" name="i-lucide-key-round" class="mr-1" :title="fields[i]![4]" />
            {{ name }}
            <small v-if="fields[i]" class="block muted">{{ fields[i]![1] }}</small>
          </th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="(row, i) in grid.rows" :key="i">
          <td class="muted">{{ (offset ?? 0) + i + 1 }}</td>
          <td v-for="(value, j) in row" :key="j" :title="value ?? 'NULL'"
            :class="{ numeric: /int|real|float|double|numeric|decimal/i.test(fields[j]?.[1] ?? '') }">
            <em v-if="value === null" class="muted">NULL</em><template v-else>{{ value }}</template>
          </td>
        </tr>
      </tbody>
    </table>
  </div>
  <StateMessage v-if="!grid.rows.length" text="No rows to show." />
</template>

<style scoped>
.grid-scroll { max-height: 58vh; border-block: 1px solid var(--line); border-radius: 0; }
.table { font-size: 12px; }
.table td, .table th { padding: 8px 14px; border-right: 1px solid var(--line); }
.table th { position: sticky; top: 0; background: var(--subtle); font-size: 12px; font-weight: 560; color: var(--text); }
.table tr:hover { background: var(--subtle); }
.table td { max-width: 420px; text-overflow: ellipsis; overflow: hidden; }
small { font-size: 11px; font-weight: 400; }
.numeric { text-align: right; }
</style>
