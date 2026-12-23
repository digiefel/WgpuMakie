// (measure.mjs) Draw the figures of `pictures.jl` in a browser with `web/core.js`, and compare them with the pictures of the desktop host:
//
//     node test/web/check.mjs <folder of pictures.jl>           in Chromium. The processor draws, so it needs no graphics card
//     node test/web/check.mjs <folder of pictures.jl> webkit    in WebKit, the browser engine of Safari, on a Mac
//
// GitHub can run only the first: WebKit finds no graphics card on its Macs, which are virtual machines.
// For Chromium, Playwright has to be installed. No window opens in either.
import { spawn } from 'node:child_process'
import { createServer } from 'node:http'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { createRequire } from 'node:module'

const folder = process.argv[2], root = new URL('..', import.meta.url).pathname
const [width, height] = [2400, 1200]
const figures = readdirSync(folder).filter(file => file.endsWith('.bin')).map(file => ({ name: file.slice(0, -4), width, height }))

// This runs in the page: draw each figure `frames` times as fast as the graphics card can, and return the milliseconds for each picture.
const draw = async ({ name, width, height }) => {
  const { openFigure } = await import('/web/core.js'), { device } = await import('/web/host.js')
  const canvas = Object.assign(document.createElement('canvas'), { width, height })
  const errors = [], figure = await openFigure(canvas, { fail: message => errors.push(message) }), card = await device()
  const bytes = new Uint8Array(await (await fetch(`/pictures/${name}.bin`)).arrayBuffer())
  let start = performance.now()
  figure.read(bytes)
  figure.draw(2, 0)
  await figure.compiled()
  figure.draw(2, 0)
  await card.queue.onSubmittedWorkDone()
  const first = performance.now() - start, times = []
  for (let k = 1; k <= __FRAMES__; k++) {
    start = performance.now()
    figure.draw(2, k / 60)
    await card.queue.onSubmittedWorkDone()
    times.push(performance.now() - start)
  }
  times.sort((a, b) => a - b)
  figure.close()
  return { shares: [first, times[__FRAMES__ >> 1], times[Math.floor(__FRAMES__ * 0.95)]].map(t => +t.toFixed(2)), errors }
}
const page = `<!doctype html><title>Figures</title><script type="module">
const draw = ${String(draw).replaceAll('__FRAMES__', process.env.FRAMES ?? 120)}, results = []
for (const figure of ${JSON.stringify(figures)})
  results.push({ name: figure.name, ...await draw(figure).catch(error => ({ shares: [], errors: [String(error)] })) })
fetch('/results', { method: 'POST', body: JSON.stringify(results) })
</script>`

const TYPES = { js: 'text/javascript', wasm: 'application/wasm' }
let arrived
const results = new Promise(resolve => (arrived = resolve))
const server = createServer(async (request, response) => {
  if (request.url === '/results') {
    let text = ''
    for await (const part of request) text += part
    response.end()
    return arrived(JSON.parse(text))
  }
  const file = request.url.startsWith('/pictures/') ? folder + request.url.slice(9) : root + request.url
  response.setHeader('content-type', request.url === '/' ? 'text/html' : TYPES[file.split('.').pop()] ?? 'application/octet-stream')
  response.end(request.url === '/' ? page : existsSync(file) ? readFileSync(file) : '')
})
await new Promise(resolve => server.listen(0, resolve))
const address = `http://localhost:${server.address().port}/`

let close
if (process.argv[3] === 'webkit') {
  const browser = spawn('swift', [`${root}/test/web/webkit.swift`, address], { stdio: 'inherit' })
  browser.on('exit', code => code === null || process.exit(1))
  close = () => browser.kill()
} else {
  const { chromium } = createRequire(import.meta.url)('playwright')
  const software = ['--enable-unsafe-webgpu', '--enable-features=Vulkan', '--use-vulkan=swiftshader', '--use-angle=swiftshader', '--ignore-gpu-blocklist', '--enable-unsafe-swiftshader', '--no-sandbox']
  const browser = await chromium.launch({ args: software })
  await (await browser.newPage()).goto(address)
  close = () => browser.close()
}

for (const { name, shares, errors } of await results) console.log(name, 'first picture, median, 95 %, in ms:', ...shares, ...errors)
await close()
server.close()
process.exit(0)
