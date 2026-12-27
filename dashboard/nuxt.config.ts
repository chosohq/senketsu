export default defineNuxtConfig({
  compatibilityDate: '2026-12-01',
  ssr: false,
  pages: false,
  devtools: { enabled: false },
  telemetry: false,
  modules: ['@nuxt/ui'],
  css: ['~/assets/main.css'],
  ui: {
    fonts: false,
    experimental: { componentDetection: true },
    theme: { defaultVariants: { size: 'sm' } },
  },
  icon: {
    provider: 'none',
    fallbackToApi: false,
    clientBundle: { scan: { globInclude: ['app/**/*.{vue,ts}'] } },
  },
  colorMode: {
    preference: 'system',
    fallback: 'light',
    storageKey: 'senketsu-theme',
  },
  experimental: { appManifest: false, entryImportMap: false },
  hooks: {
    'build:manifest'(manifest) {
      for (const chunk of Object.values(manifest)) {
        if (chunk.isEntry) chunk.dynamicImports = []
      }
    },
  },
  app: {
    head: {
      title: 'Senketsu',
      htmlAttrs: { lang: 'en' },
      link: [
        { rel: 'icon', href: '/_nuxt/favicon.ico', sizes: '16x16 32x32 48x48 64x64' },
        { rel: 'icon', href: '/_nuxt/favicon.svg', type: 'image/svg+xml', sizes: 'any' },
      ],
    },
  },
})
