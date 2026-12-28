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

// The mouse, fingers and keys turn, move and zoom the scenes: see `control` of the viewer.
viewer.control(figure, later)
