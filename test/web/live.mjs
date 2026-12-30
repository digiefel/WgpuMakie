// Use a figure in a browser as a user does: draw it, zoom with the wheel, drag, pinch, press a key, change the size and the data. Chromium
// draws it with the processor, and no window opens.
//
//     node test/web/live.mjs <Julia project with WgpuMakie> [<folder for pictures>]
import { spawn } from 'node:child_process'
import { createServer } from 'node:http'
import { existsSync, readFileSync } from 'node:fs'
import { createInterface } from 'node:readline'
import { createRequire } from 'node:module'

const [, , project, pictures] = process.argv, root = new URL('../..', import.meta.url).pathname
const { chromium } = createRequire(import.meta.url)('playwright')
const TYPES = { js: 'text/javascript', wasm: 'application/wasm' }
const server = createServer((request, response) => {
  response.setHeader('content-type', TYPES[request.url.split('.').pop()] ?? 'text/html')
  response.end(request.url === '/' ? '<!doctype html><body style="margin: 0"><div id="figure" style="width: 600px; height: 450px"></div>' : existsSync(root + request.url) ? readFileSync(root + request.url) : '')
})
await new Promise(resolve => server.listen(0, resolve))

const software = ['--enable-unsafe-webgpu', '--enable-features=Vulkan', '--use-vulkan=swiftshader', '--use-angle=swiftshader', '--ignore-gpu-blocklist', '--enable-unsafe-swiftshader', '--no-sandbox']
const browser = await chromium.launch({ args: software })
const page = await (await browser.newContext({ viewport: { width: 800, height: 600 }, deviceScaleFactor: 2, hasTouch: true })).newPage()
const errors = []
page.on('pageerror', error => errors.push(String(error)))
page.on('console', message => message.type() === 'error' && errors.push(message.text()))

const julia = spawn('julia', [`--project=${project}`, `${root}/test/web/live.jl`], { stdio: ['pipe', 'pipe', 'inherit'] })
const say = line => julia.stdin.write(line + '\n')
const first = []
let opened = false, answer
// How long a message takes from Julia to the browser, and also back, in milliseconds.
let delay = 0
const later = f => delay ? setTimeout(f, delay) : f()
createInterface({ input: julia.stdout }).on('line', line => {
  if (line[0] === 'S') return answer(line.slice(1).split(' '))
  if (line[0] !== 'M') return console.log(line)
  if (opened) later(() => page.evaluate(text => window.receive(text), line.slice(1)).catch(() => {}))
  else first.push(line.slice(1))
})
const wait = ms => new Promise(resolve => setTimeout(resolve, ms))
const until = async (what, test) => { for (let i = 0; i < 300; i++) { if (await test()) return; await wait(100) } throw new Error(`Never: ${what}`) }
const state = async () => {
  const numbers = await new Promise(resolve => { answer = resolve; say('S') })
  const [width, height, x, y, w, h, mouseX, mouseY, placeX, placeY, piece] = numbers.map(Number)
  return { width, height, x, y, w, h, mouseX, mouseY, placeX, placeY, piece, keys: numbers[11] }
}
let failed = 0
const check = (name, ok, ...rest) => { failed += !ok; console.log(ok ? 'ok   ' : 'FAIL ', name, ...ok ? [] : rest) }
const near = (a, b, tolerance = 1) => Math.abs(a - b) <= tolerance

await until('the first messages', () => first.length > 0)
await page.exposeFunction('tellJulia', line => { later(() => say(line)) })
await page.goto(`http://localhost:${server.address().port}/`)
opened = true
await page.evaluate(async first => {
  const { openViewer } = await import('/web/page.js')
  const bytes = text => Uint8Array.from(atob(text), c => c.charCodeAt(0))
  const text = bytes => btoa(String.fromCharCode(...bytes))
  const early = []
  window.receive = message => early.push(message)
  const viewer = window.viewer = await openViewer(document.getElementById('figure'), first.map(bytes), message => window.tellJulia('E' + text(message)), { applied: count => window.tellJulia('C' + count) })
  viewer.receive(early.map(bytes))
  window.receive = message => viewer.receive([bytes(message)])
}, first)

// Whether the figure is red at a place of the figure in Julia, which counts from the lower left.
const shot = async name => page.screenshot({ path: `${pictures ?? '/tmp'}/${name}.png` })
const isRed = async (x, y) => {
  const { width, height } = await page.evaluate(() => { const { width, height } = document.getElementById('figure').getBoundingClientRect(); return { width, height } })
  const png = await page.screenshot({ clip: { x: Math.round(x), y: Math.round(height - y), width: 1, height: 1 } })
  return page.evaluate(async data => {
    const picture = await createImageBitmap(await (await fetch(`data:image/png;base64,${data}`)).blob())
    const copy = new OffscreenCanvas(1, 1).getContext('2d')
    copy.drawImage(picture, 0, 0)
    const [r, g] = copy.getImageData(0, 0, 1, 1).data
    return r > 200 && g < 60
  }, png.toString('base64'))
}
// Where the middle of the red places is in the column `x` of the browser window, from the top, or undefined if there is none.
const redIn = async x => {
  const png = await page.screenshot({ clip: { x: Math.round(x), y: 0, width: 1, height: 500 } })
  return page.evaluate(async data => {
    const picture = await createImageBitmap(await (await fetch(`data:image/png;base64,${data}`)).blob())
    const copy = new OffscreenCanvas(picture.width, picture.height).getContext('2d')
    copy.drawImage(picture, 0, 0)
    const { data: colors } = copy.getImageData(0, 0, 1, picture.height), places = []
    for (let y = 0; y < picture.height; y++) if (colors[4 * y] > 200 && colors[4 * y + 1] < 60) places.push(y)
    return places.length ? places.reduce((a, b) => a + b) / places.length : undefined
  }, png.toString('base64'))
}
const showsPoint = () => until('the second marker is red', async () => { const { placeX, placeY } = await state(); return isRed(placeX, placeY) })

try {
  const start = await state()
  check('the browser gives the figure its size', start.width === 600 && start.height === 450, start)
  await showsPoint(); check('the browser draws the figure', true); await shot('first')
  check('Julia finds the marker under the pointer', start.piece === 2, start)

  // The marker stays under the pointer while the user zooms.
  const [x, y] = [start.placeX, 450 - start.placeY]
  await page.mouse.move(x, y)
  await until('the pointer moves', async () => { const { mouseX, mouseY } = await state(); return near(mouseX, start.placeX) && near(mouseY, start.placeY) })
  check('the pointer is where the user sees it', true)
  await page.mouse.wheel(0, -120)
  await until('a zoom', async () => (await state()).w < 0.9 * start.w)
  check('the wheel zooms', true); await showsPoint()

  // Makie zooms only along x while the user holds x, which works before any click on the figure.
  await page.keyboard.press('KeyX')
  await until('a key without a click', async () => (await state()).keys?.split(',').includes('x'))
  check('a key reaches Makie while the mouse is over the figure', true)

  const zoomed = await state()
  await page.mouse.down({ button: 'right' }); await page.mouse.move(x + 40, y, { steps: 4 }); await page.mouse.up({ button: 'right' })
  await until('a pan', async () => (await state()).x < zoomed.x - 0.01)
  check('the right button pans', near((await state()).w, zoomed.w, 1e-6)); await showsPoint()

  await page.mouse.click(x, y)
  await page.keyboard.press('KeyA')
  await until('a key', async () => (await state()).keys?.includes('a'))
  check('a key reaches Makie', true)
  // A German keyboard on Windows types @ with AltGr, which counts as Ctrl and Alt.
  const left = await page.evaluate(() => {
    const press = options => {
      const [down, up] = ['keydown', 'keyup'].map(name => new KeyboardEvent(name, { cancelable: true, ...options })), canvas = document.querySelector('canvas')
      const left = canvas.dispatchEvent(down)
      canvas.dispatchEvent(up)
      return left
    }
    press({ key: '@', code: 'KeyQ', ctrlKey: true, altKey: true, modifierAltGraph: true })
    return press({ key: 'F5', code: 'F5' })
  })
  await until('a character', async () => (await state()).keys?.includes('typed-@'))
  check('a character typed with AltGr reaches Makie', true)
  check('F5 stays with the browser', left)
  await page.keyboard.press('Control+b')
  await until('Ctrl + B', async () => (await state()).keys.split(',').includes('b'))
  check('Ctrl + B is a command and types no letter', !(await state()).keys.includes('typed-b'))

  const send = await page.context().newCDPSession(page)
  const touch = (type, ...points) => send.send('Input.dispatchTouchEvent', { type, touchPoints: points.map(([x, y], id) => ({ x, y, id })) })
  const before = await state()
  await touch('touchStart', [280, 200]); await touch('touchStart', [280, 200], [320, 200])
  for (const d of [10, 20, 30, 40]) await touch('touchMove', [280 - d, 200], [320 + d, 200])
  await touch('touchEnd')
  await until('a pinch', async () => (await state()).w < 0.7 * before.w)
  check('two fingers beside each other stretch only x', near((await state()).h, before.h, 1e-6), await state())
  const tap = () => Promise.all([touch('touchStart', [300, 200]), touch('touchEnd')])
  // All at once: on a slow machine, the browser can take longer to answer the first tap than the two may lie apart.
  const twoTaps = () => Promise.all([tap(), tap()])
  await twoTaps()
  await until('a double tap', async () => near((await state()).w, start.w, 1e-3))
  check('two taps show the whole axis', true)

  // The connection is slow now: the answer of Julia takes two seconds. The marker stays under the finger all the time.
  await showsPoint()
  delay = 1000
  await touch('touchStart', [x, y]); await touch('touchMove', [x + 10, y])
  const began = Date.now(), away = []
  for (let i = 1; i <= 10; i++) {
    await touch('touchMove', [x + 10 + 10 * i, y])
    away.push(await isRed(x + 10 * i, 450 - y))
  }
  const took = Date.now() - began
  while (Date.now() < began + took + 2500) away.push(await isRed(x + 100, 450 - y))
  await touch('touchEnd')
  check(`an axis stays under the finger, before and after the answer (${away.length} times)`, away.every(Boolean), away)
  delay = 0; await wait(1200)
  const settled = await state()
  check('Makie has the same limits in the end', near(settled.placeX, x + 100) && near(settled.w, start.w, 1e-6), settled)
  await twoTaps()
  await until('a double tap', async () => near((await state()).x, start.x, 1e-3))

  await touch('touchStart', [x - 60, y - 10]); await wait(700)
  for (const i of [1, 2, 3]) await touch('touchMove', [x - 60 + 40 * i, y - 10 + 25 * i])
  await touch('touchEnd')
  await until('a rectangle', async () => (await state()).w < 0.9 * start.w)
  check('a finger that holds first draws the rectangle to zoom', true)
  await twoTaps()
  await until('a double tap', async () => near((await state()).w, start.w, 1e-3))

  // The bar has its three buttons at the upper right: zoom, select and tooltips. A drag that selects doesn't zoom. The first tap shows
  // the bar, and presses no button. The bar then stays after the finger lifts.
  await page.mouse.move(700, 500); await wait(500)
  const slide = async () => { for (const [i, type] of [[0, 'touchStart'], [1, 'touchMove'], [2, 'touchMove'], [3, 'touchMove']]) await touch(type, [x - 60 + 30 * i, y]); await touch('touchEnd') }
  const tapOn = async i => { await touch('touchStart', [600 - 6 - 26 * (3 - i) + 13, 19]); await touch('touchEnd'); await wait(500) }
  await tapOn(1); await slide()
  await until('a finger that moves the axis', async () => (await state()).x < start.x - 0.1)
  await tapOn(1)
  const selecting = await state()
  await slide(); await wait(500)
  check('a tap on the bar that shows chooses the tool for selecting', near((await state()).x, selecting.x, 1e-6))
  await tapOn(0); await twoTaps()
  await until('a double tap', async () => near((await state()).x, start.x, 1e-3))
  check('a tap on the bar leaves the tool again', true)

  const press = async i => { await page.mouse.move(600 - 6 - 26 * (3 - i) + 13, 19); await page.mouse.down(); await page.mouse.up() }
  const drag = async () => { await page.mouse.move(x - 60, y - 10); await page.mouse.down(); await page.mouse.move(x + 60, y + 60, { steps: 4 }); await page.mouse.up() }
  await page.mouse.move(300, 300); await press(2); await press(1); await drag()
  await page.mouse.move(x, y)
  await until('the pointer returns', async () => { const { mouseX, mouseY } = await state(); return near(mouseX, x) && near(450 - mouseY, y) })
  check('a drag with the tool for selecting leaves the axis as it is', near((await state()).w, start.w, 1e-3)); await wait(1000); await shot('tools')
  await press(0); await drag()
  await until('a zoom into a rectangle', async () => (await state()).w < 0.9 * start.w)
  check('a drag with the tool for zooming zooms', true)

  await page.evaluate(() => { const { style } = document.getElementById('figure'); style.width = '700px'; style.height = '500px' })
  await until('a new size', async () => { const { width, height } = await state(); return width === 700 && height === 500 })
  await showsPoint(); check('the figure follows the size of its element', true); await shot('resized')
  say('Y3 2 1')
  await until('the marker moves away', async () => { const { placeX, placeY } = await state(); return !(await isRed(placeX, placeY)) })
  check('the figure follows the data', true)
  say('Y3 3 1'); await showsPoint()
  const { placeX: column, y: low, h: high } = await state()
  const other = low + (low + high / 2 < 3 ? 0.2 : 0.8) * high
  // Whether the marker moves to another place within 12 seconds after `line`, and shows in each frame.
  const moves = async (name, line) => {
    const places = [await redIn(column)]
    say(line)
    for (const end = Date.now() + 12000; Date.now() < end; await wait(100)) places.push(await redIn(column))
    const moved = places.filter((place, i) => i === 0 || Math.abs(place - places[i - 1]) > 1), way = moved.at(-1) - moved[0]
    check(name, places.every(place => place !== undefined) && moved.length > 3 &&
      Math.abs(way) > 20 && moved.every((place, i) => i === 0 || (place - moved[i - 1]) * way > 0), places)
  }
  // Julia compiles during the first two seconds, and without a graphics card a frame takes up to a second, so the transition is long.
  await moves('the browser plays a transition, with the marker in each frame', `T${other} 8`)
  // Without a graphics card, the shaders of the first transition between two figures take most of its time.
  say('N3'); await showsPoint(); await wait(5000)
  await moves('the browser turns the figure into the next one', `N${other}`); await shot('next')
  const next = await state()
  check('the next figure takes the size of its element', next.width === 700 && next.height === 500, next)
  // A text field of Makie. Chromium gets the text as from the system: `composed` has what several keys make up step by step, and `inserted` is the result.
  say('F')
  const box = async () => { const [x, y, focused, text] = await new Promise(resolve => { answer = resolve; say('B') }); return { x: +x, y: +y, isFocused: focused === 'true', text } }
  const { height } = await page.evaluate(() => document.getElementById('figure').getBoundingClientRect())
  await until('a text field', async () => { const { x, y } = await box(); await page.mouse.click(x + 30, height - y - 15); return (await box()).isFocused })
  const taker = () => page.evaluate(() => document.activeElement.tagName)
  await until('the text field of the browser', async () => await taker() === 'TEXTAREA')
  const composed = async (...texts) => { for (const text of texts) await send.send('Input.imeSetComposition', { text, selectionStart: text.length, selectionEnd: text.length }) }
  const inserted = text => send.send('Input.insertText', { text })
  const holds = async (name, text) => { await until(name, async () => (await box()).text === `[${text}]`); check(name, true) }
  await page.keyboard.type('vi')
  await composed('e', 'ê', 'ệ'); await inserted('ệ')
  await holds('several keys give one letter', 'việ')
  await inserted('👍'); await page.keyboard.type('t')
  await holds('a character that Makie can\'t draw is left out', 'việt')
  await page.context().grantPermissions(['clipboard-read', 'clipboard-write'])
  await page.keyboard.press('Control+a')
  const selection = () => page.evaluate(() => document.activeElement.value)
  await until('a selection', async () => await selection() === 'việt')
  await page.keyboard.press('Control+x')
  await holds('the user cuts', '')
  await page.keyboard.press('Control+v'); await page.keyboard.type('!'); await page.keyboard.press('Control+v')
  await holds('the user pastes', 'việt!việt')
  await page.keyboard.press('ArrowLeft'); await page.keyboard.press('Backspace')
  await holds('keys edit the text', 'việt!vit')
  await page.keyboard.press('Escape')
  await until('the canvas has the keyboard again', async () => await taker() === 'CANVAS')
  check('after the user leaves the text field, the figure keeps the keyboard', true)
  // Destroying the device is what JavaScript can do itself to lose the graphics card.
  const recovered = await page.evaluate(async first => {
    const [{ openViewer }, { device }] = await Promise.all([import('/web/page.js'), import('/web/host.js')])
    const messages = first.map(text => Uint8Array.from(atob(text), c => c.charCodeAt(0))), card = await device()
    const before = window.viewer.restart(messages)
    card.destroy()
    await card.lost
    const after = window.viewer.restart(messages)
    window.viewer.close()
    window.viewer = await openViewer(document.getElementById('figure'), messages, () => {})
    return { before, after }
  }, first)
  await wait(2000)
  check('a viewer tells that the card is lost, and a new one draws again', recovered.before && !recovered.after && await redIn(start.placeX) !== undefined, recovered)
  await page.evaluate(() => { window.viewer.close(); window.viewer.receive([new Uint8Array(4)]) })
  check('no errors in the browser', errors.length === 0, errors)
} catch (error) { failed++; console.log('FAIL ', error.message, errors); await shot('failed') }
say('Q')
await browser.close()
server.close()
process.exit(failed ? 1 : 0)
