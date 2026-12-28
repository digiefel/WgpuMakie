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
//
// These are the defaults for the mouse. The buttons, keys and speeds are in `scene.controls`, which has the settings of Makie's camera by their names. A button is `'left'`, `'middle'`
// or `'right'`, and a key has the name that JavaScript gives it in `event.code`, for example `'KeyW'`. `save` writes `Keyboard.left_shift & Mouse.left` as `['and', 'ShiftLeft', 'left']`.
const down = new Set()
const isOn = setting => {
  if (!Array.isArray(setting)) return setting === true || down.has(setting)
  const [how, ...parts] = setting
  if (how === 'not') return !isOn(parts[0])
  return how === 'or' ? parts.some(isOn) : parts.every(isOn) && (how === 'and' || down.size === parts.length)
}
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
let scene, action, started, corner, resting, clicked = 0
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
const reset = () => { scene.change(starts.get(scene)); later() }
// What a drag does. A finger does what the table says, unless the setting is `false`.
function actionOf({ pointerType, button }) {
  const { rotation_button = false, translation_button, panbutton, reset } = scene.controls, move = translation_button ?? panbutton
  if (pointerType === 'touch') return rotation_button !== false ? 'turn' : move !== false && 'move'
  return isOn(reset) ? 'reset' : isOn(move) ? 'move' : isOn(rotation_button) ? 'turn' : scene.limits && button === 0 && 'select'
}
const axes = () => ['x', 'y', 'z'].map(axis => isOn(scene.controls[`fix_${axis}_key`]))
// One finger that moves up or down scrolls the webpage. After a start to the side, it moves the scene in all directions.
box.style.touchAction = 'pan-y'
box.addEventListener('touchmove', event => { if (event.touches.length > 1 || corner) event.preventDefault() }, { passive: false })
box.addEventListener('contextmenu', event => event.preventDefault())
box.addEventListener('pointerdown', event => {
  if (!pointers.size) scene = sceneAt(place(event))
  if (!scene || pointers.size === 2) return
  if (event.pointerType !== 'touch') down.add(['left', 'middle', 'right'][event.button])
  clearTimeout(resting)
  if (corner) finish(corner)
  started = pointers.size ? undefined : event
  if (started) action = actionOf(event)
  if (action === 'reset') reset()
  pointers.set(event.pointerId, place(event))
  if (started && scene.limits && (event.pointerType === 'touch' || action === 'select')) {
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
  const { controls, unit } = scene, turn = 0.008 * controls.mouse_rotationspeed, speed = controls.mouse_translationspeed ?? 1
  if (action === 'move' || pointers.size === 2 && (controls.translation_button ?? controls.panbutton) !== false) scene.translate(-right * speed * unit[0], -up * speed * unit[1], 0, axes())
  if (action === 'turn' && pointers.size === 1) scene.rotate(turn * up, -turn * right, 0, axes())
  if (pointers.size === 2 && (controls.scroll_mod ?? controls.zoombutton) !== false) scene.zoom(before.far / far, at)
  later()
})
for (const name of ['pointerup', 'pointercancel']) box.addEventListener(name, event => {
  clearTimeout(resting)
  for (const button of ['left', 'middle', 'right']) down.delete(button)
  if (!pointers.delete(event.pointerId)) return
  if (corner) finish(name === 'pointerup' ? place(event) : corner)
  if (!started || name === 'pointercancel') return
  if (event.timeStamp - clicked < 350) reset()
  clicked = event.timeStamp
})
box.addEventListener('wheel', event => {
  const at = place(event), scene = sceneAt(at), { scroll_mod, zoombutton, zoomspeed, mouse_zoomspeed, cad, zoom_shift_lookat } = scene?.controls ?? {}
  if (!isOn(scroll_mod ?? zoombutton)) return
  event.preventDefault()
  // One step of a wheel is about 100 pixels, or 3 lines in Firefox. Two fingers that move apart on a touchpad come as a scroll with Ctrl held. With Shift, some browsers scroll to the side.
  const steps = (event.deltaY || event.shiftKey * event.deltaX) / (event.deltaMode ? 3 : 100)
  const step = event.ctrlKey ? Math.exp(steps) : scene.limits ? (1 - zoomspeed) ** -steps : (1 + 0.1 * mouse_zoomspeed) ** steps
  scene.zoom(step, scene.limits || cad || zoom_shift_lookat ? at : undefined)
  later()
}, { passive: false })

// The keys move the last 3D scene that the user has clicked, as long as the figure has the focus.
box.tabIndex = 0
box.style.outline = 'none'
let flies = 0
function fly() {
  if (!scene?.eyeposition) return void (flies = 0)
  const { controls, eyeposition, lookat, unit, area } = scene, now = performance.now(), seconds = (now - flies) / 1000
  const between = (more, less) => (isOn(controls[more + '_key']) - isOn(controls[less + '_key'])) * seconds
  const move = [between('right', 'left'), between('up', 'down'), between('backward', 'forward')]
  const turn = [between('tilt_up', 'tilt_down'), between('pan_left', 'pan_right'), between('roll_counterclockwise', 'roll_clockwise')]
  const zoom = between('zoom_out', 'zoom_in'), isMoving = list => list.some(by => by)
  const shown = controls.keyboard_translationspeed * unit[1] * area[3], far = controls.keyboard_translationspeed * Math.hypot(...eyeposition.map((x, i) => x - lookat[i]))
  if (isMoving(move)) scene.translate(shown * move[0], shown * move[1], far * move[2], axes())
  if (isMoving(turn)) scene.rotate(...turn.map(by => by * controls.keyboard_rotationspeed), axes())
  if (zoom) scene.zoom((1 + controls.keyboard_zoomspeed * seconds) ** Math.sign(zoom))
  if (isMoving([...move, ...turn, zoom])) later()
  flies = down.size && now
  if (flies) requestAnimationFrame(fly)
}
addEventListener('keydown', event => {
  if (event.metaKey) return
  down.add(event.code)
  if (document.activeElement !== box || !scene) return
  // An arrow that moves the camera doesn't scroll the webpage too.
  if (!event.ctrlKey && Object.values(scene.controls).flat(9).includes(event.code)) event.preventDefault()
  if (isOn(scene.controls.reset)) reset()
  if (scene.eyeposition && !flies) { flies = performance.now(); requestAnimationFrame(fly) }
})
addEventListener('keyup', event => down.delete(event.code))
addEventListener('blur', () => down.clear())
