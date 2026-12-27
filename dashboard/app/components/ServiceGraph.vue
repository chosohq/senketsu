<script setup lang="ts">
import { Background, BaseEdge, Handle, Position, VueFlow, setupVueFlow, type EdgeProps } from '@xyflow/vue'
import { useResizeObserver } from '@vueuse/core'
import '@xyflow/vue/style.css'
import type { Catalog, GroupBy, Service } from '~/types'
import type { ClusterNode } from '~/utils/topology'

const props = defineProps<{ services: Service[], by: GroupBy, catalog: Catalog, fullscreen?: boolean }>()
const emit = defineEmits(['gateway'])
const flow = setupVueFlow<ClusterNode>()
const frame = useTemplateRef('frame')
const nodes = shallowRef<ClusterNode[]>([])
const edges = shallowRef<ReturnType<typeof topology>['edges']>([])
const options = { padding: .17, maxZoom: 1.15 }
const percent = computed(() => Math.round(flow.viewport.value.zoom * 100))
const fit = () => flow.fitView(options)
useResizeObserver(frame, fit)
watch(() => [props.services, props.by], () => {
  const result = topology(props.services, props.by)
  nodes.value = result.nodes
  edges.value = result.edges
  nextTick(fit)
}, { immediate: true })

function bridge({ sourceX: x1, sourceY: y1, targetX: x2, targetY: y2, data }: EdgeProps) {
  const top = Number(data?.lane)
  return `M${x1} ${y1} h16 q8 0 8 -8 V${top + 8} q0 -8 8 -8 H${x2 - 32} q8 0 8 8 V${y2 - 8} q0 8 8 8 H${x2}`
}

function navigate(event: KeyboardEvent) {
  const viewport = flow.getViewport()
  switch (event.key) {
    case 'ArrowLeft': viewport.x += 30; break
    case 'ArrowRight': viewport.x -= 30; break
    case 'ArrowUp': viewport.y += 30; break
    case 'ArrowDown': viewport.y -= 30; break
    case '+': case '=': viewport.zoom *= 1.2; break
    case '-': viewport.zoom /= 1.2; break
    default: return
  }
  event.preventDefault()
  flow.setViewport(viewport)
}
</script>

<template>
  <div class="graph" :class="{ fullscreen }">
    <div ref="frame" class="frame" tabindex="0" role="group" aria-label="Service dependencies. Pan with arrow keys, zoom with plus or minus." @keydown="navigate">
      <VueFlow :nodes :edges fit-view :fit-view-options="options" :min-zoom=".05" :max-zoom="4"
        :nodes-draggable="false" :nodes-connectable="false" :elements-selectable="false" :delete-key-code="null"
        :nodes-focusable="false" :edges-focusable="false" :zoom-on-scroll="!!fullscreen" :prevent-scrolling="!!fullscreen"
        :zoom-activation-key-code="['Control', 'Meta']">
        <Background variant="dots" :gap="16" :size="1" color="var(--divider)" />
        <template #node-cluster="{ data }">
          <Handle type="target" :position="Position.Left" aria-hidden="true" />
          <div class="cluster" :class="{ grouped: data.name }">
            <div v-if="data.name" class="row group-name">
              <UIcon :name="by === 'folder' ? 'i-lucide-folder' : 'i-lucide-blocks'" />
              <strong class="truncate" :title="data.name">{{ data.name }}</strong>
              <small class="muted ml-auto">{{ data.members.length }}</small>
            </div>
            <template v-for="service in data.members" :key="service.name">
              <button v-if="service.gateway" type="button" class="row member nopan" @click="emit('gateway')">
                <UIcon name="i-lucide-globe" />api <span class="badge ml-auto">Gateway</span>
              </button>
              <a v-else class="row member nopan" :href="hash('compute', service.name)" :title="service.name">
                <ServiceIcon :catalog :name="service.name" />
                <span class="truncate">{{ service.name }}</span>
                <small class="muted ml-auto">{{ service.routes.length }}</small>
              </a>
            </template>
          </div>
          <Handle type="source" :position="Position.Right" aria-hidden="true" />
        </template>
        <template #edge-bridge="edge">
          <BaseEdge :id="edge.id" :path="bridge(edge)" :marker-start="edge.markerStart" :marker-end="edge.markerEnd" />
        </template>
      </VueFlow>
    </div>
    <div class="panel-head">
      <div class="legend toolbar muted">
        <span class="inline-row"><UIcon name="i-lucide-move-right" /> API call</span>
        <span class="inline-row"><UIcon name="i-lucide-move-horizontal" /> Calls both ways</span>
        <span class="inline-row"><i /> Gateway route</span>
      </div>
      <div class="row">
        <UButton icon="i-lucide-minus" color="neutral" variant="ghost" aria-label="Zoom out" @click="flow.zoomOut()" />
        <UButton color="neutral" variant="outline" aria-label="Fit to view" title="Fit to view" @click="fit">{{ percent }}%</UButton>
        <UButton icon="i-lucide-plus" color="neutral" variant="ghost" aria-label="Zoom in" @click="flow.zoomIn()" />
      </div>
    </div>
  </div>
</template>

<style scoped>
.graph { height: 380px; display: flex; flex-direction: column; }
.graph.fullscreen { height: 100%; }
.frame { flex: 1; min-height: 0; border-block: 1px solid var(--line); background: var(--subtle); }
.frame :deep(.vue-flow) { --xy-background-color: transparent; --xy-edge-stroke: var(--muted); --xy-edge-stroke-width: 1.4; }
.frame :deep(.gateway-route .vue-flow__edge-path), .member .iconify { color: var(--accent); stroke: var(--accent); }
.frame :deep(.gateway-route .vue-flow__edge-path), .legend i { stroke-dasharray: 4 4; }
.frame :deep(.vue-flow__handle) { opacity: 0; }
.cluster, .member { height: 100%; width: 100%; }
.grouped { background: var(--rail-bg); border: 1px solid var(--divider); border-radius: 11px; padding: 4px 10px; }
.group-name { height: 32px; padding-inline: 4px; font-size: 12px; }
.member { pointer-events: auto; border-radius: 7px; border: 1px solid var(--divider); padding: 0 12px; background: var(--ui-bg); box-shadow: 0 1px 2px #1111; }
.grouped .member { height: 31px; margin-bottom: 5px; border-color: var(--line); }
.member:hover { border-color: var(--accent); color: var(--accent); }
.legend { font-size: 11px; gap: 14px; }
.legend i { border-top: 1px dashed var(--muted); width: 18px; }
</style>
