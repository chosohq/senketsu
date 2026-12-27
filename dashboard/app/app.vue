<script setup lang="ts">
import { useEventListener, useMediaQuery } from '@vueuse/core'
import type { Catalog } from '~/types'

const { data: catalog, pending, error, run: load } = useTask(signal => dev<Catalog>('catalog', signal))
const fragment = ref(location.hash)
const route = computed(() => parseHash(fragment.value))
const section = computed(() => route.value.section)
const params = computed(() => route.value.params)
const page = computed(() => section.value.key)
const mobile = useMediaQuery('(max-width: 800px)')
const compact = ref(false)
const menu = ref(false)
const search = ref(false)
const main = useTemplateRef('main')
const theme = useColorMode()
const nextTheme = computed(() => theme.value === 'dark' ? 'light' : 'dark')
const shortcut = /Mac|iPhone|iPad/.test(navigator.platform) ? '⌘ K' : 'Ctrl K'

useHead(() => ({ title: [section.value.label, catalog.value?.app, 'Senketsu'].filter(Boolean).join(' · ') }))
useEventListener(window, 'hashchange', () => { fragment.value = location.hash })
useEventListener(window, 'keydown', (event) => {
  if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k' && catalog.value) {
    event.preventDefault()
    if (!document.querySelector('[role="dialog"]')) search.value = true
  }
})
watch(mobile, () => { menu.value = false })
watch(fragment, () => {
  menu.value = search.value = false
  window.scrollTo(0, 0)
  main.value?.focus({ preventScroll: true })
})
load()
</script>

<template>
  <UApp :toaster="{ position: 'bottom-right', duration: 2500 }">
    <a href="#main" class="skip" @click.prevent="main?.focus()">Skip to content</a>
    <div class="shell" :class="{ compact: compact && !mobile }">
      <Sidebar v-if="!mobile" :catalog :route :compact :pending @toggle="compact = !compact" @reload="load()" />
      <LazyUSlideover v-else-if="menu" v-model:open="menu" side="left" title="Navigation" :ui="{ content: 'w-64' }">
        <template #content>
          <Sidebar :catalog :route :pending @toggle="menu = false" @navigate="menu = false" @reload="load(); menu = false" />
        </template>
      </LazyUSlideover>
      <div class="workspace">
        <header class="topbar">
          <UButton v-if="mobile" icon="i-lucide-menu" variant="ghost" color="neutral" aria-label="Open navigation" @click="menu = true" />
          <nav class="crumbs" aria-label="Breadcrumb">
            <img v-if="mobile" :src="'/_nuxt/favicon.svg'" alt="Senketsu" width="21" height="21">
            <a href="#overview" class="truncate">{{ catalog?.app ?? 'Senketsu' }}</a>
            <span>/</span>
            <a :href="hash(page)" class="truncate current">{{ section.label }}</a>
            <template v-if="params[0] && !mobile">
              <span>/</span><span class="truncate">{{ params[0] }}</span>
            </template>
          </nav>
          <button type="button" class="quick" aria-label="Search or jump to" aria-keyshortcuts="Control+k Meta+k" :disabled="!catalog" @click="search = true">
            <UIcon name="i-lucide-search" />
            <template v-if="!mobile">Search or jump to… <kbd>{{ shortcut }}</kbd></template>
          </button>
          <UButton :icon="nextTheme === 'dark' ? 'i-lucide-moon' : 'i-lucide-sun'"
            color="neutral" variant="ghost" :aria-label="`Switch to ${nextTheme} theme`"
            :title="`Switch to ${nextTheme} theme`" @click="theme.preference = nextTheme" />
        </header>
        <main id="main" ref="main" tabindex="-1">
          <StateMessage v-if="error" :error @retry="load()" />
          <StateMessage v-else-if="pending || !catalog" loading text="Connecting to Senketsu…" />
          <div v-else :key="fragment" class="stack">
            <OverviewView v-if="page === 'overview'" :catalog />
            <LazyCatalogView v-else-if="page === 'catalog'" :catalog />
            <LazyComputeView v-else-if="page === 'compute'" :catalog :name="params[0]" />
            <LazyRequestsView v-else-if="page === 'requests'" :catalog :params />
            <LazyTracesView v-else-if="page === 'traces'" :catalog :id="params[0]" />
            <LazyDatabaseView v-else-if="page === 'databases'" :catalog :name="params[0]" />
            <LazyResourcesView v-else :catalog :section :params />
          </div>
        </main>
      </div>
    </div>
    <LazyQuickSearch v-if="catalog && search" :catalog @close="search = false" />
  </UApp>
</template>

<style scoped>
.skip { position: fixed; top: -5rem; left: 1rem; padding: 8px; background: var(--ui-bg); z-index: 10; }
.skip:focus { top: 8px; }
.shell { --rail: 208px; display: grid; width: 100%; min-height: 100dvh; grid-template-columns: var(--rail) minmax(0, 1fr); }
.shell.compact { --rail: 52px; }
.workspace { min-width: 0; }
.topbar { height: 42px; display: flex; align-items: center; gap: 10px; border-bottom: 1px solid var(--line); padding: 0 18px; }
.crumbs, .quick { display: flex; align-items: center; gap: 8px; color: var(--muted); font-size: 12px; }
.crumbs { min-width: 0; }
.crumbs a:hover { color: var(--accent); }
.crumbs .current { color: var(--text); font-weight: 500; }
.crumbs span:not(.truncate) { color: var(--divider); }
.quick { margin-left: auto; white-space: nowrap; padding: 4px 8px; width: 215px; background: var(--subtle); border: 1px solid var(--line); border-radius: 6px; }
.quick:hover { border-color: var(--divider); }
kbd { margin-left: auto; font: inherit; font-size: 11px; }
main { padding: 24px clamp(20px, 2vw, 36px) 28px; outline: none; }
@media (max-width: 800px) {
  .shell { display: block; }
  .topbar { padding: 0 10px; gap: 6px; }
  .quick { background: none; width: auto; border: none; }
  main { padding: 20px 16px 36px; }
}
</style>
