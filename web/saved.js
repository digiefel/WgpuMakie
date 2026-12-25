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

// The picture of the figure stays until the viewer can draw it.
await viewer.compile(figure)
draw()
box.replaceChildren(canvas)
new ResizeObserver(later).observe(box)
new IntersectionObserver(([{ isIntersecting }]) => { isSeen = isIntersecting; later() }).observe(box)

// A drag turns a 3D scene: its camera moves around the point that it looks at.
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
const unit = a => a.map(value => value / Math.sqrt(dot(a, a)))
const turned = (a, axis, angle) => a.map((value, i) => Math.cos(angle) * value + Math.sin(angle) * cross(axis, a)[i] + (1 - Math.cos(angle)) * dot(axis, a) * axis[i])

const all = scene => [scene, ...scene.children.flatMap(all)]
const scenes = all(figure.scene).filter(({ eyeposition }) => eyeposition).map(scene => ({ ...scene, move: values => scene.change(values), turn: 0, tilt: 0 }))
// Places in a figure count from its lower left corner. A scene inside another one comes after it.
const sceneAt = ({ clientX, clientY }) => {
  const { left, bottom, width } = box.getBoundingClientRect(), unit = figure.size[0] / width, x = (clientX - left) * unit, y = (bottom - clientY) * unit
  return scenes.findLast(({ area }) => x >= area[0] && x <= area[0] + area[2] && y >= area[1] && y <= area[1] + area[3])
}
function turn(scene, x, y) {
  const { axis, eyeposition, lookat, upvector } = scene, from = eyeposition.map((value, i) => value - lookat[i]), side = unit(cross(upvector, from))
  // The reader can look from above or below, but not from beyond the pole.
  const steepness = Math.asin(dot(unit(from), axis)), limit = Math.max(1.4, Math.abs(steepness))
  scene.turn -= 0.008 * x
  scene.tilt = Math.min(Math.max(scene.tilt + 0.008 * y, -limit - steepness), limit - steepness)
  const move = vector => turned(turned(vector, side, -scene.tilt), axis, scene.turn)
  scene.move({ eyeposition: move(from).map((value, i) => value + lookat[i]), upvector: move(upvector) })
  later()
}

let scene, last, isTurning
// A finger that moves up or down scrolls the page. After a start to the side, it turns the scene in all directions.
box.style.touchAction = 'pan-y'
box.addEventListener('pointerdown', event => {
  scene = event.isPrimary && !event.button ? sceneAt(event) : undefined
  last = event
  isTurning = false
  if (scene) box.setPointerCapture(event.pointerId)
})
box.addEventListener('pointermove', event => {
  box.style.cursor = scene ? 'grabbing' : sceneAt(event) ? 'grab' : ''
  if (!scene || (!isTurning && event.pointerType === 'touch' && Math.abs(event.clientX - last.clientX) < 5)) return
  isTurning = true
  turn(scene, event.clientX - last.clientX, event.clientY - last.clientY)
  last = event
})
for (const name of ['pointerup', 'pointercancel']) box.addEventListener(name, () => (scene = undefined))
