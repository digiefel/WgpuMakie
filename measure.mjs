// node measure.mjs [width=1512] [height=860] [scale=2]: how long the graphics card takes for each picture of the change from a scatter plot to one with
// two histograms, with the viewer in `before` and the one in `after`. Opens no window. Needs Playwright.
import { createRequire } from 'module'
import http from 'http'
import fs from 'fs'
import path from 'path'
const { chromium } = createRequire(process.cwd() + '/')('playwright')
const here = import.meta.dirname, [width = 1512, height = 860, scale = 2] = process.argv.slice(2).map(Number), mac = process.platform === 'darwin'
const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' }
const server = http.createServer((q, a) => {
  if (q.url === '/') { a.writeHead(200, { 'content-type': 'text/html' }); return a.end('<!DOCTYPE html><body style="margin:0"><canvas></canvas>') }
  const file = path.join(here, q.url)
  if (!fs.existsSync(file)) { a.writeHead(404); return a.end() }
  a.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream' }); a.end(fs.readFileSync(file))
}).listen(0)
const flags = mac ? ['--enable-unsafe-webgpu'] : '--enable-unsafe-webgpu --enable-features=Vulkan --use-vulkan=swiftshader --use-angle=swiftshader --use-webgpu-adapter=swiftshader --ignore-gpu-blocklist --enable-unsafe-swiftshader --no-sandbox'.split(' ')
const browser = await chromium.launch(mac ? { channel: 'chromium', args: flags } : { args: flags })
for (const viewer of mac ? ['before', 'after', 'before', 'after'] : ['before', 'after']) {
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: scale })
  page.on('pageerror', e => console.log('ERROR', e.message)); page.on('console', m => m.type() === 'error' && console.log('console', m.text().slice(0, 400)))
  await page.goto(`http://localhost:${server.address().port}/`)
  const result = await page.evaluate(async ([viewer, N]) => {
    const { openFigure } = await import(`/${viewer}/core.js`), { device } = await import(`/${viewer}/host.js`), card = await device()
    const canvas = document.querySelector('canvas'); canvas.width = innerWidth * devicePixelRatio; canvas.height = innerHeight * devicePixelRatio; canvas.style.width = '100%'
    let passes = 0
    const begin = GPUCommandEncoder.prototype.beginRenderPass; GPUCommandEncoder.prototype.beginRenderPass = function (...a) { passes++; return begin.apply(this, a) }
    const figure = await openFigure(canvas), px = Math.min(canvas.width / 1280, canvas.height / 720), out = { viewer, canvas: `${canvas.width} x ${canvas.height}`, card: [card.adapterInfo?.vendor, card.adapterInfo?.architecture].join(' ') }
    for (const k of [1, 2]) figure.read(new Uint8Array(await (await fetch(`/figure-${k}.bin`)).arrayBuffer()), k)
    for (const m of [0, 0.5, 1]) { figure.move(1, 2, m); figure.draw(px); await figure.compiled(); figure.draw(px); await figure.compiled() }
    for (const [name, at] of [['scatter plot', () => 0], ['change', t => 0.02 + 0.96 * t], ['with histograms', () => 1]]) {
      const times = []; passes = 0
      for (let i = 0; i < N; i++) {
        await new Promise(requestAnimationFrame)
        const start = performance.now(); figure.move(1, 2, at(i / N)); figure.draw(px); await card.queue.onSubmittedWorkDone(); times.push(performance.now() - start)
      }
      times.sort((a, b) => a - b)
      out[name] = { passes: passes / N, median: +times[N >> 1].toFixed(1), 'one in ten over': +times[Math.floor(0.9 * N)].toFixed(1) }
    }
    figure.move(1, 2, 0.6); figure.draw(px)
    return out
  }, [viewer, mac ? 120 : 1])
  console.log(JSON.stringify(result))
  if (!mac) await page.screenshot({ path: path.join('/tmp', `${viewer}.png`) })
  await page.close()
}
process.exit()
