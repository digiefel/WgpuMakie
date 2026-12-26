// Six plots in space, in one figure: `scripts/plots-3d.jl`. A drag anywhere turns the camera of each.
import { between, canDraw, drag, fitCanvas, isEarly, loop, openViewer, orbit, screenOf, showPictures, still, TURNING } from './helpers.js'
import { compile } from './loading.js'

export async function plots3d(section) {
  const box = section.querySelector('.grid'), canvas = box.querySelector('canvas')
  if (!canDraw) return showPictures(box, '3d-plots/plots')
  const viewer = await openViewer(canvas)
  let figure, screen, cameras, turn = 0, tilt = 0, before = 0, pulled = true, most = 2, late = 0
  async function load() {
    screen = screenOf(canvas)
    figure = await viewer.figure('3d-plots/plots')
    cameras = figure.content.map(({ scene }) => orbit(scene))
    pulled = true
  }
  const wake = loop(box, now => {
    if (!figure || !box.classList.contains('ready')) return false
    if (screen !== screenOf(canvas)) load().then(wake)
    if (fitCanvas(canvas, most)) pulled = true
    const turns = !still && !box.classList.contains('held')
    if (turns && !pulled && isEarly(now, before)) return true
    if (turns) turn += 0.12 * Math.min((now - before) / 1000, 0.1)
    // A graphics card that is too slow for this many pixels gets fewer of them, after eight late pictures in a row.
    late = now - before > 1000 / TURNING + 28 ? late + 1 : 0
    if (late === 8 && most > 1) { most -= 0.5; late = 0 }
    before = now
    pulled = false
    for (const camera of cameras) camera.to(turn, tilt)
    viewer.draw(figure)
    return turns
  })
  drag(box, (dx, dy) => { turn -= dx * 0.008; tilt = between(cameras[0].start.tilt + tilt + dy * 0.008, -1.4, 1.4) - cameras[0].start.tilt; pulled = true; wake() }, () => wake())
  fitCanvas(canvas)
  await load()
  await compile(viewer, section, figure)
  box.classList.add('ready')
  wake()
}
