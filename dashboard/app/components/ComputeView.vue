<script setup lang="ts">
import type { Catalog } from '~/types'
const { catalog, name } = defineProps<{ catalog: Catalog, name?: string }>()
const service = catalog.services.find(s => s.name === name)
const routes = service ? service.routes.map(route => ({ ...route, service: service.name })) : []
const resources = catalog.resources.filter(item => item.service === name)
</script>

<template>
  <template v-if="!service">
    <PageHeader title="Compute" :subtitle="count(catalog.services.length, 'service')" />
    <ServiceTable :catalog detailed />
  </template>
  <template v-else>
    <PageHeader :title="service.name" :subtitle="service.description">
      <UButton to="#catalog" external color="neutral" variant="outline" label="Service catalog" />
    </PageHeader>
    <dl class="facts panel divided">
      <div><dt>Domain</dt><dd>{{ service.domain || 'No domain' }}</dd></div>
      <div><dt>Folder</dt><dd>{{ service.folder || 'No folder' }}</dd></div>
    </dl>
    <section>
      <h2 class="mb-2">Routes</h2>
      <RoutesList class="panel" :catalog :routes />
    </section>
    <section>
      <h2 class="mb-2">Calls</h2>
      <div class="panel divided">
        <div v-for="target in service.calls" :key="target" class="entry"><ServiceLink :name="target" :catalog /></div>
        <StateMessage v-if="!service.calls.length" text="No service calls declared." />
      </div>
    </section>
    <section>
      <h2 class="mb-2">Infrastructure</h2>
      <div class="panel divided">
        <a v-for="item in resources" :key="resourceLink(item)" :href="resourceLink(item)" class="entry">
          <UIcon :name="sectionFor(resourcePage[item.kind]).icon" class="muted" />
          {{ resourceName(item) }} <span class="muted">{{ item.kind }}</span>
          <UIcon name="i-lucide-chevron-right" class="muted ml-auto" />
        </a>
        <StateMessage v-if="!resources.length" text="No resources declared." />
      </div>
    </section>
  </template>
</template>
