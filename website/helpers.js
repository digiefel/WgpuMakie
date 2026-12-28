// What the sections of the page share: when a figure is drawn, how the reader scrolls through a section, and how they drag. The figures themselves are
// pages that `save` wrote in Julia: see `scripts`. The viewer of WgpuMakie draws them.
import { open } from './figures/viewer.js'
export { open }

// The viewer of each canvas.
const viewers = new WeakMap()

/** A viewer for `canvas`, with `figure(name)`, which loads a figure for this window: `figures/<name>-phone.html` or `figures/<name>-desktop.html`. `screen` asks for another one.
 * With `calm`, the viewer has its shaders before it draws, and compiles those of one figure or transition at a time, each after `calm()`. The files download before. */
export async function openViewer(canvas, calm) {
  const viewer = await open(canvas), loaded = {}
  viewers.set(canvas, viewer)
  let turn = Promise.resolve()
  async function load(address) {
    if (!calm) return viewer.load(address)
    await download(address)
    // A figure can also need shaders to compute its data, and these compile when it loads.
    const result = turn.then(calm).then(() => viewer.load(address)).then(async figure => { await viewer.compile(figure); return figure })
    turn = result.catch(() => {})
    return result
  }
  return {
    ...viewer, load, figure: (name, screen = screenOf(canvas)) => loaded[`${name}-${screen}`] ??= load(`figures/${name}-${screen}.html`),
    compile: (...figures) => calm ? compileCalmly(viewer, calm, ...figures) : viewer.compile(...figures),
  }
}
/** Compile the shaders of `figures` and of the way from each to the next, one after another, each after `calm()`. */
export async function compileCalmly(viewer, calm, ...figures) {
  for (let k = 0; k < figures.length; k++) { await calm(); await viewer.compile(...figures.slice(Math.max(0, k - 1), k + 1)) }
}
/** Download a figure and its files, so that the viewer finds them in the browser's cache. */
async function download(address) {
  const page = await (await fetch(address)).text()
  await Promise.all([...page.matchAll(/"file":"([^"]+)"/g)].map(async ([, file]) => (await fetch(new URL(file, new URL(address, document.baseURI)), { cache: 'force-cache' })).arrayBuffer()))
}
export const screenOf = el => el.clientWidth < 800 ? 'phone' : 'desktop'

/**
 * Draw the moment `t` of a list of figures. `steps` has the moment of each, and how the picture gets to it from the one before: a function from the share
 * of the way to the share of the change.
 */
export function drawMoment(viewer, figures, steps, t) {
  const k = between(steps.findLastIndex(([at]) => at <= t), 0, steps.length - 2), [from] = steps[k], [to, ease = share => share] = steps[k + 1]
  return viewer.draw(figures[k], figures[k + 1], ease(between((t - from) / (to - from), 0, 1)))
}

/** Let the canvas show the rectangle `[left, right, low, high]` of a flat scene, which reaches beyond the figure. */
export function showPart(canvas, figure, scene, [left, right, low, high]) {
  // How many times larger than the canvas the scene is. `draw` makes the figure as large as the canvas allows.
  const unit = unitOf(canvas, figure), wider = scene.area[2] * unit / canvas.width, taller = scene.area[3] * unit / canvas.height, spread = (a, b, times) => [(a + b) / 2 - (b - a) / 2 * times, (a + b) / 2 + (b - a) / 2 * times]
  scene.change({ limits: [...spread(left, right, wider), ...spread(low, high, taller)] })
}
/** How many pixels of the canvas one unit of the figure has. */
export const unitOf = (canvas, { size: [width, height] }) => Math.min(canvas.width / width, canvas.height / height)

/** The directions to the back, to the right and up of a camera: `turn` is its angle around the vertical axis, and `tilt` the one up. */
export function directions(turn, tilt) {
  const [s, c, t, u] = [Math.sin(turn), Math.cos(turn), Math.sin(tilt), Math.cos(tilt)]
  return { back: [u * c, u * s, t], right: [-s, c, 0], up: [-t * c, -t * s, u] }
}
/** Look at the point `lookat` of a 3D scene from a distance. */
export function look(scene, turn, tilt, distance, lookat = scene.lookat) {
  const { back, up } = directions(turn, tilt)
  scene.change({ eyeposition: back.map((v, k) => lookat[k] + distance * v), lookat, upvector: up })
}
/** The camera of a 3D scene, which moves around the point that it looks at. `start` has its first angles, and `to` adds to these. */
export function orbit(scene) {
  const [x, y, z] = scene.eyeposition.map((v, k) => v - scene.lookat[k]), far = Math.hypot(x, y, z), start = { turn: Math.atan2(y, x), tilt: Math.asin(z / far) }
  return { start, to: (turn, tilt) => look(scene, start.turn + turn, start.tilt + tilt, far) }
}

export const still = matchMedia('(prefers-reduced-motion: reduce)').matches
// Some browsers have WebGPU, but no graphics card that it can use.
export const canDraw = !!(await navigator.gpu?.requestAdapter().catch(() => null))
export const between = (v, a, b) => Math.min(b, Math.max(a, v))
export const smooth = t => t * t * (3 - 2 * t)
/** Moves at once, and comes to rest slowly. For a change that must answer the first bit of scrolling. */
export const atOnce = t => t * (2 - t)

export function fitCanvas(canvas, most = 2) {
  // More pixels than two for each unit cost time and show nothing.
  const ratio = Math.min(devicePixelRatio, most), width = Math.round(canvas.clientWidth * ratio), height = Math.round(canvas.clientHeight * ratio)
  if (canvas.width !== width || canvas.height !== height) { canvas.width = width; canvas.height = height; return true }
  return false
}

/**
 * Calls `draw(now, seconds)` for each picture while `box` is on the screen. It returns true when the next picture is another one. `wake`
 * asks for one more. Nothing runs while nothing changes.
 *
 * Each canvas takes more than 200 MB for its frames on a screen like that of a MacBook. So from `wake.canRest()` on, a canvas gives them back while `box` is more than
 * half a window away. Call it when all shaders are compiled, because `compile` needs the size of the canvas.
 */
export function loop(box, draw) {
  let frame = 0, before = 0, seen = false, isNear = false, canRest = false
  const run = now => {
    frame = 0
    if (!seen) return
    // The time of a frame can lie a little before the moment that asked for it.
    const seconds = between((now - before) / 1000, 0, 0.1)
    before = now
    if (draw(now, seconds) && seen) frame = requestAnimationFrame(run)
  }
  const wake = () => { if (seen && !frame) { before = performance.now(); frame = requestAnimationFrame(run) } }
  new IntersectionObserver(([entry]) => { seen = entry.isIntersecting; if (seen) wake() }, { rootMargin: '10%' }).observe(box)
  addEventListener('resize', wake)
  const rest = () => {
    if (!canRest || isNear) return
    for (const canvas of box.querySelectorAll('canvas')) { viewers.get(canvas)?.rest(); canvas.width = canvas.height = 0 }
  }
  // The frame is there again before the reader sees the box.
  new IntersectionObserver(([entry]) => { isNear = entry.isIntersecting; if (canRest && isNear) wake.once(); else rest() }, { rootMargin: '50%' }).observe(box)
  wake.canRest = () => { canRest = true; rest() }
  // Draw once also while nobody sees it, which asks for the shaders.
  wake.once = () => draw(performance.now(), 0)
  return wake
}

/**
 * How many pictures a second a plot gets that turns by itself, while nothing else moves. Scrolling and dragging use all that the screen shows.
 * `isEarly` says whether the picture after the one at `before` can still wait. A picture comes a little before or after its time, so 4 ms are to spare.
 */
export const TURNING = 30
export const isEarly = (now, before, rate = TURNING) => now - before < 1000 / rate - 4

/**
 * Dragging: `move(dx, dy)` in pixels of the page. A finger that moves up or down scrolls the page. When it begins sideways, or rests for a
 * moment before it moves, it drags in all directions.
 */
export function drag(el, move, end = () => {}) {
  let last
  const begin = at => { last = at; el.classList.add('held') }
  const go = at => { move(at[0] - last[0], at[1] - last[1]); last = at }
  const stop = () => { if (last) { last = undefined; el.classList.remove('held'); end() } }
  // A link or a number over the figure keeps its click.
  el.addEventListener('pointerdown', e => { if (e.button || e.pointerType === 'touch' || e.target.closest('a, button, input')) return; el.setPointerCapture(e.pointerId); begin([e.clientX, e.clientY]) })
  el.addEventListener('pointermove', e => { if (last && e.pointerType !== 'touch') go([e.clientX, e.clientY]) })
  for (const name of ['pointerup', 'pointercancel']) el.addEventListener(name, e => { if (e.pointerType !== 'touch') stop() })

  let first, resting
  const at = e => [e.touches[0].clientX, e.touches[0].clientY]
  const leave = () => { clearTimeout(resting); first = undefined; stop() }
  el.addEventListener('touchstart', e => {
    leave()
    if (e.touches.length > 1) return
    first = at(e)
    resting = setTimeout(() => begin(first), 200)
  }, { passive: true })
  el.addEventListener('touchmove', e => {
    if (!first) return
    // Two fingers zoom the page. A scroll that has begun can't be stopped any more.
    if (e.touches.length > 1 || !e.cancelable) return leave()
    const now = at(e), dx = Math.abs(now[0] - first[0]), dy = Math.abs(now[1] - first[1])
    if (!last) {
      if (dx + dy < 5) return
      if (dx < 0.7 * dy) return leave()
      clearTimeout(resting)
      begin(first)
    }
    e.preventDefault()
    go(now)
  }, { passive: false })
  for (const name of ['touchend', 'touchcancel']) el.addEventListener(name, leave)
}

/**
 * Dragging for a figure with page around it: a finger or the mouse on the figure always moves the figure, in all directions, and beside it a finger
 * scrolls. `move(dx, dy)` gets pixels of the page.
 */
export function grab(el, move, end = () => {}) {
  let last
  el.style.touchAction = 'none'
  el.addEventListener('pointerdown', e => { if (e.button || !e.isPrimary) return; el.setPointerCapture(e.pointerId); last = [e.clientX, e.clientY]; el.classList.add('held') })
  el.addEventListener('pointermove', e => { if (!last || !e.isPrimary) return; move(e.clientX - last[0], e.clientY - last[1]); last = [e.clientX, e.clientY] })
  for (const name of ['pointerup', 'pointercancel']) el.addEventListener(name, e => { if (!last || !e.isPrimary) return; last = undefined; el.classList.remove('held'); end() })
}

/** The address of the picture that `save` made of a figure, for browsers that can't draw it. */
export async function pictureOf(page) {
  const url = new URL(page, location), saved = new DOMParser().parseFromString(await (await fetch(url)).text(), 'text/html')
  return new URL(saved.querySelector('#figure img').getAttribute('src'), url)
}
/** For a browser that can't draw the figures: the pictures that `save` made of them, one for each step, or those in `pictures/stills`. */
export async function showPictures(stage, ...names) {
  stage.classList.add('without')
  const pictures = await Promise.all(names.map(async name => {
    const file = `${name}-${screenOf(stage)}`
    return Object.assign(new Image(), { className: 'still', alt: '', src: name.startsWith('pictures/') ? `${file}.webp` : await pictureOf(`figures/${file}.html`) })
  }))
  stage.querySelectorAll('.still').forEach(picture => picture.remove())
  stage.prepend(...pictures)
  dispatchEvent(new Event('scroll'))
}

/** How scrolling works. Lengths are in hundredths of the window's height. */
export const scrolling = {
  pause: 35, // how far a locked section scrolls while a finished picture stands still
  change: 60, // how far it scrolls from one picture to the next
  code: 100, // the same in a section with code
  pull: 0.15, // how close the next picture must be for the page to go on to it, as a part of a change: 0 is never
  each: true, // whether one swipe stops at the next picture, however fast it is
  follow: 0.4, // how many seconds the picture of a locked section is behind the page
  followFreely: 0.2, // the same for the other sections
  move: 1.1, // how many seconds an arrow key takes for each window height
}
const EVEN = 60, FAST = 52, ways = new Map()
/**
 * Where the picture begins to move on the way from step `k` to the next, in a section with code. It stands still while the text of the last transition gives
 * way to the title and the code of the next one, and then moves until the next step. On the first way it moves as soon as the page scrolls.
 *
 *     way              0            0.1          0.2                      1
 *     text             last text ──▶ next text ────────────────────────────
 *     picture          still                     moves
 *     first picture    moves
 */
export const beginOf = k => k === 0 ? 0 : 0.2
/** The first and the last step of each card. */
function spans(stage) {
  let next = 0
  return [...stage.querySelectorAll('.card')].map(card => { const first = next, last = Number(card.dataset.until ?? first); next = last + 1; return [first, last] })
}

/**
 * The way through a section whose stage stays in place while the page scrolls. Returns a function that gives the moment, for example 1.5 in the
 * middle between steps 1 and 2. There are three kinds:
 * - With `data-lock`, the browser ends each scroll at a finished step. There is a pause at each step after the first, so the picture at the top
 *   of the page moves as soon as the page scrolls. The lock holds up to the last step, and the rest of the page scrolls freely.
 * - With `data-steps`, for a section without cards, the moment follows the page evenly.
 * - Otherwise it also follows the page evenly and faster, from the first card to the last.
 * A card stays for one step, or up to the step `data-until`. Each element `.code` after the cards adds a step, and shows on the way to it.
 */
export function way(section) {
  if (ways.has(section)) return ways.get(section)
  const stage = section.querySelector('.stage'), even = 'steps' in section.dataset, codes = stage.querySelectorAll('.code').length
  const count = spans(stage).at(-1)?.[1] + 1 + codes || (canDraw ? Number(section.dataset.steps) : 1)
  const locked = 'lock' in section.dataset, main = section.parentElement
  const lengths = () => locked ? [scrolling.pause, codes ? scrolling.code : scrolling.change] : [0, even ? EVEN : FAST]
  // The first pause of a locked section is left out.
  const skipped = () => locked ? scrolling.pause : 0
  let made = []
  const put = (parent, kind, top, height) => {
    const el = document.createElement('div')
    el.className = kind
    el.style.top = `${top}svh`
    if (height) el.style.height = `${height}svh`
    else el.style.bottom = 0
    parent.append(el)
    made.push(el)
    return el
  }
  function layOut() {
    for (const el of made) el.remove()
    made = []
    const [pause, change] = lengths(), first = even ? 35 : 0
    section.style.height = `${100 + 2 * first + count * pause + (count - 1) * change - skipped()}svh`
    for (let k = 0; k < count; k++) {
      const start = first + k * (pause + change) - skipped(), top = Math.max(start, 0), pauses = start + pause - top
      if (even) { put(section, 'rest', top - 10, 120); continue }
      if (!locked) { put(section, 'rest', top, 100 + pauses); continue }
      // A fast swipe stops in the middle of the pause at each picture. After the last picture the page scrolls freely, as it does inside of a
      // place that is taller than the window.
      const last = k === count - 1, middle = top + pauses / 2
      const rest = put(last ? main : section, 'rest picture', top, last ? 0 : 100 + pauses)
      // A link to a code, such as `index.html#animated-transitions`, leads to the picture at the end of its transition.
      const code = stage.querySelectorAll('.code')[k - 1]
      if (code?.dataset.id) rest.id = code.dataset.id
      put(last ? main : section, 'lock', middle, last ? 0 : 1).style.scrollSnapStop = scrolling.each ? 'always' : 'normal'
      // The page may also end anywhere between two pictures, so there is a place at each hundredth of the window.
      // The arrow keys and a fast swipe also stop where the code is there and the picture begins to move.
      const stop = codes && k > 0 && !last && Math.round(pause / 2 + beginOf(k) * change)
      if (stop) put(section, 'rest', middle + stop, 100)
      for (let at = 1; !last && at < pause / 2 + change + pause / 2; at++) put(section, 'lock', middle + at, 1).style.scrollSnapStop = at === stop ? 'always' : 'normal'
    }
    if (locked) document.documentElement.classList.toggle('snaps', scrolling.pull > 0)
  }
  const momentOf = () => {
    const [pause, change] = lengths(), place = (-100 * section.getBoundingClientRect().top) / stage.offsetHeight - (even ? 35 : 0) + skipped()
    const k = between(Math.floor(place / (pause + change)), 0, count - 1)
    return between(k + between((place - k * (pause + change) - pause) / change, 0, 1), 0, Math.min(count - 1, momentOf.last))
  }
  // While `played` is a moment, the picture shows it wherever the page is. No moment comes after `last`. `shown` is the moment that the picture has now.
  momentOf.played = undefined
  momentOf.last = Infinity
  momentOf.shown = 0
  momentOf.layOut = layOut
  // Where the page is when the picture has done a share of its movement from step k: it begins at 0, and ends at 1.
  momentOf.placeOf = (k, share) => {
    const [pause, change] = lengths(), top = section.getBoundingClientRect().top + scrollY, begin = beginOf(k)
    return Math.round(top + (k * (pause + change) + pause + (begin + share * (1 - begin)) * change - skipped()) * stage.offsetHeight / 100)
  }
  ways.set(section, momentOf)
  layOut()
  return momentOf
}

/**
 * A presentation: a section with a card of text for each step. The moment follows the page a little behind, which makes the
 * notches of a mouse wheel one even movement.
 * `draw(shown, now)` draws the moment `shown`, for example 1.5 in the middle between steps 1 and 2, and returns true if the picture
 * moves by itself. Returns a function that asks for one more picture.
 */
export function present(section, draw) {
  const stage = section.querySelector('.stage'), cards = [...stage.querySelectorAll('.card')], steps = spans(stage), momentOf = way(section), codes = [...stage.querySelectorAll('.code')]
  const show = (el, seen, away) => { el.style.opacity = between(seen, 0, 1); el.style.translate = `0 calc(${-away} * var(--travel, 40px))`; el.inert = seen < 0.5 }
  const follow = 'lock' in section.dataset ? scrolling.follow : scrolling.followFreely
  let shown
  const wake = loop(stage, (now, passed) => {
    const goal = momentOf.played ?? (still ? Math.round(momentOf()) : momentOf())
    shown ??= goal
    shown += (goal - shown) * (still ? 1 : 1 - Math.exp(-passed / (momentOf.played === undefined ? follow : 0.05)))
    if (Math.abs(goal - shown) < 0.001) shown = goal
    momentOf.shown = shown
    // The first text also stays when the stars go back to their beginning to play its transition.
    const plays = section.classList.contains('plays')
    const pictures = stage.querySelectorAll('.still')
    cards.forEach((card, k) => {
      const away = shown - between(shown, ...steps[k])
      show(card, plays ? 0 : codes.length ? 1 - (Math.abs(away) - 0.02) / 0.08 : 1 - (Math.abs(away) - 0.12) / 0.25, codes.length ? 4 * away : away)
    })
    codes.forEach((code, k) => {
      const comes = plays && k === 0 ? 1 : (shown - k - 0.1) / 0.08, leaves = k === codes.length - 1 ? 1 : (k + 1.09 - shown) / 0.08
      show(code, Math.min(comes, leaves), comes < 1 ? comes - 1 : leaves < 1 ? 1 - leaves : 0)
    })
    if (codes.length) stage.classList.toggle('has-code', plays || shown > 0.12)
    pictures.forEach((picture, k) => { picture.style.opacity = between(1 - (Math.abs(shown - k) - 0.12) / 0.25, 0, 1) })
    return draw(shown, now) || shown !== goal
  })
  addEventListener('scroll', wake, { passive: true })
  momentOf.wake = wake
  return wake
}
