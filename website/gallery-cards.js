// The figures in the gallery of the demos. WgpuMakie draws the card in the middle, from figures with fewer and larger markers than those of the demos
// themselves. The other cards rest.
//
// The file `card.js` of a demo says how its card moves. `begin(figure)` gives a function that gets the time in seconds and changes the figure. `rate` is how many
// frames it draws in a second. `from` is the time at which it begins, which is that of the picture `card.webp`, so that nobody sees when the figure takes its place.
import { between, canDraw, fitCanvas, isEarly, open, still } from './helpers.js'
import { calm, loaded, near } from './loading.js'

// The longest time from one frame to the next: WgpuMakie runs at most 4 steps of an animation for a frame, and leaves out the others.
const LONGEST = 4 / 60

/** A card with a figure. `show(true)` lets it move. */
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
    await calm(loaded, section)
    const card = left.has(middle()) ? middle() : left.keys().next().value, canvas = left.get(card)
    left.delete(card)
    drawn.set(card, await drawCard(section, card, canvas))
    update()
  }
}
