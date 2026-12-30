// Open the web pages of `saved.jl` as a reader does, straight from the disk, and compare them with the pictures that Julia saved. The processor
// draws, so it needs no graphics card. Playwright has to be installed.
//
//     node test/web/saved.mjs <folder of saved.jl>
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { createServer } from 'node:http'
import { createRequire } from 'node:module'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const { chromium } = createRequire(import.meta.url)('playwright')
const folder = resolve(process.argv[2]), software = ['--enable-unsafe-webgpu', '--enable-features=Vulkan', '--use-vulkan=swiftshader', '--use-angle=swiftshader', '--ignore-gpu-blocklist', '--enable-unsafe-swiftshader', '--no-sandbox']
const browser = await chromium.launch({ args: software }), compare = await browser.newPage()

let failed = 0
const check = (what, ok, ...more) => { failed += !ok; console.log(ok ? 'ok   ' : 'FAIL ', what, ...more) }

/** The share of the pixels that differ by more than 20 of 255 between two PNG files. */
const difference = (...files) => compare.evaluate(async files => {
  const [a, b] = await Promise.all(files.map(async file => {
    const picture = await createImageBitmap(await (await fetch(`data:image/png;base64,${file}`)).blob())
    const pen = new OffscreenCanvas(picture.width, picture.height).getContext('2d')
    pen.drawImage(picture, 0, 0)
    return pen.getImageData(0, 0, picture.width, picture.height).data
  }))
  if (a.length !== b.length) return 1
  let wrong = 0
  for (let i = 0; i < a.length; i += 4) wrong += [0, 1, 2].some(k => Math.abs(a[i + k] - b[i + k]) > 20)
  return wrong / (a.length / 4)
}, files.map(file => file.toString('base64')))
const saved = name => readFileSync(`${folder}/${name}.png`)
const matches = async (what, picture, name) => { const share = await difference(picture, saved(name)); check(what, share < 0.01, `${(100 * share).toFixed(2)} % of the pixels differ`) }

async function open(name, width, height, { using = browser, isDrawn = true, ...options } = {}) {
  const page = await using.newPage({ viewport: { width, height }, ...options }), errors = []
  page.on('console', message => message.type() === 'error' && errors.push(message.text()))
  page.on('pageerror', error => errors.push(error.message))
  await page.goto(pathToFileURL(`${folder}/${name}.html`).href)
  if (isDrawn) await page.waitForSelector('canvas', { timeout: 30000 }).catch(() => { throw new Error(`The figure was not drawn. ${errors.join('\n').slice(-2000)}`) })
  // Two frames, so that the picture is on the screen.
  const settle = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))))
  await settle()
  return { page, errors, settle }
}

{
  const { page, errors, settle } = await open('flat', 400, 300)
  await matches('the webpage shows the figure', await page.screenshot(), 'flat')
  check('the title of the webpage is text', await page.title() === '1 < 2 & "more"', await page.title())
  await page.setViewportSize({ width: 1000, height: 600 })
  await settle()
  const box = await page.locator('canvas').boundingBox(), size = await page.evaluate(() => [document.querySelector('canvas').width, document.querySelector('canvas').height])
  check('the figure fills a larger window, sharp and in its own shape', box.x === 100 && box.width === 800 && box.height === 600 && String(size) === '800,600', box, size)
  check('no errors', !errors.length, ...errors)
}
{
  const { page, errors, settle } = await open('space', 600, 300, { hasTouch: true })
  await matches('the webpage shows scenes in space', await page.screenshot(), 'space')
  const touch = await page.context().newCDPSession(page), finger = (type, ...at) => touch.send('Input.dispatchTouchEvent', { type, touchPoints: at.length ? [{ x: at[0], y: at[1] }] : [] })
  await page.mouse.move(100, 100)
  await page.mouse.down()
  await page.mouse.move(200, 140, { steps: 5 })
  await page.mouse.up()
  await finger('touchStart', 400, 100)
  for (const share of [0.3, 0.6, 1]) await finger('touchMove', 400 + 100 * share, 100 + 40 * share)
  await finger('touchEnd')
  await settle()
  await matches('the mouse and a finger turn a scene each, as in Makie', await page.screenshot(), 'space-turned')
  // A webpage that can scroll.
  await page.evaluate(() => { document.body.style.cssText = 'display: block; height: 3000px; overflow: auto' })
  await settle()
  const before = await page.screenshot()
  await finger('touchStart', 450, 200)
  for (const y of [180, 150, 100]) await finger('touchMove', 450, y)
  await finger('touchEnd')
  await settle()
  check('a finger that moves up turns the scene, and the webpage stays', await page.evaluate(() => scrollY) === 0 && await difference(before, await page.screenshot()) > 0.005)
  check('no errors', !errors.length, ...errors)
}
// A figure out of sight gives back its memory. When it comes back into sight, a phone can show the canvas before the figure is drawn. Here the browser says that a figure
// is out of sight although it isn't, so that the canvas shows.
{
  const context = await browser.newContext({ viewport: { width: 400, height: 300 } })
  await context.addInitScript(() => {
    globalThis.IntersectionObserver = class { constructor(tell) { this.tell = tell } observe() { this.tell([{ isIntersecting: false }]) } disconnect() {} }
  })
  const { page } = await open('flat', 400, 300, { using: context })
  await page.waitForFunction(() => document.querySelector('canvas').width === 1, null, { timeout: 15000 })
  const darkest = await compare.evaluate(async file => {
    const picture = await createImageBitmap(await (await fetch(`data:image/png;base64,${file}`)).blob()), pen = new OffscreenCanvas(picture.width, picture.height).getContext('2d')
    pen.drawImage(picture, 0, 0)
    return pen.getImageData(0, 0, picture.width, picture.height).data.reduce((a, b) => Math.min(a, b))
  }, (await page.screenshot()).toString('base64'))
  check('a figure out of sight keeps its background, here linen', darkest === 230, darkest)
}
// The user moves and zooms the scene at the point `x`, `y` of the webpage.
for (const [name, x, y] of [['flat-scene-alone', 150, 100], ['cameras-alone', 60, 230]]) {
  const { page, errors, settle } = await open(name, name === 'cameras-alone' ? 600 : 400, 300, { hasTouch: true }), first = await page.screenshot()
  const touch = await page.context().newCDPSession(page), fingers = (type, ...points) => touch.send('Input.dispatchTouchEvent', { type, touchPoints: points.map(([x, y], id) => ({ x, y, id })) })
  const differs = async (what, before) => { await settle(); const now = await page.screenshot(); check(`${name}: ${what}`, await difference(before, now) > 0.005); return now }
  await page.mouse.move(x, y)
  await page.mouse.wheel(0, -300)
  const larger = await differs('a scroll zooms', first)
  await page.mouse.wheel(0, 300)
  await settle()
  check(`${name}: a scroll back shows the same as before`, await difference(first, await page.screenshot()) < 0.01)
  await page.mouse.wheel(0, -300)
  await page.mouse.down({ button: 'right' })
  await page.mouse.move(x + 20, y - 10, { steps: 4 })
  await page.mouse.up({ button: 'right' })
  await differs('a drag with the right button moves', larger)
  await page.mouse.dblclick(x, y)
  await settle()
  check(`${name}: a double click shows the scene as it was`, await difference(first, await page.screenshot()) < 0.01)
  await page.mouse.move(x - 30, y + 30)
  await page.mouse.down()
  await page.mouse.move(x + 30, y - 40, { steps: 4 })
  if (name === 'flat-scene-alone') await matches('a drag with the left button shows the rectangle of an `Axis`', (await settle(), await page.waitForTimeout(500), await page.screenshot()), 'flat-scene-rectangle')
  await page.mouse.up()
  if (name === 'flat-scene-alone') await matches('and then what is in the rectangle', (await settle(), await page.screenshot()), 'flat-scene-zoomed')
  else await differs('a drag with the left button turns', first)
  await page.mouse.dblclick(x, y)
  await settle()
  await fingers('touchStart', [x - 10, y], [x + 10, y])
  for (const by of [15, 20, 30]) await fingers('touchMove', [x - by, y], [x + by, y])
  await fingers('touchEnd')
  await differs('two fingers zoom', first)
  if (name === 'flat-scene-alone') {
    await page.mouse.dblclick(x, y)
    await fingers('touchStart', [x - 30, y + 30])
    await page.waitForTimeout(800)
    await fingers('touchMove', [x + 30, y - 40])
    await fingers('touchEnd')
    await matches('a finger that rests first zooms to a rectangle', (await settle(), await page.screenshot()), 'flat-scene-zoomed')
  }
  check('no errors', !errors.length, ...errors)
}
{
  const { page, errors, settle } = await open('controls', 900, 300), { mouse, keyboard } = page
  // The time stands still, but for a quarter of a second in each `wait`.
  await page.evaluate(() => { window.now = performance.now(); performance.now = () => window.now })
  for (const [keys, action, x] of JSON.parse(readFileSync(`${folder}/controls.json`))) {
    await mouse.move(x, 100)
    for (const key of keys) await keyboard.down(key)
    if (action === 'wait') await page.evaluate(() => { window.now += 250 })
    else if (action === 'scroll') await mouse.wheel(0, -100)
    else { await mouse.down({ button: action }); await mouse.move(x + 40, 120); await mouse.up({ button: action }) }
    await settle()
    for (const key of keys) await keyboard.up(key)
  }
  await matches('buttons, keys and speeds of a camera do the same as in Makie', await page.screenshot(), 'controls')
  check('no errors', !errors.length, ...errors)
}
{
  const { page, errors } = await open('flat-scene-alone', 400, 300)
  const drawings = await page.evaluate(async () => {
    const real = GPUQueue.prototype.onSubmittedWorkDone, frames = async count => { while (count--) await new Promise(requestAnimationFrame) }
    let count = 0
    // The webpage may still draw its first frames, because the browser reports the size and the position of the figure only after it opens.
    await frames(10)
    GPUQueue.prototype.onSubmittedWorkDone = function () { count++; return real.call(this) }
    await frames(10)
    const atRest = count
    for (let i = 0; i < 5; i++) document.querySelector('canvas').dispatchEvent(new WheelEvent('wheel', { deltaY: -20, clientX: 150, clientY: 100, cancelable: true }))
    await frames(10)
    return { atRest, afterFiveMovements: count - atRest }
  })
  check('nothing is drawn at rest, and movements between two frames are drawn once', drawings.atRest === 0 && drawings.afterFiveMovements === 1, drawings)
  check('no errors', !errors.length, ...errors)
}
{
  const { page, errors } = await open('animation-alone', 400, 300), first = await page.screenshot()
  await page.waitForTimeout(500)
  check('an animation runs', await difference(first, await page.screenshot()) > 0.01)
  check('no errors', !errors.length, ...errors)
}
{
  const using = await chromium.launch({ args: ['--disable-features=WebGPU', '--no-sandbox'] }), { page } = await open('flat', 400, 300, { using, isDrawn: false })
  await page.waitForTimeout(500)
  check('without WebGPU there is no canvas', await page.locator('canvas').count() === 0)
  await matches('without WebGPU, the webpage shows the picture of the figure', await page.screenshot(), 'flat')
  await using.close()
}

// ## Another webpage, with several figures in one viewer
{
  const own = '<!doctype html><title>Own page</title><style>body { margin: 0 }</style><canvas></canvas>'
  const server = createServer((request, response) => {
    const file = folder + request.url, isThere = existsSync(file) && request.url !== '/'
    response.setHeader('content-type', request.url.endsWith('.js') ? 'text/javascript' : 'text/html')
    // Many websites let a webpage load only their own files.
    response.setHeader('content-security-policy', "connect-src 'self'")
    response.end(isThere ? readFileSync(file) : own)
  })
  await new Promise(resolve => server.listen(0, resolve))
  const address = `http://localhost:${server.address().port}/`, page = await browser.newPage({ viewport: { width: 600, height: 300 } }), errors = []
  page.on('pageerror', error => errors.push(error.message))
  page.on('console', message => message.type() === 'error' && !message.text().includes('favicon') && errors.push(message.text()))
  await page.goto(address)
  await page.evaluate(async () => {
    const { open } = await import('./figures/viewer.js'), canvas = document.querySelector('canvas')
    window.viewer = await open(canvas)
    window.figures = Object.fromEntries(await Promise.all(['before', 'after', 'cameras', 'animation', 'flat-scene', 'arc-1', 'arc-2', 'arc-higher', 'empty', 'limits'].map(async name => [name, await viewer.load(`${name}.html`)])))
    // The viewer draws nothing while two frames are unfinished, so `show` waits for the last one.
    const { onSubmittedWorkDone } = GPUQueue.prototype
    let finished
    GPUQueue.prototype.onSubmittedWorkDone = function () { return finished = onSubmittedWorkDone.call(this) }
    /** Draw as a user's JavaScript does, and return the picture as a PNG in Base64. */
    window.show = async (first, second, moment) => {
      [canvas.width, canvas.height] = first.size
      await viewer.compile(...new Set([first, second ?? first]))
      await finished
      viewer.draw(first, second, moment)
      return canvas.toDataURL().split(',')[1]
    }
  })
  // The shaders of `cameras` are new, so they are not ready when `draw` runs.
  check('a figure is drawn while the shaders of another one compile', await page.evaluate(async () => {
    const { before, cameras } = figures
    await viewer.compile(before)
    const compiled = viewer.compile(cameras), waits = viewer.draw(before)
    await compiled
    return !waits
  }))
  /** Draw what a function in the browser returns, after it has changed something. */
  const show = async code => Buffer.from(await page.evaluate(`(async () => { const { before, after, cameras, animation } = figures; return await show(...await (${code})()) })()`), 'base64')

  check('two figures with the same points share their files', readdirSync(`${folder}/figures`).filter(file => file.endsWith('.bin')).length === 2, readdirSync(`${folder}/figures`))
  await matches('the first figure', await show('() => [before]'), 'before')
  await matches('the second figure', await show('() => [before, after, 1]'), 'after')
  const wide = await page.evaluate(async () => {
    const canvas = document.querySelector('canvas'), middle = Object.assign(document.createElement('canvas'), { width: 400, height: 300 })
    canvas.width = 700
    viewer.draw(figures.after)
    middle.getContext('2d').drawImage(canvas, -150, 0)
    return middle.toDataURL().split(',')[1]
  })
  await matches('a figure lies in the middle of a wider canvas', Buffer.from(wide, 'base64'), 'after')
  const between = await show('() => [before, after, 0.5]')
  check('a moment between two figures', await difference(between, saved('before')) > 0.01 && await difference(between, saved('after')) > 0.01)
  await matches('arrays, a color, a width and a size change', await show(`async () => {
    const [dots, line] = before.content[0].scene.plots, positions = await dots.positions, color = await dots.color
    dots.change({ positions: positions.map((_, i) => positions[i ^ 1]), color: color.map(value => 1 - value), markersize: 14 })
    line.change({ linewidth: 5, color: [1, 0, 0, 1] })
    return [before]
  }`), 'before-changed')
  await matches('a figure with the same points keeps its own', await show('() => [after]'), 'after')
  const made = await page.evaluate(async () => {
    const make = GPUDevice.prototype.createBuffer, sizes = []
    GPUDevice.prototype.createBuffer = function (settings) { sizes.push(settings.size); return make.call(this, settings) }
    figures.again = await viewer.load('after.html')
    GPUDevice.prototype.createBuffer = make
    return Math.max(0, ...sizes)
  })
  check('the graphics card keeps equal arrays of two figures once', made < 16 * 1024, made)
  await matches('the second of them shows the points', await show('() => [figures.again]'), 'after')
  await matches('data arrives in an empty figure', await show(`async () => {
    const { empty } = figures, points = []
    for (let i = 0; i <= 20; i++) {
      points.push(i / 2, Math.sin(i / 2))
      for (const plot of empty.content[0].scene.plots) plot.change({ positions: new Float32Array(points) })
      viewer.draw(empty)
    }
    // The canvas keeps the picture before while two are unfinished.
    while (viewer.draw(empty)) await new Promise(requestAnimationFrame)
    return [empty]
  }`), 'filled')
  check('JavaScript reads the points that it sent', await page.evaluate(async () => {
    const points = await figures.empty.content[0].scene.plots[0].positions
    return points.length === 42 && points.every((value, i) => value === Math.fround(i % 2 ? Math.sin((i - 1) / 4) : i / 4))
  }))
  await matches('the limits of a flat scene change', await show(`() => {
    figures['flat-scene'].content[0].scene.change({ limits: [2, 5, -2, 2] })
    return [figures['flat-scene']]
  }`), 'flat-scene-changed')
  // The same steps as `move_and_zoom!` in `saved.jl`.
  await page.evaluate(() => {
    window.moveAndZoom = scene => {
      const [left, bottom, width, height] = scene.area
      scene.translate(0.3, -0.2)
      scene.zoom(1.5)
      scene.zoom(0.5, [left + width / 4, bottom + height / 4])
    }
  })
  await matches('a flat scene moves and zooms as in Makie', await show(`() => {
    const { scene } = figures['flat-scene'].content[0]
    moveAndZoom(scene)
    scene.zoom([0.5, 1])
    return [figures['flat-scene']]
  }`), 'flat-scene-moved')
  await matches('cameras with all settings', await show('() => [cameras]'), 'cameras')
  await matches('a camera moves as in Makie', await show(`() => {
    for (const { scene } of cameras.content) scene.change({ eyeposition: [6, -3, 1], lookat: [0.5, 0, 0], upvector: [0, 1, 1] })
    return [cameras]
  }`), 'cameras-changed')
  await matches('cameras with all settings turn, move and zoom as in Makie', await show(`() => {
    for (const { scene } of cameras.content) {
      scene.rotate(0.1, -0.2, 0.05)
      moveAndZoom(scene)
    }
    return [cameras]
  }`), 'cameras-moved')
  await show('() => [figures.limits]')
  for (const [what, plot, left, right, expected] of [['a line', 0, 1, 2.5, [10, 25]], ['a gap in a line', 0, 5, 7, undefined], ['a line of many points', 1, 1000.5, 250000.5, [1000.5, 250000.5]]]) {
    const found = await page.evaluate(([index, left, right]) => figures.limits.content[0].scene.plots[index].dataLimits(left, right), [plot, left, right])
    check(`the limits of a part of ${what}`, found?.join() === expected?.join(), found)
  }
  const { drawn, error } = await page.evaluate(async () => {
    const { open } = await import('./one-line/viewer.js'), canvas = Object.assign(document.createElement('canvas'), { width: 400, height: 300 })
    const viewer = await open(canvas), line = await viewer.load('one-line.html')
    await viewer.compile(line)
    viewer.draw(line)
    return { drawn: canvas.toDataURL().split(',')[1], error: await viewer.load('cameras.html').catch(error => error.message) }
  })
  await matches('a viewer for one line shows it', Buffer.from(drawn, 'base64'), 'one-line')
  const [small, large] = ['one-line', 'figures'].map(name => readFileSync(`${folder}/${name}/viewer.js`).length)
  check('that viewer is smaller, and a figure that needs more is an error', small < 0.8 * large && typeof error === 'string', small, large, error)
  const prepared = await page.evaluate(async names => {
    const { open } = await import('./figures/viewer.js'), canvas = Object.assign(document.createElement('canvas'), { width: 400, height: 200 })
    const viewer = await open(canvas), both = await Promise.all(names.map(name => viewer.load(`${name}.html`)))
    await viewer.compile(...both)
    const pictures = both.map(figure => (viewer.draw(figure), canvas.toDataURL().split(',')[1]))
    viewer.close()
    return pictures
  }, ['prepared-first', 'prepared-second'])
  await matches('two figures whose shaders are compiled together: the first', Buffer.from(prepared[0], 'base64'), 'prepared-first')
  await matches('two figures whose shaders are compiled together: the second', Buffer.from(prepared[1], 'base64'), 'prepared-second')
  const wait = () => page.waitForTimeout(300)
  const point = 'figures.animation.content[0].scene.plots[0].positions.then(points => [points[0], points[1]])', [x, y] = await page.evaluate(point)
  await show('() => [animation]')
  await wait()
  await show('() => [animation]')
  const moved = await page.evaluate(point)
  check('JavaScript reads the points that a shader has moved', moved[0] !== x && moved[1] === y, [x, y], moved)
  const still = await show("() => { animation.content[0].scene.plots[0].change({ speed: 0 }); return [animation] }")
  await wait()
  check('a parameter stops a shader', await difference(still, await show('() => [animation]')) === 0)
  await show("() => { animation.content[0].scene.plots[0].change({ speed: 0.01 }); return [animation] }")
  await wait()
  check('a parameter lets a shader go on', await difference(still, await show('() => [animation]')) > 0.01)
  const passes = `(async () => {
    const { viewer, figures: { animation } } = window, [plot] = animation.content[0].scene.plots, [before] = await plot.positions
    for (const time of [0, 0.1, 0.2, 0.3]) { viewer.draw(animation, animation, 0, time); await new Promise(requestAnimationFrame) }
    return (await plot.positions)[0] !== before
  })()`
  check('an animation goes on when JavaScript begins to give the time', await page.evaluate(passes))
  const { green, speed } = await page.evaluate("(({ green, speed }) => ({ green, speed }))(figures.animation.content[0].scene.plots[0])")
  check('a parameter changes the function for pixels', green === 0.5 && Math.fround(speed) === Math.fround(0.01) &&
    await difference(await show("() => { animation.content[0].scene.plots[0].change({ speed: 0 }); return [animation] }"),
      await show("() => { animation.content[0].scene.plots[0].change({ green: 0 }); return [animation] }")) > 0.01, green, speed)
  const higher = await show("() => [figures['arc-1'], figures['arc-higher'], 0.5]"), lower = await show("() => [figures['arc-1'], figures['arc-2'], 0.5]")
  check('a function moves the markers', await difference(lower, higher) > 0.01)
  const changed = await show("() => { figures['arc-2'].content[0].scene.plots[0].change({ height: 0.5 }); return [figures['arc-1'], figures['arc-2'], 0.5] }")
  check('a parameter changes a transition', await difference(changed, higher) === 0)
  check('a plot disappears', await difference(still, await show("() => { animation.content[0].scene.plots[0].change({ visible: false }); return [animation] }")) > 0.01)
  const [begun, handedIn] = await page.evaluate(async () => {
    const [create, submit] = [GPUDevice.prototype.createCommandEncoder, GPUQueue.prototype.submit], [plot] = figures.animation.content[0].scene.plots
    let begun = 0, handedIn = 0
    GPUDevice.prototype.createCommandEncoder = function (...values) { begun++; return create.apply(this, values) }
    GPUQueue.prototype.submit = function (lists) { window.queue = this; handedIn += lists.length; return submit.call(this, lists) }
    for (let k = 0; k < 5; k++) { plot.change({ green: k / 5 }); viewer.draw(figures.animation); await new Promise(requestAnimationFrame) }
    Object.assign(GPUDevice.prototype, { createCommandEncoder: create }); GPUQueue.prototype.submit = submit
    return [begun, handedIn]
  })
  // Safari takes the graphics card away from a page after 1000 lists that it never got.
  check('the graphics card gets each list of commands that a figure begins', begun > 0 && begun === handedIn, begun, handedIn)
  // What a viewer of its own has on the graphics card. A texture or a buffer without `destroy` stays there until the browser collects its garbage.
  const memory = await page.evaluate(async () => {
    const pause = () => new Promise(done => setTimeout(done, 3500))
    // The figures of a webpage share textures, and those of the figures above would not be counted here.
    await pause()
    const { open } = await import('./figures/viewer.js'), { prototype } = GPUDevice, { createTexture, createBuffer } = prototype, textures = new Set(), buffers = new Map()
    const keep = (list, add, thing) => { const { destroy } = thing; add(thing); thing.destroy = () => { list.delete(thing); destroy.call(thing) }; return thing }
    prototype.createTexture = function (settings) { return keep(textures, texture => textures.add(texture), createTexture.call(this, settings)) }
    prototype.createBuffer = function (settings) { return keep(buffers, buffer => buffers.set(buffer, settings.size), createBuffer.call(this, settings)) }
    const canvas = Object.assign(document.createElement('canvas'), { width: 400, height: 300 }), viewer = await open(canvas)
    const [before, after, once] = await Promise.all(['before', 'after', 'computed-once'].map(name => viewer.load(`${name}.html`)))
    const drawn = async (...moment) => { while (viewer.draw(...moment) && moment.length === 1) await new Promise(requestAnimationFrame) }
    await viewer.compile(before)
    await drawn(before)
    const needed = textures.size
    await viewer.compile(before, after)
    await drawn(before)
    const compiled = textures.size
    await pause()
    // A shader that is ready late draws one more frame.
    for (let k = 0; k < 50 && textures.size; k++) await new Promise(done => setTimeout(done, 100))
    const resting = textures.size
    const other = await open(Object.assign(document.createElement('canvas'), { width: 400, height: 300 })), same = await other.load('before.html')
    await drawn(before)
    const alone = textures.size
    while (other.draw(same)) await new Promise(requestAnimationFrame)
    const together = textures.size
    other.close()
    const picture = canvas.toDataURL().split(',')[1]
    await viewer.compile(once)
    for (const time of [0, 0.1, 0.2, 0.3]) { await queue.onSubmittedWorkDone(); viewer.draw(once, once, 0, time) }
    const countCopies = (bytes = 800_000) => [...buffers.values()].filter(size => size === bytes).length, copies = countCopies()
    const line = canvas.toDataURL()
    // Each step of this animation goes on from the one before, with 1000 points of 8 bytes.
    const stepper = await open(Object.assign(document.createElement('canvas'), { width: 400, height: 300 })), walk = await stepper.load('animation.html'), [walker] = walk.content[0].scene.plots
    await stepper.compile(walk)
    for (const time of [0, 0.1, 0.2, 0.3]) { await queue.onSubmittedWorkDone(); stepper.draw(walk, walk, 0, time) }
    const reached = [...await walker.positions]
    // A canvas of the webpage goes out of sight and comes back.
    const moved = Object.assign(document.createElement('canvas'), { width: 400, height: 300, style: 'position: fixed; left: 0; top: 0; width: 400px; height: 300px' }), mover = await open(moved), figure = await mover.load('before.html')
    // This one is as large as its pixels, so the webpage would move if it had fewer.
    const unsized = Object.assign(document.createElement('canvas'), { width: 400, height: 300, style: 'position: fixed; left: 0; top: -9000px' }), last = await open(unsized)
    // This one has no pixels, as a canvas that the webpage doesn't display. A wrong command for it counts as an error below.
    const empty = Object.assign(moved.cloneNode(), { width: 400 }), emptied = await open(empty), nothing = await emptied.load('before.html')
    document.body.append(moved, unsized, empty)
    await emptied.compile(nothing)
    emptied.draw(nothing)
    empty.width = 0
    emptied.draw(nothing)
    await mover.compile(figure)
    await queue.onSubmittedWorkDone()
    mover.draw(figure)
    const shown = moved.toDataURL()
    moved.style.top = empty.style.top = '-9000px'
    await pause()
    const states = countCopies(8000), staysThere = [...await walker.positions].every((value, k) => value === reached[k])
    stepper.close()
    const hidden = countCopies(), left = moved.width * moved.height, layout = unsized.offsetWidth, point = [...await once.content[0].scene.plots[0].plots[0].positions].at(-2)
    moved.style.top = empty.style.top = '0'
    for (let k = 0; k < 30 && moved.toDataURL() !== shown; k++) await new Promise(requestAnimationFrame)
    const comesBack = [empty.width, empty.height]
    last.close()
    emptied.close()
    unsized.remove()
    empty.remove()
    const returns = moved.toDataURL() === shown
    mover.close()
    moved.remove()
    for (const time of [4, 4.1]) { await queue.onSubmittedWorkDone(); viewer.draw(once, once, 0, time) }
    const isSame = canvas.toDataURL() === line
    // The website changes a parameter for each frame between two figures.
    const way = await Promise.all(['arc-1', 'arc-2'].map(name => viewer.load(`${name}.html`))), [plot] = way[1].content[0].scene.plots
    await viewer.compile(...way)
    await queue.onSubmittedWorkDone()
    viewer.draw(...way, 0.5)
    const had = new Set(buffers.keys())
    plot.change({ height: 0.5 })
    await queue.onSubmittedWorkDone()
    viewer.draw(...way, 0.5)
    const kept = [...buffers.keys()].every(buffer => had.has(buffer))
    viewer.close()
    Object.assign(prototype, { createTexture, createBuffer })
    return { needed, compiled, resting, alone, together, copies, hidden, isSame, kept, picture, left, layout, returns, point, states, staysThere, comesBack }
  })
  check('a canvas without pixels comes back into sight without a frame', memory.comesBack.join() === '0,300', ...memory.comesBack)
  check('compiling leaves no textures behind', memory.compiled === memory.needed, memory.needed, memory.compiled)
  check('after a pause, a figure has no textures', memory.resting === 0, memory.resting)
  check('two canvases of one size draw on the same textures', memory.together === memory.alone, memory.alone, memory.together)
  await matches('it shows again after that', Buffer.from(memory.picture, 'base64'), 'before')
  check('a new parameter needs no new buffers between two figures', memory.kept)
  check('points that are computed once are on the graphics card once', memory.copies === 1, memory.copies)
  check('out of sight, they take no memory', memory.hidden === 0, memory.hidden)
  check('out of sight, an animation has the values that it reached once', memory.states === 1 && memory.staysThere, memory.states, memory.staysThere)
  check('JavaScript can still read them', Math.abs(memory.point - 1) < 1e-4, memory.point)
  check('out of sight, the canvas has only one pixel', memory.left === 1, memory.left)
  check('its place in the webpage keeps its size', memory.layout === 400, memory.layout)
  check('it draws the frame again by itself when it comes back', memory.returns)
  check('they are the same when the figure shows again', memory.isSame)
  // The graphics card finishes a picture when the test says so.
  const busy = await page.evaluate(async () => {
    const canvas = document.querySelector('canvas'), { before, after } = figures, real = GPUQueue.prototype.onSubmittedWorkDone, finish = []
    const refresh = async count => { while (count--) await new Promise(requestAnimationFrame) }
    ;[canvas.width, canvas.height] = before.size
    await viewer.compile(before, after)
    await new Promise(done => setTimeout(done, 200))
    // A slow graphics card may still draw a picture from before, which would count as one of the two.
    await queue.onSubmittedWorkDone()
    await refresh(1)
    GPUQueue.prototype.onSubmittedWorkDone = () => new Promise(done => finish.push(done))
    const drawn = [viewer.draw(before), viewer.draw(before)], first = canvas.toDataURL()
    const later = viewer.draw(after), kept = canvas.toDataURL() === first
    await refresh(4)
    const waited = finish.length === 2
    finish[0]()
    await refresh(4)
    const drewItself = finish.length === 3, again = viewer.draw(after)
    GPUQueue.prototype.onSubmittedWorkDone = real
    finish.forEach(done => done())
    return { drawn, later, kept, waited, drewItself, again }
  })
  check('a picture waits while two are unfinished, and then the viewer draws it', String(busy.drawn) === 'false,false' && busy.later && busy.kept && busy.waited && busy.drewItself && !busy.again, busy)
  for (const [what, change] of [['name', '{ size: 3 }'], ['number of values', '{ positions: new Float32Array(3) }']])
    check(`a wrong ${what} is an error`, await page.evaluate(`(() => { try { figures.before.content[0].scene.plots[0].change(${change}) } catch { return true } })()`))
  check('no errors', !errors.length, ...errors)
  server.close()
}
await browser.close()
process.exit(failed ? 1 : 0)
