import { readFile, writeFile } from 'node:fs/promises'

const root = new URL('../.output/public/', import.meta.url)
const page = new URL('index.html', root)
const html = await readFile(page, 'utf8')
const scripts = []
const external = html.replace(/<script>(.*?)<\/script>/gs, (_, script) => {
  scripts.push(script)
  return scripts.length === 1 ? '<script src="/_nuxt/bootstrap.js"></script>' : ''
})

if (!scripts.length || /<script(?![^>]*(?:\bsrc=|type="application\/json"))/.test(external)) {
  throw new Error('Unexpected inline script markup. Check the generated page against the dashboard CSP.')
}
await writeFile(new URL('_nuxt/bootstrap.js', root), scripts.join(';\n'))
await writeFile(page, external)
