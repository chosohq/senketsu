<script setup lang="ts">
import type { Catalog, Span } from '~/types'
const { catalog, span } = defineProps<{ catalog: Catalog, span: Span }>()
const resource = catalog.resources.find(r => r.name === span.resource && r.service === span.service)
  ?? catalog.resources.find(r => r.name === span.resource)
const known = catalog.services.some(service => service.name === span.service)
const tab = ref('Span')
const tabs = ['Span', 'Resource', 'JSON'].map(label => ({ label, value: label }))
const attributes = computed(() => tab.value === 'Span'
  ? { 'service.name': span.service, 'span.kind': span.kind, 'span.id': span.id, 'parent.id': span.parent, 'resource.name': span.resource }
  : { Name: span.resource, Kind: resource?.kind, Service: resource?.service })
</script>

<template>
  <div class="panel-body stack">
    <div>
      <h2 class="mb-1"><UIcon :name="spanIcon(span)" class="mr-2" />{{ span.name }}</h2>
      <small class="muted">{{ duration(span.duration_us) }} · {{ span.kind }}</small>
    </div>
    <div class="toolbar">
      <ServiceLink v-if="known" :name="span.service" :catalog />
      <span v-else>{{ span.service }}</span>
      <a v-if="resource" class="link inline-row" :href="resourceLink(resource)">
        <UIcon :name="sectionFor(resourcePage[resource.kind]).icon" /> {{ resource.kind }} · {{ resource.name }}
      </a>
    </div>
    <div v-if="span.detail">
      <h2 class="mb-2">{{ spanIcon(span) === 'i-lucide-database' ? 'Query' : 'Detail' }}</h2>
      <CodeBlock :text="span.detail" />
    </div>
    <div class="toolbar justify-between">
      <h2>Attributes</h2>
      <UTabs v-model="tab" :items="tabs" :content="false" aria-label="Attributes" />
    </div>
    <CodeBlock v-if="tab === 'JSON'" :text="pretty(span)" />
    <StateMessage v-else-if="tab === 'Resource' && !span.resource" text="No resource on this span." />
    <dl v-else class="divided">
      <template v-for="(value, key) in attributes" :key="key">
        <div v-if="value" class="py-2">
          <dt>{{ key }}</dt><dd><code>{{ value }}</code></dd>
        </div>
      </template>
    </dl>
  </div>
</template>
