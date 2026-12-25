// The wind tunnel. The figure is a scatter plot with two shaders written in Julia: one computes the air, the other moves the points. `scripts/demos.jl` saves it.
import { between, canDraw, fitCanvas, grab, open, still } from './helpers.js'

const WIDTH = 512, HEIGHT = 256 // of the grid of the air, in which the cylinder has its place
const FILES = { '100k': '100-thousand', '1M': '1-million', '4M': '4-million' }
const stage = document.getElementById('wind'), button = document.querySelector('.bar button'), wind = document.querySelector('.bar [type=range]')
let viewer, figure, plot, canvas, frame = 0, plays = !still, seen = true, time = 0, before, cylinder, pulled

function draw(now) {
  frame = 0
  if (!figure) return
  // The time of the air stands still while the demo pauses.
  if (plays) time += Math.min((now - (before ?? now)) / 1000, 0.1)
  before = now
  fitCanvas(canvas, Infinity)
  viewer.draw(figure, figure, 0, time)
  if (plays && seen) wake()
}
const wake = () => { frame ||= requestAnimationFrame(draw) }
const apply = () => { plot?.change({ cylinder, wind: Number(wind.value) }); wake() }
async function show(count) {
  viewer?.close()
  viewer = figure = plot = undefined
  canvas?.remove()
  const own = (canvas = document.createElement('canvas'))
  canvas.setAttribute('aria-hidden', 'true')
  stage.classList.remove('ready')
  stage.append(canvas)
  fitCanvas(canvas, Infinity)
  const opened = await open(canvas), loaded = await opened.load(`figures/wind-tunnel/${FILES[count]}-points.html`)
  if (own !== canvas) return opened.close()
  ;[plot] = loaded.content[0].scene.plots
  pulled = cylinder ??= plot.cylinder
  apply()
  await opened.compile(loaded)
  if (own !== canvas) return
  viewer = opened
  figure = loaded
  before = undefined
  stage.classList.add('ready')
  wake()
}
const label = () => { button.textContent = plays ? 'Pause' : 'Play' }

if (canDraw) {
  button.addEventListener('click', () => { plays = !plays; label(); wake() })
  wind.addEventListener('input', apply)
  document.querySelector('.bar fieldset').addEventListener('change', event => show(event.target.value).catch(console.error))
  grab(stage, (dx, dy) => {
    const cell = WIDTH / stage.clientWidth
    pulled = [pulled[0] + dx * cell, pulled[1] - dy * cell]
    cylinder = [between(pulled[0], 24, WIDTH * 0.8), between(pulled[1], 20, HEIGHT - 20)]
    apply()
  }, () => { pulled = cylinder })
  new IntersectionObserver(([entry]) => { seen = entry.isIntersecting; if (plays && seen) wake() }).observe(stage)
  // `?count=100k` begins with fewer points.
  const first = new URLSearchParams(location.search).get('count') ?? '1M'
  document.querySelector(`[value="${first}"]`).checked = true
  label()
  show(first).catch(console.error)
} else {
  stage.innerHTML = '<img class="still" src="pictures/stills/wind-tunnel.webp" alt="Colored streams of points swirl behind a cylinder.">'
  document.querySelector('.bar').classList.add('without')
}
