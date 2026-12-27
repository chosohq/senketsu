<script setup lang="ts">
import type { Catalog } from '~/types'
const { catalog, params } = defineProps<{ catalog: Catalog, params: string[] }>()
const routes = publicRoutes(catalog)
const choices = routes.map(r => ({ label: `${r.service} · ${r.method} ${r.path}`, value: requestLink(r) }))
const route = routes.find(r => r.service === params[0] && r.method === params[1] && r.path === params[2]) ?? routes[0]
const path = ref(route?.path)
const hasBody = route && !['HEAD', 'GET'].includes(route.method)
const body = ref(route?.path === '/orders' && route.method === 'POST'
  ? pretty({ shopper: '', total: 0, currency: '' })
  : '{}')

function changeEndpoint(value: string) {
  location.hash = value
}

const { data, pending, error, run: send } = useTask(async (signal) => {
  if (!route || !path.value) throw new Error('Choose a public route.')
  const url = new URL(path.value, location.origin)
  if (url.origin !== location.origin || /^\/dev(?:\/|$)/.test(decodeURIComponent(url.pathname))) {
    throw new Error('Use an application path on this server.')
  }
  const json = hasBody && body.value ? body.value : undefined
  if (json) JSON.parse(json)
  const start = performance.now()
  const response = await fetch(url, {
    method: route.method, signal, body: json, redirect: 'error', cache: 'no-store',
    headers: json ? { 'Content-Type': 'application/json' } : {},
  })
  let text = await response.text()
  const elapsed = duration((performance.now() - start) * 1000)
  if (text && response.headers.get('content-type')?.includes('json')) {
    try { text = pretty(JSON.parse(text)) } catch {}
  }
  return { status: response.status, title: response.statusText, text, elapsed }
})
</script>

<template>
  <PageHeader title="Requests" :subtitle="count(routes.length, 'public route')" />
  <StateMessage v-if="!route" text="No public routes declared." />
  <template v-else>
    <div class="toolbar">
      <USelect class="w-80" icon="i-lucide-send" :model-value="requestLink(route)" :items="choices"
        aria-label="Endpoint" @update:model-value="changeEndpoint" />
      <ServiceLink :catalog :name="route.service" />
    </div>
    <form class="panel panel-body stack" @submit.prevent="send()">
      <div class="row">
        <span class="method" :data-method="route.method">{{ route.method }}</span>
        <UInput v-model="path" class="grow" :ui="{ base: 'font-mono' }" required aria-label="Request path" spellcheck="false" />
        <UButton type="submit" icon="i-lucide-play" :loading="pending" label="Send" />
      </div>
      <label v-if="hasBody">Body <small class="muted ml-1">application/json</small>
        <UTextarea v-model="body" class="mt-2" :rows="7" spellcheck="false" aria-label="Request body" />
      </label>
    </form>
    <section class="panel">
      <div class="panel-head">
        <h2>Response</h2>
        <a class="link inline-row" href="#traces">Traces <UIcon name="i-lucide-arrow-right" /></a>
      </div>
      <div aria-live="polite">
        <StateMessage v-if="pending" loading text="Sending…" />
        <StateMessage v-else-if="error" :error />
        <StateMessage v-else-if="!data" icon="i-lucide-terminal" text="Send a request to see its response." />
        <div v-else class="px-4 pb-4">
          <div class="row mb-3">
            <span class="badge dot" :class="{ failed: data.status >= 400 }">{{ data.status }} {{ data.title }}</span>
            <span class="muted">{{ data.elapsed }}</span>
          </div>
          <CodeBlock v-if="data.text" :text="data.text" />
          <StateMessage v-else text="Empty response." />
        </div>
      </div>
    </section>
  </template>
</template>
