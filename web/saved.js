// This page shows the figure as large as the window allows. Change it as you like: `viewer.draw` draws, and `change` changes a scene or a plot, for
// example `figure.content[0].scene.plots[0].change({ visible: false })`.
import { open } from 'viewer'

const box = document.getElementById('figure'), canvas = document.createElement('canvas')
const viewer = await open(canvas), figure = await viewer.load(document)

let frame = 0, isSeen = true
function draw() {
  frame = 0
  // More than two pixels for each unit of the page cost time and show nothing.
  const sharpness = Math.min(devicePixelRatio, 2), size = [box.clientWidth, box.clientHeight].map(length => Math.max(Math.round(length * sharpness), 1))
  // A new size clears the canvas.
  if (canvas.width !== size[0] || canvas.height !== size[1]) [canvas.width, canvas.height] = size
  // An animation needs a picture for each frame.
  if (viewer.draw(figure)) later()
}
const later = () => { if (isSeen) frame ||= requestAnimationFrame(draw) }
// What the user does shows at once. Waiting for the next frame would delay it, above all in an `iframe`: there Safari gives only 30 frames per second.
const drawNow = () => { cancelAnimationFrame(frame); draw() }

// The picture of the figure stays until the viewer can draw it.
await viewer.compile(figure)
draw()
box.replaceChildren(canvas)
new ResizeObserver(later).observe(box)
new IntersectionObserver(([{ isIntersecting }]) => { isSeen = isIntersecting; later() }).observe(box)

// ## The user
//
//                    3D scene           flat scene with `cam2d!`
//     drag           turns              moves
//     right drag     moves              moves
//     two fingers    move and zoom      move and zoom
//     scroll         zooms              zooms
//     double click   shows it as at the start
const all = scene => [scene, ...scene.children.flatMap(all)]
const starts = new Map(all(figure.scene).filter(({ limits, eyeposition }) => limits || eyeposition)
  .map(scene => [scene, scene.limits ? { limits: scene.limits } : { eyeposition: scene.eyeposition, lookat: scene.lookat, upvector: scene.upvector }]))
// Places in a figure count from its lower left corner. A scene inside another one comes after it.
const place = ({ clientX, clientY }) => {
  const { left, bottom, width } = box.getBoundingClientRect(), unit = figure.size[0] / width
  return [(clientX - left) * unit, (bottom - clientY) * unit]
}
const sceneAt = ([x, y]) => [...starts.keys()].findLast(({ area }) => x >= area[0] && x <= area[0] + area[2] && y >= area[1] && y <= area[1] + area[3])

// The pointers that are down: the mouse, or up to two fingers. `started` is where the first went down, until it has moved.
const pointers = new Map()
let scene, started, clicked = 0
const middle = () => {
  const [a, b = a] = pointers.values()
  return { at: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], far: Math.max(Math.hypot(a[0] - b[0], a[1] - b[1]), 1) }
}
// One finger that moves up or down scrolls the page. After a start to the side, it moves the scene in all directions.
box.style.touchAction = 'pan-y'
box.addEventListener('touchmove', event => { if (event.touches.length > 1) event.preventDefault() }, { passive: false })
box.addEventListener('contextmenu', event => event.preventDefault())
box.addEventListener('pointerdown', event => {
  if (!pointers.size) scene = sceneAt(place(event))
  if (!scene || pointers.size === 2) return
  started = pointers.size ? undefined : event
  pointers.set(event.pointerId, place(event))
  box.setPointerCapture(event.pointerId)
})
box.addEventListener('pointermove', event => {
  box.style.cursor = pointers.size ? 'grabbing' : sceneAt(place(event)) ? 'grab' : ''
  if (!pointers.has(event.pointerId)) return
  if (started && event.pointerType === 'touch' && Math.abs(event.clientX - started.clientX) < 5) return
  started = undefined
  const before = middle()
  pointers.set(event.pointerId, place(event))
  const { at, far } = middle(), right = at[0] - before.at[0], up = at[1] - before.at[1]
  if (scene.eyeposition && pointers.size === 1 && event.buttons === 1) scene.rotate(0.008 * up, -0.008 * right)
  else scene.translate(-right * scene.unit[0], -up * scene.unit[1])
  if (pointers.size === 2) scene.zoom(before.far / far, at)
  drawNow()
})
for (const name of ['pointerup', 'pointercancel']) box.addEventListener(name, event => {
  if (!pointers.delete(event.pointerId) || !started || name === 'pointercancel') return
  if (event.timeStamp - clicked < 350) { scene.change(starts.get(scene)); drawNow() }
  clicked = event.timeStamp
})
box.addEventListener('wheel', event => {
  const at = place(event), scene = sceneAt(at)
  if (!scene) return
  event.preventDefault()
  // One step of a wheel is about 100 pixels, or 3 lines in Firefox. Two fingers that move apart on a touchpad come as a scroll with Ctrl held.
  scene.zoom(Math.exp(event.deltaY * (event.deltaMode ? 0.035 : event.ctrlKey ? 0.01 : 0.001)), at)
  drawNow()
}, { passive: false })
