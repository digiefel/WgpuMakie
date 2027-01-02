// node website/scripts/write-lists.mjs: write the list of the demos into `figures/demos.js`, for the gallery, and how large each file of the home page is after
// compression into `figures/sizes.js`, for the list of the loaded files. The size of the renderer goes into index.html. It runs after the figures are saved.
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { posix } from 'node:path'
import { gunzipSync, gzipSync } from 'node:zlib'
const site = new URL('..', import.meta.url), read = path => readFileSync(new URL(path, site))
// Each folder in `demos` with a file `demo.json` is a demo. `place` is its place in the gallery.
const demos = readdirSync(new URL('demos/', site)).filter(name => existsSync(new URL(`demos/${name}/demo.json`, site)))
  .map(name => ({ name, ...JSON.parse(read(`demos/${name}/demo.json`)), files: readdirSync(new URL(`demos/${name}/`, site)).filter(file => file.startsWith('card.')).sort() })).sort((a, b) => a.place - b.place)
writeFileSync(new URL('figures/demos.js', site), `export const DEMOS = ${JSON.stringify(demos, null, 2)}\n`)
// The pages of the demos and the page `pipeline` have files and figures of their own. The home page loads only their cards, and the pictures that it shows itself.
const own = new Set(['index.html', 'site.css']), home = String(read('index.html'))
const isLoaded = path => { const [folder, name, file] = path.split('/'); if (folder === 'figures' && name === 'pipeline') return false; return folder === 'demos' ? file?.startsWith('card.') : !demos.some(demo => demo.name === name) || file === 'card.html' || home.includes(path) }
const follow = path => { if (own.has(path)) return; own.add(path); if (!path.startsWith('figures/')) for (const [, next] of String(read(path)).matchAll(/from '(\.[^']+)'/g)) follow(posix.join(posix.dirname(path), next)) }
follow('start-page.js')
own.delete('figures/sizes.js')
const paths = readdirSync(site, { recursive: true }).map(path => path.replaceAll('\\', '/'))
  .filter(path => own.has(path) || /^(fonts|pictures|figures|demos)\/.*\.(html|bin|png|webp|svg|mp4|webm|woff2)$/.test(path) && isLoaded(path) || /^demos\/[^/]+\/card\.js$/.test(path))
const sizeOf = path => (/\.(js|css|html|svg)$/.test(path) ? gzipSync(read(path)) : read(path)).length
const lines = paths.sort((a, b) => a.localeCompare(b, 'en', { numeric: true })).map(path => `  '${path}': ${sizeOf(path)},\n`)
writeFileSync(new URL('figures/sizes.js', site), `export const SIZES = {\n${lines.join('')}}\n`)
// The page compares the renderer with other packages. Write its size there, after compression and before it.
const kilobytes = Math.round(sizeOf('figures/viewer.js') / 1000)
// The two WebAssembly files are the two long texts in `viewer.js`, compressed. What is left without them is JavaScript.
let programs = 0
const script = String(read('figures/viewer.js')).replace(/'([A-Za-z0-9+/=]{1000,})'/g, (_, text) => { programs += gunzipSync(Buffer.from(text, 'base64')).length; return '' })
const unpacked = Math.round((programs + script.length) / 10000) * 10
const put = (text, [before, after]) => { if (!before.test(text)) throw new Error(`index.html has no ${before}.`); return text.replace(before, after) }
if (kilobytes > 100) throw new Error(`The renderer has ${kilobytes} kB, but its title on the website says that it fits in 100 kB.`)
// The functions beside the stars are those that move them.
const shown = [...home.matchAll(/<div class="code"[^>]*>.*?<pre>(.*?)<\/pre>/gs)].flatMap(([, code]) => code.replace(/<[^>]*>/g, '').match(/^function .*?^end$/ms) ?? []).map(String)
if (!shown.length) throw new Error('index.html has no functions beside the stars.')
for (const code of shown) if (!String(read('scripts/stars.jl')).includes(`\n${code}\n`)) throw new Error(`scripts/stars.jl has another version of this code in index.html:\n${code}`)
writeFileSync(new URL('index.html', site), [
  [/The renderer bundle is \d+ kB compressed with gzip/, `The renderer bundle is ${kilobytes} kB compressed with gzip`],
  [/Unpacked, it is \d+ kB/, `Unpacked, it is ${unpacked} kB`],
  [/--kb:\d+"><dt>WgpuMakie<\/dt><dd>\d+ kB/, `--kb:${kilobytes}"><dt>WgpuMakie</dt><dd>${kilobytes} kB`],
].reduce(put, home))
