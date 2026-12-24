// Open the web pages of `saved.jl` as a reader does, straight from the disk, and compare them with the pictures that Julia saved. The processor
// draws, so it needs no graphics card. Playwright has to be installed.
//
//     node test/web/saved.mjs <folder of saved.jl>
import { readFileSync } from 'node:fs'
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
  if (isDrawn) await page.waitForSelector('canvas', { timeout: 60000 }).catch(() => errors.push('The figure was not drawn.'))
  // Two frames, so that the picture is on the screen.
  const settle = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))))
  await settle()
  return { page, errors, settle }
}

{
  const { page, errors, settle } = await open('flat', 400, 300)
  await matches('a page shows the figure', await page.screenshot(), 'flat')
  check('the title of the page is text', await page.title() === '1 < 2 & "more"', await page.title())
  await page.setViewportSize({ width: 1000, height: 600 })
  await settle()
  const box = await page.locator('canvas').boundingBox(), size = await page.evaluate(() => [document.querySelector('canvas').width, document.querySelector('canvas').height])
  check('the figure fills a larger window, sharp and in its own shape', box.x === 100 && box.width === 800 && box.height === 600 && String(size) === '800,600', box, size)
  check('no errors', !errors.length, ...errors)
}
{
  const { page, errors, settle } = await open('space', 600, 300, { hasTouch: true })
  await matches('a page shows scenes in space', await page.screenshot(), 'space')
  const touch = await page.context().newCDPSession(page), finger = (type, ...at) => touch.send('Input.dispatchTouchEvent', { type, touchPoints: at.length ? [{ x: at[0], y: at[1] }] : [] })
  await finger('touchStart', 450, 100)
  for (const y of [110, 130, 160]) await finger('touchMove', 450, y)
  await finger('touchEnd')
  await settle()
  await matches('a finger that moves down leaves the scene to scroll the page', await page.screenshot(), 'space')
  await page.mouse.move(100, 100)
  await page.mouse.down()
  await page.mouse.move(200, 140, { steps: 5 })
  await page.mouse.up()
  await finger('touchStart', 400, 100)
  for (const share of [0.3, 0.6, 1]) await finger('touchMove', 400 + 100 * share, 100 + 40 * share)
  await finger('touchEnd')
  await settle()
  await matches('the mouse and a finger turn a scene each, as in Makie', await page.screenshot(), 'space-turned')
  check('no errors', !errors.length, ...errors)
}
{
  const { page, errors } = await open('animation', 400, 300), first = await page.screenshot()
  await page.waitForTimeout(500)
  check('an animation runs', await difference(first, await page.screenshot()) > 0.01)
  check('no errors', !errors.length, ...errors)
}
{
  const using = await chromium.launch({ args: ['--disable-features=WebGPU', '--no-sandbox'] }), { page } = await open('flat', 400, 300, { using, isDrawn: false })
  await page.waitForTimeout(500)
  check('without WebGPU there is no canvas', await page.locator('canvas').count() === 0)
  await matches('without WebGPU, the page shows the picture of the figure', await page.screenshot(), 'flat')
  await using.close()
}
await browser.close()
process.exit(failed ? 1 : 0)
