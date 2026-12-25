// node website/scripts/write-sizes.mjs: write how large each file of the home page is after compression into `figures/sizes.js`, for
// the list of the loaded files. It runs after the figures are saved.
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
const kilobytes = Math.round(sizeOf('figures/viewer.js') / 1000)
// The page compares the viewer with other packages, so its number must be right.
if (!String(read('index.html')).includes(`<dt>WgpuMakie</dt><dd>${kilobytes} kB</dd>`)) throw new Error(`The viewer has ${kilobytes} kB, but index.html says something else.`)
