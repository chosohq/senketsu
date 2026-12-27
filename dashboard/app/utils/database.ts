import { dev } from './api'

type Cell = string | null
export type Column = [name: string, type: string, nullable: string, defaultValue: Cell, key: string]
export type Grid = { columns: string[], rows: Cell[][] }
export type Result = Grid & { total: number }
type Command = { action: 'tables' }
  | { action: 'query', sql: string }
  | { action: 'rows', table: string, limit: number, offset: number }
  | { action: 'structure', table: string }
  | { action: 'insert', table: string, columns: string[], values: Cell[] }

export function databaseRequest(database: string, signal: AbortSignal, command: Command) {
  return dev<Result>('db', signal, {
    database, table: '', sql: '', limit: 0, offset: 0, columns: [], values: [], ...command,
  })
}

export function projectRows(result: Grid, hidden: Set<number>, filter: string): Grid {
  const included = result.columns.map((_, i) => i).filter(i => !hidden.has(i))
  const query = filter.trim().toLowerCase()
  return {
    columns: included.map(i => result.columns[i]!),
    rows: result.rows.map(row => included.map(i => row[i] ?? null))
      .filter(row => !query || row.join(' ').toLowerCase().includes(query)),
  }
}

export function csvText(grid: Grid) {
  const quote = (value: Cell) => `"${(value ?? '').replace(/^[=+@\-\t\r]/, "'$&").replaceAll('"', '""')}"`
  return [grid.columns, ...grid.rows].map(row => row.map(quote).join(',')).join('\r\n')
}

export function downloadCSV(table: string, grid: Grid) {
  const link = document.createElement('a')
  link.href = URL.createObjectURL(new Blob([csvText(grid)], { type: 'text/csv' }))
  link.download = `${table}.csv`
  link.click()
  setTimeout(() => URL.revokeObjectURL(link.href), 1000)
}
