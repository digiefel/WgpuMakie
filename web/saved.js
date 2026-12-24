// The figure in a web page that `save` writes. `html.jl` puts this file into the page, together with `core.js` and `host.js`.
//
//     page opens ──▶ picture of the figure ──▶ the viewer draws the figure ──▶ the reader drags a 3D scene ──▶ the viewer draws it again
//
// Without WebGPU, the picture stays.
import { load, openFigure } from './core.js'

/**
 * Draw the figure of the page in `box`, in place of its picture.
 *
 * The page has two elements with bytes, compressed with gzip and written in Base64: `core` is the viewer, and `description` the figure.
 * `width` is that of the figure in its own units. `scenes` are the 3D scenes that the reader can turn, as `turning_scene` writes them.
 *
 * @param {HTMLElement} box
 * @param {{ width: number, scenes: object[] }} figure
 */
export async function showSaved(box, { width, scenes }) {
  const canvas = document.createElement('canvas')
  load(await unpack('core'))
  const figure = await openFigure(canvas)
  figure.read(await unpack('description'))

  let frame = 0, isSeen = true, isReady = false
  const draw = () => {
    frame = 0
    // More than two pixels for each unit of the page cost time and show nothing.
    const ratio = Math.min(devicePixelRatio, 2), size = [box.clientWidth, box.clientHeight].map(length => Math.max(Math.round(length * ratio), 1))
    if (canvas.width !== size[0] || canvas.height !== size[1]) [canvas.width, canvas.height] = size
    for (const scene of scenes) if (scene.isTurned) { figure.read(cameraMessage(scene)); scene.isTurned = false }
    // An animation has another picture each time. It rests while nobody sees it.
    if (figure.draw(canvas.width / width) && isReady) later()
  }
  const later = () => { if (isSeen) frame ||= requestAnimationFrame(draw) }

  // The picture stays until all shaders are compiled: plots would be missing before.
  draw()
  await figure.compiled()
  draw()
  isReady = true
  box.replaceChildren(canvas)
  new ResizeObserver(later).observe(box)
  new IntersectionObserver(([{ isIntersecting }]) => { isSeen = isIntersecting; later() }).observe(box)
  turnByDragging(box, width, scenes, later)
}

async function unpack(id) {
  const element = document.getElementById(id), text = element.textContent
  // The page doesn't need the text any more, which can be large.
  element.remove()
  const bytes = Uint8Array.fromBase64?.(text) ?? Uint8Array.from(atob(text), letter => letter.charCodeAt(0))
  return new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer())
}

// ## Turning a 3D scene

// How far a drag of one pixel turns a scene, and how steeply the reader can look at it from above or below, as angles.
const TURN = 0.008, STEEPEST = 1.4

/**
 * Let a drag turn the scene where it begins, with the mouse or a finger. A finger that moves up or down scrolls the page instead. To turn the
 * scene in all directions, the reader moves the finger sideways first, or lets it rest for a moment.
 */
function turnByDragging(box, width, scenes, changed) {
  for (const scene of scenes) Object.assign(scene, { turn: 0, tilt: 0 })
  // Places in a figure count from its lower left corner. A scene inside another one comes after it.
  const sceneAt = ([x, y]) => {
    const { left, bottom, width: shown } = box.getBoundingClientRect(), units = width / shown, at = [(x - left) * units, (bottom - y) * units]
    return scenes.findLast(({ area: [x, y, width, height] }) => at[0] >= x && at[0] <= x + width && at[1] >= y && at[1] <= y + height)
  }
  let scene, last
  const begin = at => { last = at; scene = sceneAt(at); if (scene) box.style.cursor = 'grabbing' }
  const move = at => {
    if (!scene) return
    const { steepness } = scene, limit = Math.max(STEEPEST, Math.abs(steepness))
    scene.turn += TURN * (at[0] - last[0])
    scene.tilt = Math.min(Math.max(scene.tilt + TURN * (at[1] - last[1]), -limit - steepness), limit - steepness)
    scene.isTurned = true
    last = at
    changed()
  }
  const end = () => { scene = undefined; box.style.cursor = '' }

  const isTouch = event => event.pointerType === 'touch', mouse = event => [event.clientX, event.clientY]
  box.addEventListener('pointerdown', event => {
    if (event.button || isTouch(event)) return
    begin(mouse(event))
    if (scene) box.setPointerCapture(event.pointerId)
  })
  box.addEventListener('pointermove', event => {
    if (isTouch(event)) return
    if (scene) move(mouse(event))
    else box.style.cursor = sceneAt(mouse(event)) ? 'grab' : ''
  })
  for (const name of ['pointerup', 'pointercancel']) box.addEventListener(name, event => isTouch(event) || end())

  let first, resting
  const finger = event => [event.touches[0].clientX, event.touches[0].clientY]
  const leave = () => { clearTimeout(resting); first = undefined; end() }
  box.addEventListener('touchstart', event => {
    leave()
    if (event.touches.length > 1 || !sceneAt(finger(event))) return
    first = finger(event)
    resting = setTimeout(() => begin(first), 200)
  }, { passive: true })
  box.addEventListener('touchmove', event => {
    if (!first) return
    // Two fingers zoom the page. A scroll that has begun can't be stopped any more.
    if (event.touches.length > 1 || !event.cancelable) return leave()
    const at = finger(event), [x, y] = [Math.abs(at[0] - first[0]), Math.abs(at[1] - first[1])]
    if (!scene) {
      if (x + y < 5) return
      if (x < 0.7 * y) return leave()
      clearTimeout(resting)
      begin(first)
    }
    event.preventDefault()
    move(at)
  }, { passive: false })
  for (const name of ['touchend', 'touchcancel']) box.addEventListener(name, leave)
}

// Matrices have 16 numbers, column by column.
const times = (a, b) => Array.from({ length: 16 }, (_, i) => [0, 1, 2, 3].reduce((sum, k) => sum + a[(i % 4) + 4 * k] * b[4 * (i >> 2) + k], 0))
/** Turn everything by `angle` around the line through `middle` in the direction of `axis`, which has the length 1. */
function rotation(axis, angle, middle) {
  const cos = Math.cos(angle), sin = Math.sin(angle), [x, y, z] = axis
  const columns = [[0, z, -y], [-z, 0, x], [y, -x, 0]].map((across, i) => across.map((value, k) => (i === k ? cos : 0) + sin * value + (1 - cos) * axis[i] * axis[k]))
  const shift = middle.map((value, k) => value - columns.reduce((sum, column, i) => sum + column[k] * middle[i], 0))
  return [...columns.flatMap(column => [...column, 0]), ...shift, 1]
}

/** The message that gives a scene its camera after the reader has turned it. It is MessagePack, like those of `describe`. */
function cameraMessage({ number, projectionview, middle, up, right, turn, tilt }) {
  const matrix = times(projectionview, times(rotation(right, tilt, middle), rotation(up, turn, middle)))
  const text = value => [0xa0 + value.length, ...new TextEncoder().encode(value)]
  const head = [
    0x82, ...text('op'), ...text('batch'), ...text('messages'), 0x91,
    0x83, ...text('op'), ...text('put_scene'), ...text('number'), 0xcd, number >> 8, number & 0xff, ...text('projectionview'), 0xdc, 0, matrix.length,
  ]
  const file = new Uint8Array(4 + head.length + 5 * matrix.length), view = new DataView(file.buffer)
  view.setUint32(0, file.length - 4, true)
  file.set(head, 4)
  matrix.forEach((value, i) => { const at = 4 + head.length + 5 * i; view.setUint8(at, 0xca); view.setFloat32(at + 1, value) })
  return file
}
