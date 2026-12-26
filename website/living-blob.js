// The living blob. The figure is a scatter plot with an animation: shaders that living-blob.jl writes in Julia. This page turns the camera, gives the
// parameters of the animation the values of the sliders, and shows the program.
import { between, canDraw, fitCanvas, grab, loop, open, smooth, still, unitOf } from './helpers.js'
import { showProgram } from './program.js'

const PHONE = matchMedia('(pointer: coarse)').matches
const viewer = canDraw && await open(document.querySelector('#blob canvas')), figure = await viewer?.load?.(`figures/animated-particles/blob-${PHONE ? 'phone' : 'desktop'}.html`)
const axis = figure?.content.find(({ type }) => type === 'Axis').blockscene.plots.flatMap(plot => [plot, ...plot.plots]).filter(plot => 'seen' in plot)
const scene = figure?.content.find(({ type }) => type === 'LScene').scene, plot = scene?.plots[0], MOST = plot ? plot.count / 0.4 : 1e6
// How many units of the figure are one unit of the plot.
const SCALE = 300
const SLIDERS = [
  // name, label, lowest, highest, first value
  ['count', 'Number of markers', MOST / 100, MOST, 0.4 * MOST],
  ['markersize', 'Marker size', 0.5, 8, PHONE ? 1.4 : 2],
  ['thickness', 'Thickness', 0, 1, 0.35],
  ['pressure', 'Pressure', 0, 0.05, 0.016],
  ['attraction', 'Attraction', 0, 0.003, 0.0005],
  ['muscles', 'Muscles', 0, 0.008, 0.002],
  ['current', 'Current', 0, 0.001, 0.0001],
  ['trembling', 'Trembling', 0, 4, 1],
  ['glow', 'Glow', 0, 40, 10],
]

const stage = document.getElementById('blob'), canvas = stage.querySelector('canvas'), box = document.querySelector('.sliders')
const pauses = document.querySelector('[data-pause]'), shows = document.querySelectorAll('[name=shows]')
const program = await showProgram(document.querySelector('.code'), 'living-blob.jl')

const values = {}
for (const [name, label, low, high, first] of SLIDERS) {
  const row = document.createElement('label'), input = Object.assign(document.createElement('input'), { type: 'range', min: 0, max: 1000 }), output = document.createElement('output')
  // The steps are even for the square root, so that the small values are easy to reach.
  const toValue = place => name === 'count' ? Math.round(low + (high - low) * place / 1000) : low + (high - low) * (place / 1000) ** 2
  const show = () => { output.textContent = name === 'count' ? values.count.toLocaleString('en') : String(Number(values[name].toPrecision(2))) }
  const reset = () => { values[name] = first; input.value = 1000 * (name === 'count' ? (first - low) / (high - low) : Math.sqrt((first - low) / (high - low))); show() }
  input.addEventListener('input', () => { values[name] = toValue(input.valueAsNumber); show(); program.light(name); stir() })
  row.addEventListener('pointerenter', () => program.light(name, false))
  row.addEventListener('pointerleave', () => program.light())
  row.append(label, output, input)
  row.dataset.name = name
  reset()
  row.reset = reset
  box.append(row)
}
program.chosen = name => box.childNodes.forEach(row => row.classList.toggle('on', row.dataset.name === name))

let runs = !still, lives = false, turn = 0, tilt = 0, sway = 0, last, stirred = performance.now(), view, wake = () => {}
const pointer = { place: [9, 9, 9], push: [0, 0, 0] }, stir = () => { stirred = performance.now(); wake() }
document.querySelector('[data-reset]').addEventListener('click', () => { box.childNodes.forEach(row => row.reset()); turn = tilt = sway = 0; stir() })
const label = () => { pauses.textContent = runs ? 'Pause' : 'Play' }
pauses.addEventListener('click', () => { runs = !runs; label(); stir() })
label()

// The directions of the camera of the program, turned by the angles `yaw` and `pitch` around the middle of the blob: to the right, up, and out of the screen.
function directions(yaw, pitch) {
  const [a, b, c, d] = [Math.cos(yaw), Math.sin(yaw), Math.cos(pitch), Math.sin(pitch)]
  return { across: [a, 0, b], up: [d * b, c, -d * a], out: [-c * b, d, c * a] }
}

/** Let the markers go, or bring them back. */
function go(toBlob) {
  lives = toBlob
  shows.forEach(input => { input.checked = (input.value === 'blob') === lives })
  stir()
}
shows.forEach(input => input.addEventListener('change', () => go(input.value === 'blob')))

function draw(now, seconds) {
  fitCanvas(canvas)
  if (runs && lives && !stage.classList.contains('held')) sway += 0.12 * seconds
  // In the scatter plot, the camera goes back to the front.
  if (!lives) { const back = Math.exp(-4 * seconds); sway = back * (((sway + turn + Math.PI) % (2 * Math.PI) + 2 * Math.PI) % (2 * Math.PI) - Math.PI); turn = 0; tilt *= back }
  view = directions(sway + turn, tilt)
  const { across, up, out } = view, far = Math.hypot(...scene.eyeposition)
  scene.change({ eyeposition: out.map(v => v * far), upvector: up })
  // The axis fades with the change, as in `to_blob!` of the program.
  const goal = lives ? 0 : 1
  if (seen !== goal) {
    seen = seen < goal ? Math.min(goal, seen + seconds) : Math.max(goal, seen - seconds)
    for (const part of axis) part.change({ seen: smooth(seen) })
  }
  const slow = Math.exp(-seconds * 8)
  pointer.push = Math.hypot(...pointer.push) < 1e-4 ? [0, 0, 0] : pointer.push.map(v => v * slow)
  // The light comes from the upper left of the camera.
  plot.change({ ...values, alive: lives ? 1 : 0, light: across.map((v, k) => -0.5 * v + 0.6 * up[k] + 0.62 * out[k]), pointer: pointer.place, push: pointer.push })
  // The time of the figure stands still while the animation rests.
  if (runs) time += seconds
  viewer.draw(figure, figure, 0, time)
  return runs || seen !== goal || now - stirred < 300
}
let time = 0, seen = 1

if (canDraw) {
  fitCanvas(canvas)
  await viewer.compile(figure)
  stage.classList.add('ready')
  wake = loop(stage, draw)
  grab(stage, (dx, dy) => { if (!lives) return; turn += dx * 0.006; tilt = between(tilt + dy * 0.006, -1.4, 1.4); stir() }, stir)
  // The pointer pushes the blob: where it is in the plane through the middle of the blob, and how far it goes in a refresh.
  stage.addEventListener('pointermove', event => {
    if (stage.classList.contains('held')) return (last = undefined)
    const now = performance.now(), { width, height, left, top } = canvas.getBoundingClientRect(), unit = canvas.width / width / unitOf(canvas, figure) / SCALE
    const x = (event.clientX - left - width / 2) * unit, y = (top + height / 2 - event.clientY) * unit, at = view.across.map((v, k) => v * x + view.up[k] * y)
    if (last && now - last.now < 100) {
      const refreshes = Math.max((now - last.now) / 16.7, 0.5), push = at.map((v, k) => (v - last.at[k]) / refreshes)
      pointer.push = push.map(v => v * Math.min(1, 0.035 / (Math.hypot(...push) || 1)))
    }
    pointer.place = at
    last = { at, now }
    stir()
  })
  go(false)
  // The scatter plot stands for a moment, so that the reader sees what becomes the blob.
  setTimeout(() => { if (!lives) go(true) }, 2500)
} else {
  stage.innerHTML = '<img class="still" src="pictures/stills/living-blob.webp" alt="A glowing blob of markers.">'
  document.querySelector('.panel').remove()
}
