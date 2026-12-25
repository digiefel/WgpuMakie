// Draw the figures of `pictures.jl` in a browser with `web/core.js`, and compare them with the pictures of the desktop host:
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

const folder = process.argv[2], root = new URL('../..', import.meta.url).pathname
const pictures = readdirSync(folder).filter(file => file.endsWith('.pixels'))
const figures = [...new Set(pictures.map(file => file.replace(/-\d+\.pixels$/, '')))].map(name => ({
  name, width: 800, height: 600, steps: pictures.filter(file => file.startsWith(name)).length,
  // The moments of a transition, as { "moments": […] }, or the times of an animation, as { "times": […] }. With `plots`, the page gives these plots
  // other `parameters`.
  ...existsSync(`${folder}/${name}.json`) && JSON.parse(readFileSync(`${folder}/${name}.json`)),
}))

// This runs in the page. It draws all steps of a figure, and returns the share of pixels that differ in each by more than 20 of 255.
const draw = async ({ name, steps, moments, times, plots = [], parameters, width, height }) => {
  const { openFigure } = await import('/web/core.js'), { messages } = await import('/web/figures.js'), { queue } = await (await import('/web/host.js')).device()
  const bytes = async file => new Uint8Array(await (await fetch(`/pictures/${file}`)).arrayBuffer())
  const canvas = Object.assign(document.createElement('canvas'), { width, height })
  const copy = Object.assign(document.createElement('canvas'), { width, height }).getContext('2d')
  let clock = times?.[0]
  const errors = [], figure = await openFigure(canvas, { fail: message => errors.push(message) })
  const shares = []
  // The figure also draws itself when a shader is ready, so the clock of the page shows the time of the step.
  if (times) performance.now = () => 1000 * clock
  // A transition has two figures, and its pictures are moments between them.
  if (moments) for (const state of [1, 2]) figure.read(await bytes(`${name}-${state}.state`), state)
  for (let step = 0; step < steps; step++) {
    if (times) { if (!step) figure.read(await bytes(`${name}-0.description`)) }
    else if (!moments) figure.read(await bytes(`${name}-${step}.description`))
    if (!step) for (const number of plots) figure.take(messages([{ op: 'change_plot', number, parameters }]), new Map())
    const show = () => moments ? figure.drawSaved(1, 2, moments[step]) : figure.draw(2, (clock = times?.[step]))
    show()
    await figure.compiled()
    // A picture would wait while two are unfinished.
    await queue.onSubmittedWorkDone()
    show()
    copy.drawImage(canvas, 0, 0)
    const got = copy.getImageData(0, 0, width, height).data, expected = await bytes(`${name}-${step}.pixels`)
    let wrong = 0
    for (let i = 0; i < got.length; i += 4) wrong += [0, 1, 2].some(k => Math.abs(got[i + k] - expected[i + k]) > 20)
    shares.push(wrong / (width * height))
  }
  delete performance.now
  return { shares, errors }
}
const page = `<!doctype html><title>Figures</title><script type="module">
const draw = ${draw}, results = []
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

let failed = 0
for (const { name, shares, errors } of await results) {
  const ok = !errors.length && shares.every(share => share < 0.005)
  failed += !ok
  console.log(ok ? 'ok   ' : 'FAIL ', name, 'pixels that differ:', shares.map(share => `${(100 * share).toFixed(2)} %`).join(', '), ...errors)
}
await close()
server.close()
process.exit(failed ? 1 : 0)
