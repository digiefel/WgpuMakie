// The figures in the gallery of the demos. WgpuMakie draws the card in the middle, from figures with fewer and larger markers than those of the demos
// themselves. The other cards rest.
//
// The file `card.js` of a demo says how its card moves. `begin(figure)` gives a function that gets the time in seconds and changes the figure. `rate` is how many
// frames it draws in a second. `from` is the time at which it begins, which is that of the picture `card.webp`, so that nobody sees when the figure takes its place.
import { between, canDraw, fitCanvas, isEarly, open, still } from './helpers.js'
import { calm, loaded, near } from './loading.js'

// The longest time from one frame to the next: WgpuMakie runs at most 4 steps of an animation for a frame, and leaves out the others.
const LONGEST = 4 / 60

/** A card with a figure: `show(true)` lets it move, `rest` gives back the memory for its frames, and `drawAgain` makes the last frame again after that. */
async function drawCard(section, card, canvas) {
  const name = canvas.dataset.demo, { from, rate, begin } = await import(`./demos/${name}/card.js`), viewer = await open(canvas), figure = await viewer.load(`figures/${name}/card.html`), move = begin(figure)
  let time = 0, before = 0, frame = 0, moves = false
  const draw = seconds => { fitCanvas(canvas); time += seconds; move(time); viewer.draw(figure, figure, 0, time) }
  fitCanvas(canvas)
  await calm(loaded, section)
  await viewer.compile(figure)
  // The animation computes each moment from the one before. WgpuMakie leaves out a frame while the graphics card is behind, so wait for each.
  const { queue } = canvas.getContext('webgpu').getConfiguration().device
  draw(0)
  while (time < from) { await queue.onSubmittedWorkDone(); draw(Math.min(LONGEST, from - time)) }
  canvas.parentElement.classList.add('ready')
  const run = now => {
    frame = moves ? requestAnimationFrame(run) : 0
    if (!moves || isEarly(now, before, rate)) return
    draw(between((now - before) / 1000, 0, LONGEST))
    before = now
  }
  const show = shows => { moves = shows; if (shows && !frame) { before = performance.now(); frame = requestAnimationFrame(run) } }
  return { show, rest: viewer.rest, drawAgain: () => draw(0) }
}

/** Draw the figures of `cards` when the reader comes near `section`: first that of the card in the middle, then the others. */
export async function drawCards(section, cards) {
  if (!canDraw || still) return
  await loaded
  await near(section)
  const drawn = new Map()
  let isSeen = false, isNear = true
  const middle = () => cards.find(card => card.classList.contains('now')), update = () => drawn.forEach(({ show }, card) => show(isSeen && card === middle()))
  new IntersectionObserver(([entry]) => { isSeen = entry.isIntersecting; update() }, { threshold: 0.2 }).observe(section.querySelector('.demos'))
  // Their memory comes back before the reader sees them: see `loop` in `helpers.js`.
  new IntersectionObserver(([entry]) => { isNear = entry.isIntersecting; drawn.forEach(card => isNear ? card.drawAgain() : card.rest()) }, { rootMargin: '50%' }).observe(section)
  section.querySelector('.demos').addEventListener('scroll', update, { passive: true })
  const left = new Map(cards.map(card => [card, card.querySelector('canvas')]).filter(([, canvas]) => canvas))
  while (left.size) {
    await calm(loaded, section)
    const card = left.has(middle()) ? middle() : left.keys().next().value, canvas = left.get(card)
    left.delete(card)
    const figure = await drawCard(section, card, canvas)
    if (!isNear) figure.rest()
    drawn.set(card, figure)
    update()
  }
}
