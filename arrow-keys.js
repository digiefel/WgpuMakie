// The arrow keys go to the next rest of the page or the one before: a step of a presentation, a section, or a row of its pictures.
import { between, scrolling, still } from './helpers.js'

/** The places of the page that a step goes to, from the top to the bottom. */
function stops() {
  const end = document.documentElement.scrollHeight - innerHeight
  // A little inside of a rest, so that the picture stands still there.
  const places = [...document.querySelectorAll('.rest, .wide, .free, #how li')].map(el => el.getBoundingClientRect().top + scrollY + (el.matches('li') ? -0.09 * innerHeight : el.matches('.rest') ? Math.min(0.1 * innerHeight, (el.offsetHeight - innerHeight) / 2) : 0))
  places[0] = 0
  return [...places, end].map(place => Math.round(between(place, 0, end))).sort((a, b) => a - b).filter((place, k, all) => k === 0 || place - all[k - 1] > 0.3 * innerHeight)
}

export function followArrowKeys() {
  const root = document.documentElement
  let frame = 0, goal
  // During a movement, the browser must not make each of its pictures end at a rest.
  const stop = () => { cancelAnimationFrame(frame); frame = 0; goal = undefined }
  const release = () => { stop(); root.classList.remove('moves') }
  function move(next) {
    stop()
    if (still) return scrollTo({ top: next, behavior: 'instant' })
    goal = next
    root.classList.add('moves')
    const start = scrollY, begin = performance.now(), time = between((Math.abs(next - start) / innerHeight) * 1000 * scrolling.move, 700 * scrolling.move, 2000 * scrolling.move)
    const draw = now => {
      const t = between((now - begin) / time, 0, 1), eased = t < 0.5 ? 4 * t ** 3 : 1 - (2 - 2 * t) ** 3 / 2
      scrollTo({ top: start + (next - start) * eased, behavior: 'instant' })
      if (t < 1) frame = requestAnimationFrame(draw)
      else release()
    }
    frame = requestAnimationFrame(draw)
  }
  function go(way) {
    // During a movement, one more press goes one step farther.
    const from = goal ?? scrollY, places = stops(), next = way > 0 ? places.find(place => place > from + 0.12 * innerHeight) : places.findLast(place => place < from - 0.12 * innerHeight)
    if (next !== undefined) move(next)
    // The website ends here until the reader plays the transition: see `player.js`.
    else if (way > 0) document.querySelector('.stops .play')?.click()
  }
  addEventListener('wheel', event => { if (frame && !event.ctrlKey && event.deltaY) release() }, { passive: true })
  addEventListener('touchstart', () => { if (frame) release() }, { passive: true })
  addEventListener('keydown', event => {
    const way = { ArrowDown: 1, ArrowUp: -1 }[event.key]
    if (!way || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey || event.target.closest?.('input, textarea, select')) return
    event.preventDefault()
    if (!event.repeat || !frame) go(way)
  })
}
