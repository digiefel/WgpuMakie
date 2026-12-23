// Draw the figures of `pictures.jl` in Chromium with `web/core.js`, and compare them with the pictures of the desktop host:
//
//     node test/web/check.mjs <folder of pictures.jl>
//
// Playwright has to be installed, with its Chromium. The browser draws with the processor, so no graphics card is needed.
import { createServer } from 'node:http'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { createRequire } from 'node:module'
const { chromium } = createRequire(import.meta.url)('playwright')

const folder = process.argv[2], root = new URL('../..', import.meta.url).pathname
const TYPES = { js: 'text/javascript', wasm: 'application/wasm', html: 'text/html' }
const server = createServer((request, response) => {
  const file = request.url === '/' ? null : request.url.startsWith('/pictures/') ? folder + request.url.slice(9) : root + request.url
  response.setHeader('content-type', TYPES[file ? file.split('.').pop() : 'html'] ?? 'application/octet-stream')
  response.end(file ? readFileSync(file) : '<!doctype html><title>Figures</title>')
}).listen(0)
const software = ['--enable-unsafe-webgpu', '--enable-features=Vulkan', '--use-vulkan=swiftshader', '--use-angle=swiftshader', '--ignore-gpu-blocklist', '--enable-unsafe-swiftshader', '--no-sandbox']
const browser = await chromium.launch({ args: software })
const page = await browser.newPage()
await page.goto(`http://localhost:${server.address().port}/`)

// Draws all steps of a figure, and returns the share of pixels that differ in each by more than 20 of 255.
const draw = async ({ name, steps, moments, width, height }) => {
  const { openFigure } = await import('/web/core.js')
  const bytes = async file => new Uint8Array(await (await fetch(`/pictures/${file}`)).arrayBuffer())
  const canvas = Object.assign(document.createElement('canvas'), { width, height })
  const copy = Object.assign(document.createElement('canvas'), { width, height }).getContext('2d')
  const errors = [], figure = await openFigure(canvas, { fail: message => errors.push(message) })
  const shares = []
  // A transition has two figures, and its pictures are moments between them.
  if (moments) for (const state of [1, 2]) figure.read(await bytes(`${name}-${state}.state`), state)
  for (let step = 0; step < steps; step++) {
    if (moments) figure.move(1, 2, moments[step])
    else figure.read(await bytes(`${name}-${step}.description`))
    figure.draw(2)
    await figure.compiled()
    figure.draw(2)
    copy.drawImage(canvas, 0, 0)
    const got = copy.getImageData(0, 0, width, height).data, expected = await bytes(`${name}-${step}.pixels`)
    let wrong = 0
    for (let i = 0; i < got.length; i += 4) wrong += [0, 1, 2].some(k => Math.abs(got[i + k] - expected[i + k]) > 20)
    shares.push(wrong / (width * height))
  }
  return { shares, errors }
}

let failed = 0
const files = readdirSync(folder).filter(file => file.endsWith('.pixels'))
for (const name of new Set(files.map(file => file.replace(/-\d+\.pixels$/, '')))) {
  const steps = files.filter(file => file.startsWith(name)).length
  const moments = existsSync(`${folder}/${name}.json`) && JSON.parse(readFileSync(`${folder}/${name}.json`))
  const { shares, errors } = await page.evaluate(draw, { name, steps, moments, width: 800, height: 600 })
  const ok = !errors.length && shares.every(share => share < 0.005)
  failed += !ok
  console.log(ok ? 'ok   ' : 'FAIL ', name, 'pixels that differ:', shares.map(share => `${(100 * share).toFixed(2)} %`).join(', '), ...errors)
}
await browser.close()
server.close()
process.exit(failed ? 1 : 0)
