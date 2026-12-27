<script setup lang="ts">
import { autocompletion } from '@codemirror/autocomplete'
import { defaultKeymap, history, historyKeymap } from '@codemirror/commands'
import { PostgreSQL, sql } from '@codemirror/lang-sql'
import { bracketMatching, HighlightStyle, syntaxHighlighting } from '@codemirror/language'
import { Compartment, Prec } from '@codemirror/state'
import { EditorView, highlightActiveLine, highlightActiveLineGutter, keymap, lineNumbers, placeholder } from '@codemirror/view'
import { tags } from '@lezer/highlight'

const { tables } = defineProps<{ tables?: string[] }>()
const documentText = defineModel<string>({ required: true })
const emit = defineEmits(['execute'])
const host = useTemplateRef('host')
const language = new Compartment()
let editor: EditorView | undefined

const highlighting = HighlightStyle.define([
  { tag: tags.keyword, color: 'var(--accent)', fontWeight: '600' },
  { tag: [tags.typeName, tags.standard(tags.name)], color: 'var(--blue)' },
  { tag: tags.string, color: 'var(--green)' },
  { tag: [tags.number, tags.bool, tags.null], color: 'var(--ochre)' },
  { tag: tags.operator, color: 'var(--teal)' },
  { tag: tags.comment, color: 'var(--muted)', fontStyle: 'italic' },
])

function dialect() {
  return sql({ dialect: PostgreSQL, schema: tables, upperCaseKeywords: true })
}

function execute() {
  emit('execute')
  return true
}

onMounted(() => {
  editor = new EditorView({
    parent: host.value!,
    doc: documentText.value,
    extensions: [
      EditorView.contentAttributes.of({ 'aria-label': 'SQL statement', 'aria-keyshortcuts': 'Control+Enter Meta+Enter' }),
      language.of(dialect()),
      syntaxHighlighting(highlighting),
      lineNumbers(), highlightActiveLine(), highlightActiveLineGutter(), bracketMatching(),
      placeholder('SELECT …'), history(), autocompletion({ activateOnTyping: false }),
      Prec.highest(keymap.of([{ key: 'Ctrl-Enter', run: execute }, { key: 'Meta-Enter', run: execute }])),
      keymap.of([...defaultKeymap, ...historyKeymap]),
      EditorView.updateListener.of((update) => {
        if (update.docChanged) documentText.value = update.state.doc.toString()
      }),
    ],
  })
  editor.focus()
})

watch(() => tables, () => editor?.dispatch({ effects: language.reconfigure(dialect()) }))
onBeforeUnmount(() => editor?.destroy())
</script>

<template>
  <div ref="host" class="sql-editor" />
</template>

<style scoped>
.sql-editor { min-width: 0; }
.sql-editor :deep(.cm-editor) { color: var(--text); background: var(--subtle); border: 1px solid var(--control-border); border-radius: 8px; }
.sql-editor :deep(.cm-editor.cm-focused) { outline: 2px solid color-mix(in srgb, var(--ui-primary) 15%, transparent); border-color: var(--ui-primary); }
.sql-editor :deep(.cm-scroller) { font: 13px/1.7 var(--font-mono); min-height: 168px; max-height: 42vh; border-radius: inherit; }
.sql-editor :deep(.cm-content) { padding: 10px 0; caret-color: var(--accent); }
.sql-editor :deep(.cm-line) { padding-inline: 12px; }
.sql-editor :deep(.cm-gutters) { color: var(--muted); background: var(--rail-bg); border-right: 1px solid var(--line); }
.sql-editor :deep(.cm-lineNumbers .cm-gutterElement) { min-width: 38px; padding-right: 10px; }
.sql-editor :deep(.cm-activeLineGutter) { color: var(--accent); background: var(--highlight); }
.sql-editor :deep(.cm-activeLine) { background: color-mix(in srgb, var(--accent) 4%, transparent); }
.sql-editor :deep(.cm-content ::selection) { background: color-mix(in srgb, var(--ui-primary) 23%, transparent); }
.sql-editor :deep(.cm-placeholder) { color: var(--muted); }
.sql-editor :deep(.cm-matchingBracket) { background: var(--highlight); color: var(--accent); }
.sql-editor :deep(.cm-tooltip) { background: var(--ui-bg); color: var(--text); border: 1px solid var(--control-border); border-radius: 6px; overflow: hidden; }
.sql-editor :deep(.cm-tooltip-autocomplete ul li[aria-selected]) { color: var(--accent); background: var(--highlight); }
</style>
