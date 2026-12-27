<script setup lang="ts">
import type { Catalog, Trace, Span } from '~/types'

const { trace } = defineProps<{ trace: Trace, catalog: Catalog }>()
const spans = orderSpans(trace.spans)
const logs = trace.spans.filter(span => span.kind === 'log')
const clock = Math.max(1, trace.duration_us, ...trace.spans.map(span => span.start_us + span.duration_us))
const closed = reactive(new Set<string>())
const current = shallowRef(spans.find(row => !row.span.ok)?.span ?? spans[0]!.span)
const waterfall = useTemplateRef('waterfall')
const inspector = useTemplateRef('inspector')
const visible = computed(() => {
  let hiddenBelow = Infinity
  return spans.filter(({ span, depth }) => {
    if (depth > hiddenBelow) return false
    hiddenBelow = closed.has(span.id) ? depth : Infinity
    return true
  })
})
const position = computed(() => visible.value.findIndex(item => item.span === current.value))

function toggle(span: Span) {
  current.value = span
  if (closed.has(span.id)) closed.delete(span.id)
  else closed.add(span.id)
}

function inspect(span: Span) {
  current.value = span
  if (matchMedia('(max-width: 1140px)').matches) {
    nextTick(() => inspector.value?.scrollIntoView({ block: 'nearest' }))
  }
}

function step(direction: number) {
  const row = visible.value[position.value + direction]
  if (row) {
    current.value = row.span
    nextTick(() => waterfall.value?.querySelector('.selected')?.scrollIntoView({ block: 'nearest' }))
  }
}
</script>

<template>
  <div class="split">
    <div class="stack min-w-0">
      <section ref="waterfall" class="panel scroll-x" aria-label="Span waterfall">
        <div class="waterfall divided">
          <div class="line muted">
            <span>Span</span><span>Service</span><span>Duration</span><span>Start</span>
            <div class="flex justify-around"><small>{{ duration(clock / 4) }}</small><small>{{ duration(clock * .75) }}</small></div>
          </div>
          <div v-for="{ span, depth, branch } in visible" :key="span.id" class="line"
            :class="{ selected: current === span, failed: !span.ok }">
            <div class="row gap-1" :style="{ paddingLeft: `${Math.min(depth, 7) * 12}px` }">
              <button v-if="branch" type="button" class="branch" :aria-expanded="!closed.has(span.id)"
                :aria-label="`${closed.has(span.id) ? 'Expand' : 'Collapse'} ${span.name}`" @click="toggle(span)">
                <UIcon :name="closed.has(span.id) ? 'i-lucide-chevron-right' : 'i-lucide-chevron-down'" />
              </button>
              <span v-else class="branch" />
              <button type="button" class="row inspect" :title="span.name" :aria-pressed="current === span" @click="inspect(span)">
                <UIcon :name="spanIcon(span)" /><code class="truncate">{{ span.name }}</code>
              </button>
            </div>
            <span class="truncate" :title="span.service">{{ span.service }}</span>
            <span>{{ duration(span.duration_us) }}</span>
            <span class="muted">{{ span.start_us ? '+' : '' }}{{ duration(span.start_us) }}</span>
            <div class="timeline" aria-hidden="true">
              <span :style="{ left: `min(calc(100% - 3px), ${100 * span.start_us / clock}%)`, width: `${100 * span.duration_us / clock}%` }" />
            </div>
          </div>
        </div>
      </section>
      <section>
        <h2 class="mb-2">Logs <span class="muted font-normal">{{ logs.length }}</span></h2>
        <div class="panel divided">
          <CodeBlock v-for="log in logs" :key="log.id" :text="log.detail || log.name" />
          <StateMessage v-if="!logs.length" text="No logs in this trace." />
        </div>
      </section>
    </div>
    <section ref="inspector" class="panel divided inspector">
      <div class="panel-head">
        <div class="row">
          <span class="badge dot" :class="{ failed: !current.ok }">{{ current.ok ? 'OK' : 'ERROR' }}</span>
          <small class="muted">+{{ duration(current.start_us) }}</small>
        </div>
        <div>
          <UButton icon="i-lucide-chevron-up" color="neutral" variant="ghost" aria-label="Previous span" :disabled="position <= 0" @click="step(-1)" />
          <UButton icon="i-lucide-chevron-down" color="neutral" variant="ghost" aria-label="Next span" :disabled="position === visible.length - 1" @click="step(1)" />
        </div>
      </div>
      <SpanInspector :key="current.id" :span="current" :catalog />
    </section>
  </div>
</template>

<style scoped>
.split { display: grid; grid-template-columns: minmax(0, 1fr) 335px; gap: 16px; align-items: start; }
.inspector { position: sticky; top: 12px; overflow-wrap: anywhere; }
.waterfall { min-width: 695px; }
.line { display: grid; position: relative; grid-template-columns: minmax(195px, 1.5fr) 90px 72px 70px minmax(155px, 1fr); gap: 8px; align-items: center; min-height: 39px; padding: 0 12px; font-size: 12px; }
.line > * { min-width: 0; }
.line:not(.selected):has(button):hover { background: var(--subtle); }
.branch { width: 22px; height: 26px; flex-shrink: 0; position: relative; z-index: 1; }
.inspect::after { position: absolute; content: ''; inset: 0; }
.timeline { height: 100%; position: relative; background: repeating-linear-gradient(90deg, var(--line) 0 1px, transparent 1px 25%); }
.timeline span { position: absolute; top: 42%; min-width: 3px; height: 7px; background: var(--accent); border-radius: 4px; }
.failed .timeline span { background: var(--red); }
@media (max-width: 1140px) {
  .split { grid-template-columns: minmax(0, 1fr); }
  .inspector { position: static; }
}
</style>
