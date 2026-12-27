// node website/scripts/write-sizes.mjs: write how large each file of the home page is after compression into `figures/sizes.js`, for
// the list of the loaded files, and the size of the renderer into the page. It runs after the figures are saved.
import { readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { posix } from 'node:path'
import { gzipSync } from 'node:zlib'
const site = new URL('..', import.meta.url), read = path => readFileSync(new URL(path, site))
// The pages of the demos have files and figures of their own.
const own = new Set(['index.html', 'site.css']), DEMOS = /^figures\/(wind-tunnel|animated-particles|surface-and-meshes|composite-figures|presentation)\//
const follow = path => { if (own.has(path)) return; own.add(path); if (!path.startsWith('figures/')) for (const [, next] of String(read(path)).matchAll(/from '(\.[^']+)'/g)) follow(posix.join(posix.dirname(path), next)) }
follow('start-page.js')
own.delete('figures/sizes.js')
const paths = readdirSync(site, { recursive: true }).map(path => path.replaceAll('\\', '/'))
  .filter(path => own.has(path) || /^(fonts|pictures|figures)\/.*\.(html|bin|png|webp|svg|mp4|webm|woff2)$/.test(path) && !DEMOS.test(path))
const sizeOf = path => (/\.(js|css|html|svg)$/.test(path) ? gzipSync(read(path)) : read(path)).length
const lines = paths.sort((a, b) => a.localeCompare(b, 'en', { numeric: true })).map(path => `  '${path}': ${sizeOf(path)},\n`)
writeFileSync(new URL('figures/sizes.js', site), `export const SIZES = {\n${lines.join('')}}\n`)
// The page compares the renderer with other packages. Write its size there, after compression and before it.
const kilobytes = Math.round(sizeOf('figures/viewer.js') / 1000), core = read('../web/core.wasm').length + read('../web/makie.wasm').length
// The two WebAssembly files are the two long texts in `viewer.js`. What is left without them is JavaScript.
const unpacked = Math.round((core + String(read('figures/viewer.js')).replace(/'[A-Za-z0-9+/=]{1000,}'/g, '').length) / 10000) * 10
const put = (text, [before, after]) => { if (!before.test(text)) throw new Error(`index.html has no ${before}.`); return text.replace(before, after) }
writeFileSync(new URL('index.html', site), [
  [/all of this is \d+ kB/, `all of this is ${kilobytes} kB`], [/Unpacked, it is \d+ kB/, `Unpacked, it is ${unpacked} kB`],
  [/--kb:\d+"><dt>WgpuMakie<\/dt><dd>\d+ kB/, `--kb:${kilobytes}"><dt>WgpuMakie</dt><dd>${kilobytes} kB`],
].reduce(put, String(read('index.html'))))
