// Time each pass on the graphics card, for the figures of this folder, in Chromium without a window:
//
//     node measure/passes.mjs          on the graphics card
//     node measure/passes.mjs before   the same with web/core-before.wasm, which doesn't sort the markers
//     node measure/passes.mjs software on the processor, to try this script
import { createServer } from 'node:http'
import { existsSync, readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
const root = new URL('..', import.meta.url).pathname
const TYPES = { js: 'text/javascript', wasm: 'application/wasm' }
const isBefore = process.argv.includes('before')
const server = createServer((request, response) => {
  const file = root + request.url.slice(1).replace(/core\.wasm$/, isBefore ? 'core-before.wasm' : 'core.wasm')
  response.setHeader('content-type', request.url === '/' ? 'text/html' : TYPES[file.split('.').pop()] ?? 'application/octet-stream')
  response.end(request.url === '/' ? '<!doctype html>' : existsSync(file) ? readFileSync(file) : '')
})
await new Promise(resolve => server.listen(0, resolve))
const isSoftware = process.argv.includes('software')
const { chromium } = createRequire(import.meta.url)('playwright')
const browser = await chromium.launch(isSoftware ?
  { args: ['--enable-unsafe-webgpu', '--enable-features=Vulkan', '--use-vulkan=swiftshader', '--use-angle=swiftshader', '--ignore-gpu-blocklist', '--enable-unsafe-swiftshader', '--no-sandbox', '--enable-dawn-features=allow_unsafe_apis,disable_timestamp_query_conversion'] } :
  { channel: 'chromium', args: ['--enable-unsafe-webgpu', '--enable-webgpu-developer-features'] })
const page = await browser.newPage()
await page.goto(`http://localhost:${server.address().port}/`)
console.log(await page.evaluate(async () => { const a = await navigator.gpu.requestAdapter(); return [a.info.vendor, a.info.architecture, a.info.device, a.info.description].join(' ') }))
const measure = async ({ name, frames, moves, size, warm }) => {
  // The device gets the feature that times passes, and each pass says when it begins and ends.
  if (!window.timing) {
    const T = (window.timing = { on: false, passes: [], set: null })
    const request = GPUAdapter.prototype.requestDevice
    GPUAdapter.prototype.requestDevice = async function (o = {}) { return (T.device = await request.call(this, { ...o, requiredFeatures: [...(o.requiredFeatures ?? []), 'timestamp-query'] })) }
    for (const kind of ['beginComputePass', 'beginRenderPass']) {
      const begin = GPUCommandEncoder.prototype[kind]
      GPUCommandEncoder.prototype[kind] = function (o = {}) {
        if (!T.on || T.passes.length >= 100) return begin.call(this, o)
        const at = 2 * T.passes.length, pass = { kind: kind.slice(5), work: '' }
        T.passes.push(pass)
        const encoder = begin.call(this, { ...o, timestampWrites: { querySet: T.set, beginningOfPassWriteIndex: at, endOfPassWriteIndex: at + 1 } })
        for (const f of ['draw', 'drawIndirect', 'drawIndexed', 'dispatchWorkgroups', 'dispatchWorkgroupsIndirect']) {
          const old = encoder[f]
          if (old) encoder[f] = (...a) => { pass.work += `${f}(${a.filter(x => typeof x === 'number')}) `; return old.apply(encoder, a) }
        }
        return encoder
      }
    }
  }
  const T = window.timing
  const { openFigure } = await import('/web/core.js'), { device } = await import('/web/host.js')
  const canvas = Object.assign(document.createElement('canvas'), { width: size[0], height: size[1] })
  const errors = [], figure = await openFigure(canvas, { fail: message => errors.push(message) }), card = (await device()).queue ? await device() : T.device
  // A large figure is compressed.
  const file = await fetch(`/measure/${name}.bin${name === 'blob' ? '.gz' : ''}`)
  figure.read(new Uint8Array(await new Response(name === 'blob' ? file.body.pipeThrough(new DecompressionStream('gzip')) : file.body).arrayBuffer()))
  figure.draw(2, 0)
  await figure.compiled()
  // The time of an animation stands still until its shaders are compiled.
  for (let k = 1; k < 20; k++) { figure.draw(2, k / 60); await figure.compiled(); await card.queue.onSubmittedWorkDone() }
  let now = 20 / 60
  for (let k = 0; k < warm; k++) { figure.draw(2, (now += 1 / 60)); if (k % 4 === 0) await card.queue.onSubmittedWorkDone() }
  const times = []
  for (let k = 20; k < 20 + frames; k++) { const t = performance.now(); figure.draw(2, (now += moves ? 1.001 / 60 : 0)); await card.queue.onSubmittedWorkDone(); times.push(performance.now() - t) }
  times.sort((a, b) => a - b)
  T.set ??= card.createQuerySet({ type: 'timestamp', count: 256 })
  const sums = new Map()
  for (let k = 0; k < (warm < 0 ? 2 : 20); k++) {
    T.on = true, T.passes = []
    figure.draw(2, (now += moves ? 1.001 / 60 : 0))
    T.on = false
    const count = 2 * T.passes.length, a = card.createBuffer({ size: 8 * count, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC }), b = card.createBuffer({ size: 8 * count, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST })
    const encoder = card.createCommandEncoder()
    encoder.resolveQuerySet(T.set, 0, count, a, 0), encoder.copyBufferToBuffer(a, 0, b, 0, 8 * count)
    card.queue.submit([encoder.finish()])
    await b.mapAsync(GPUMapMode.READ)
    const v = new BigUint64Array(b.getMappedRange())
    T.passes.forEach((p, i) => { const key = `${i} ${p.kind} ${p.work.slice(0, 90)}`, s = sums.get(key) ?? []; s.push(Number(v[2 * i + 1] - v[2 * i]) / 1e6); sums.set(key, s) })
  }
  figure.close()
  const median = s => s.sort((a, b) => a - b)[s.length >> 1]
  return { median: times[frames >> 1], passes: [...sums].map(([k, s]) => [k, median(s)]), errors }
}
const frames = isSoftware ? 3 : 60
const cases = isSoftware ? [['1M', true, [600, 300], 0]] :
  [['1M', true, [2400, 1200], 0], ['1M', true, [2400, 1200], 600], ['1M-ordered', true, [2400, 1200], 0], ['1M-ordered', true, [2400, 1200], 600], ['1M-ordered', true, [2400, 1200], 3000], ['blob', true, [1600, 1200], 0], ['blob', true, [1600, 1200], 600]]
for (const [name, moves, size, warm] of cases) {
  const r = await page.evaluate(measure, { name, moves, size, frames, warm })
  console.log(`\n${name} ${size}, after ${warm} pictures: ${r.median.toFixed(2)} ms for a picture`, ...r.errors)
  for (const [key, ms] of r.passes) console.log(`  ${ms.toFixed(2).padStart(7)} ms  ${key}`)
}
await browser.close()
server.close()
