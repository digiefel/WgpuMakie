// This webpage shows the figure as large as the window allows. Change it as you like: `viewer.draw` draws, and `change` changes a scene or a plot, for
// example `figure.content[0].scene.plots[0].change({ visible: false })`.
import { open } from 'viewer'

const box = document.getElementById('figure'), canvas = document.createElement('canvas')
const viewer = await open(canvas), figure = await viewer.load(document)

function draw() {
  waits = false
  // More than two pixels for each unit of the webpage cost time and show nothing.
  const sharpness = Math.min(devicePixelRatio, 2), size = [box.clientWidth, box.clientHeight].map(length => Math.max(Math.round(length * sharpness), 1))
  // A new size clears the canvas.
  if (canvas.width !== size[0] || canvas.height !== size[1]) [canvas.width, canvas.height] = size
  // An animation needs a new drawing for each frame. An observer doesn't see a change that it makes itself, so the change comes right after it.
  if (viewer.draw(figure)) setTimeout(later)
}

// `later` asks for one drawing before the browser shows its next frame, however often it is called until then. The usual way is `requestAnimationFrame`, but
// in an `iframe` from another address, Safari calls it only 30 times per second until the first tap. A `ResizeObserver` runs before every frame in which its
// element has another size, so `later` changes the width of an invisible one.
const clock = document.createElement('div')
clock.style.cssText = 'position: absolute; visibility: hidden; width: 1px'
let waits = false, isSeen = true
function later() {
  if (waits || !isSeen) return
  waits = true
  clock.style.width = clock.style.width === '1px' ? '2px' : '1px'
}

// The picture of the figure stays until the viewer can draw it.
await viewer.compile(figure)
draw()
box.replaceChildren(canvas, clock)
new ResizeObserver(draw).observe(clock)
new ResizeObserver(later).observe(box)
new IntersectionObserver(([{ isIntersecting }]) => { isSeen = isIntersecting; later() }).observe(box)

// ## The user
//
//                                    3D scene           flat scene with `cam2d!`
//     left button of a mouse         turns              zooms to a rectangle, as in an `Axis`
//     right button                   moves              moves
//     finger                         turns              moves
//     finger that rests at first     turns              zooms to a rectangle
//     two fingers                    move and zoom      move and zoom
//     scroll                         zooms              zooms
//     double click                   shows it as at the start
const all = scene => [scene, ...scene.children.flatMap(all)]
const starts = new Map(all(figure.scene).filter(({ limits, eyeposition }) => limits || eyeposition)
  .map(scene => [scene, scene.limits ? { limits: scene.limits } : { eyeposition: scene.eyeposition, lookat: scene.lookat, upvector: scene.upvector }]))
// Places in a figure count from its lower left corner. A scene inside another one comes after it.
const place = ({ clientX, clientY }) => {
  const { left, bottom, width } = box.getBoundingClientRect(), unit = figure.size[0] / width
  return [(clientX - left) * unit, (bottom - clientY) * unit]
}
const sceneAt = ([x, y]) => [...starts.keys()].findLast(({ area }) => x >= area[0] && x <= area[0] + area[2] && y >= area[1] && y <= area[1] + area[3])

// The pointers that are down: the mouse, or up to two fingers. `started` is where the first went down, until it has moved. `corner` is where the
// rectangle begins, if this movement draws one, and `resting` waits until a finger has rested long enough for that.
const pointers = new Map()
let scene, started, corner, resting, clicked = 0
const middle = () => {
  const [a, b = a] = pointers.values()
  return { at: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], far: Math.max(Math.hypot(a[0] - b[0], a[1] - b[1]), 1) }
}
// `add_rectangle!` in `html.jl` has put the rectangle into the last child of each flat scene. Its points are the corners of the scene and those of the
// rectangle, each time around from the lower left one.
const rectangle = () => scene.children.at(-1).plots[0]
const around = (left, low, right, high) => [left, low, right, low, right, high, left, high]
// The left and right side of a rectangle, and its lower and upper side, in pixels from the corner of the scene. It ends at the edges of the scene.
const sides = (...corners) => [0, 1].map(i => corners.map(corner => Math.min(Math.max(corner[i] - scene.area[i], 0), scene.area[2 + i])).sort((a, b) => a - b))
function select(...corners) {
  const [[left, right], [low, high]] = sides(...corners), [, , width, height] = scene.area
  rectangle().change({ visible: true, positions: new Float32Array([...around(0, 0, width, height), ...around(left, low, right, high)]) })
  later()
}
// The user has let go at `end`: show what is in the rectangle, and hide it. A click leaves the scene as it is.
function finish(end) {
  const { limits, unit } = scene, chosen = sides(corner, end)
  if (chosen.every(([low, high]) => high - low > 4)) scene.change({ limits: chosen.flatMap((side, i) => side.map(at => limits[2 * i] + at * unit[i])) })
  rectangle().change({ visible: false })
  corner = undefined
  later()
}
// One finger that moves up or down scrolls the webpage. After a start to the side, it moves the scene in all directions.
box.style.touchAction = 'pan-y'
box.addEventListener('touchmove', event => { if (event.touches.length > 1 || corner) event.preventDefault() }, { passive: false })
box.addEventListener('contextmenu', event => event.preventDefault())
box.addEventListener('pointerdown', event => {
  if (!pointers.size) scene = sceneAt(place(event))
  if (!scene || pointers.size === 2) return
  clearTimeout(resting)
  if (corner) finish(corner)
  started = pointers.size ? undefined : event
  pointers.set(event.pointerId, place(event))
  if (started && scene.limits && event.button === 0) {
    const at = place(event)
    if (event.pointerType !== 'touch') corner = at
    // A square around the finger says that a rectangle begins.
    else resting = setTimeout(() => { corner = at; started = undefined; select(at.map(x => x - 30), at.map(x => x + 30)) }, 500)
  }
  box.setPointerCapture(event.pointerId)
})
box.addEventListener('pointermove', event => {
  const under = pointers.size ? scene : sceneAt(place(event))
  box.style.cursor = !under ? '' : under.limits && !event.buttons || corner ? 'crosshair' : pointers.size ? 'grabbing' : 'grab'
  if (!pointers.has(event.pointerId)) return
  if (started && event.pointerType === 'touch' && Math.abs(event.clientX - started.clientX) < 5) return
  started = undefined
  clearTimeout(resting)
  if (corner) return select(corner, place(event))
  const before = middle()
  pointers.set(event.pointerId, place(event))
  const { at, far } = middle(), right = at[0] - before.at[0], up = at[1] - before.at[1]
  if (scene.eyeposition && pointers.size === 1 && event.buttons === 1) scene.rotate(0.008 * up, -0.008 * right)
  else scene.translate(-right * scene.unit[0], -up * scene.unit[1])
  if (pointers.size === 2) scene.zoom(before.far / far, at)
  later()
})
for (const name of ['pointerup', 'pointercancel']) box.addEventListener(name, event => {
  clearTimeout(resting)
  if (!pointers.delete(event.pointerId)) return
  if (corner) finish(name === 'pointerup' ? place(event) : corner)
  if (!started || name === 'pointercancel') return
  if (event.timeStamp - clicked < 350) { scene.change(starts.get(scene)); later() }
  clicked = event.timeStamp
})
box.addEventListener('wheel', event => {
  const at = place(event), scene = sceneAt(at)
  if (!scene) return
  event.preventDefault()
  // One step of a wheel is about 100 pixels, or 3 lines in Firefox. Two fingers that move apart on a touchpad come as a scroll with Ctrl held.
  scene.zoom(Math.exp(event.deltaY * (event.deltaMode ? 0.035 : event.ctrlKey ? 0.01 : 0.001)), at)
  later()
}, { passive: false })
