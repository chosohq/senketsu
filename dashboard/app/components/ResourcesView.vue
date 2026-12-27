<script setup lang="ts">
import type { Catalog } from '~/types'
import type { Section } from '~/utils/catalog'
const { section, catalog, params } = defineProps<{ section: Section, catalog: Catalog, params: string[] }>()
const items = catalog.resources.filter(item => resourcePage[item.kind] === section.key)
const selected = findResource(items, params)
  ?? (section.key === 'buckets' ? items[0] : undefined)
const subscription = section.key === 'pubsub' ? selectedQueue(items, params) : undefined
const toast = useToast()
const { error, pending, run } = useTask(async (signal, name: string) => {
  await dev(`cron/${encodeURIComponent(name)}`, signal, {})
  if (!signal.aborted) toast.add({ title: `Triggered ${name}`, icon: 'i-lucide-check' })
})
</script>

<template>
  <PageHeader :title="section.label" :subtitle="count(items.length, 'resource')" />
  <StateMessage v-if="!items.length" text="No resources of this type declared." :icon="section.icon" />
  <section v-else class="panel divided">
    <div v-for="item in items" :key="resourceLink(item)" class="entry" :class="{ selected: (selected ?? subscription) === item }">
      <a class="inline-row hover:underline" :href="resourceLink(item)" :aria-label="resourceName(item)">
        <UIcon :name="section.icon" class="muted" />{{ item.name }}
      </a>
      <span v-if="section.key === 'pubsub'" class="badge">{{ item.kind }}</span>
      <span class="muted">{{ resourceDetail(item) }}</span>
      <ServiceLink class="ml-auto" :name="item.service" :catalog />
      <UButton v-if="item.kind === 'cron'" :aria-label="`Run ${item.name}`" variant="outline" color="neutral" icon="i-lucide-play"
        label="Run now" :disabled="pending" @click="run(item.name)" />
      <a v-if="item.kind === 'bucket'" class="link" :href="resourceLink(item)">Browse</a>
    </div>
  </section>
  <StateMessage v-if="error" :error />
  <BucketObjects v-if="selected?.kind === 'bucket'" :name="selected.name" />
  <PubSubQueue v-else-if="subscription" :name="subscription.name" :topic="subscription.detail" />
  <StateMessage v-else-if="section.key === 'pubsub' && !selected && items.length" text="Choose a subscription by topic to inspect its queue." />
  <dl v-else-if="selected" class="panel facts divided">
    <div><dt>Name</dt><dd>{{ selected.name }}</dd></div>
    <div><dt>Kind</dt><dd>{{ selected.kind }}</dd></div>
    <div><dt>Service</dt><dd>{{ selected.service }}</dd></div>
    <div><dt>Detail</dt><dd>{{ resourceDetail(selected) }}</dd></div>
  </dl>
</template>
