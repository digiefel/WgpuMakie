// An example of WgpuMakie in space. The page turns the camera around the middle of the scene.
import { between, canDraw, fitCanvas, grab, loop, open, orbit, still } from './helpers.js'
import { showProgram } from './program.js'

const stage = document.querySelector('.stage'), canvas = stage.querySelector('canvas'), pauses = document.querySelector('[data-pause]')
await showProgram(document.querySelector('.code'), 'surface-and-meshes.jl')
let turn = 0, tilt = 0, runs = !still, wake = () => {}
const label = () => { pauses.textContent = runs ? 'Pause' : 'Play' }
pauses.addEventListener('click', () => { runs = !runs; label(); wake() })
document.querySelector('[data-reset]').addEventListener('click', () => { turn = tilt = 0; wake() })
label()

if (canDraw) {
  const viewer = await open(canvas), figure = await viewer.load('figures/surface-and-meshes/figure.html'), camera = orbit(figure.content[0].scene), { start } = camera
  fitCanvas(canvas)
  await viewer.compile(figure)
  stage.classList.add('ready')
  wake = loop(stage, (now, seconds) => {
    fitCanvas(canvas)
    const turns = runs && !stage.classList.contains('held')
    if (turns) turn += 0.2 * seconds
    camera.to(turn, tilt)
    viewer.draw(figure)
    return turns
  })
  grab(stage, (dx, dy) => { turn -= dx * 0.008; tilt = between(start.tilt + tilt + dy * 0.008, -1.5, 1.5) - start.tilt; wake() }, () => wake())
} else {
  stage.innerHTML = '<img class="still" src="pictures/demos/surface-and-meshes.webp" alt="A surface, a sphere and a ring of small spheres.">'
  pauses.parentElement.remove()
}
