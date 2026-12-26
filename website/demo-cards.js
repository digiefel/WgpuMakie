// The figures in the gallery of the demos. WgpuMakie draws the card in the middle, from figures with fewer and larger markers than those of the demos
// themselves: see `scripts/demos.jl`. The other cards rest.
import { between, canDraw, fitCanvas, isEarly, look, open, orbit, smooth, still, TURNING } from './helpers.js'
import { calm, compile, loaded, near } from './loading.js'

// What moves in each figure besides its own animation: a function that gets the time in seconds. `from` is the time at which a card begins, which is
// that of its picture in `pictures/demos`, so that nobody sees when the figure takes the picture's place.
const CARDS = {
  'wind-tunnel': { from: 8, rate: 60, begin: () => () => {} },
  'animated-particles': { from: 8, rate: 60, begin: particles },
  'surface-and-meshes': { from: 0, rate: TURNING, begin: surface },
}
// The longest time from one frame to the next: WgpuMakie runs at most 4 steps of an animation for a frame, and leaves out the others.
const LONGEST = 4 / 60

/** The scatter plot becomes the blob and comes back, again and again. Meanwhile the camera swings to one side. */
function particles(figure) {
  const PERIOD = 14, BLOB = [1.5, 12]
  const axis = figure.content.find(({ type }) => type === 'Axis').blockscene.plots.flatMap(plot => [plot, ...plot.plots]).filter(plot => 'seen' in plot)
  const { scene } = figure.content.find(({ type }) => type === 'LScene'), [plot] = scene.plots, far = Math.hypot(...scene.eyeposition)
  return time => {
    const at = time % PERIOD, share = between((at - BLOB[0]) / (BLOB[1] - BLOB[0]), 0, 1), turn = 0.8 * Math.sin(Math.PI * share) ** 2, [s, c] = [Math.sin(turn), Math.cos(turn)]
    const seen = 1 - smooth(between(at - BLOB[0], 0, 1)) + smooth(between(at - BLOB[1], 0, 1))
    for (const part of axis) part.change({ seen })
    scene.change({ eyeposition: [-s * far, 0, c * far] })
    // The light comes from the upper left of the camera.
    plot.change({ alive: share > 0 && share < 1 ? 1 : 0, light: [-0.5 * c - 0.62 * s, 0.6, -0.5 * s + 0.62 * c] })
  }
}

/** The camera turns around the scene, nearer to it than in the demo, because the card is small. */
function surface(figure) {
  const { scene } = figure.content[0], { start } = orbit(scene), far = 0.75 * Math.hypot(...scene.eyeposition.map((v, k) => v - scene.lookat[k]))
  return time => look(scene, start.turn + 0.2 * time, start.tilt, far)
}

/** A card with a figure. `show(true)` lets it move. */
async function drawCard(section, card, canvas) {
  const { from, rate, begin } = CARDS[canvas.dataset.figure], viewer = await open(canvas), figure = await viewer.load(`figures/${canvas.dataset.figure}/card.html`), move = begin(figure)
  let time = 0, before = 0, frame = 0, moves = false
  const draw = seconds => { fitCanvas(canvas); time += seconds; move(time); viewer.draw(figure, figure, 0, time) }
  fitCanvas(canvas)
  await compile(viewer, section, figure)
  // The animation computes each moment from the one before. WgpuMakie leaves out a frame while the graphics card is behind, so wait for each.
  const { queue } = canvas.getContext('webgpu').getConfiguration().device
  draw(0)
  while (time < from) { await queue.onSubmittedWorkDone(); draw(Math.min(LONGEST, from - time)) }
  canvas.parentElement.classList.add('ready')
  const run = now => {
    frame = moves ? requestAnimationFrame(run) : 0
    if (isEarly(now, before, rate)) return
    draw(between((now - before) / 1000, 0, LONGEST))
    before = now
  }
  return shows => { moves = shows; if (shows && !frame) { before = performance.now(); frame = requestAnimationFrame(run) } }
}

/** Draw the figures of `cards` when the reader comes near `section`: first that of the card in the middle, then the others. */
export async function drawCards(section, cards) {
  if (!canDraw || still) return
  await loaded
  await near(section)
  const drawn = new Map()
  let isSeen = false
  const middle = () => cards.find(card => card.classList.contains('now')), update = () => drawn.forEach((show, card) => show(isSeen && card === middle()))
  new IntersectionObserver(([entry]) => { isSeen = entry.isIntersecting; update() }, { threshold: 0.2 }).observe(section.querySelector('.demos'))
  section.querySelector('.demos').addEventListener('scroll', update, { passive: true })
  const left = new Map(cards.map(card => [card, card.querySelector('canvas')]).filter(([, canvas]) => canvas))
  while (left.size) {
    await calm(section)
    const card = left.has(middle()) ? middle() : left.keys().next().value, canvas = left.get(card)
    left.delete(card)
    drawn.set(card, await drawCard(section, card, canvas))
    update()
  }
}
