// The arrow keys and the two round buttons go to the next rest of the page or the one before: a step of a presentation, a section, or a row of its pictures.
import { between, scrolling, still } from './helpers.js'

/** The places of the page that a step goes to, from the top to the bottom. */
function stops() {
  const end = document.documentElement.scrollHeight - innerHeight
  // A little inside of a rest, so that the picture stands still there.
  const places = [...document.querySelectorAll('.rest, .wide, .free, #how li')].map(el => el.getBoundingClientRect().top + scrollY + (el.matches('li') ? -0.09 * innerHeight : el.matches('.rest') ? Math.min(0.1 * innerHeight, (el.offsetHeight - innerHeight) / 2) : 0))
  places[0] = 0
  return [...places, end].map(place => Math.round(between(place, 0, end))).sort((a, b) => a - b).filter((place, k, all) => k === 0 || place - all[k - 1] > 0.3 * innerHeight)
}

export function steps(up, down) {
  const root = document.documentElement
  let frame = 0, goal, rest = 0
  // During a movement, the browser must not make each of its pictures end at a rest.
  const stop = () => { cancelAnimationFrame(frame); frame = 0; goal = undefined }
  const release = () => { stop(); root.classList.remove('moves') }
  function move(next) {
    stop()
    clearTimeout(rest)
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
  }
  // When the reader's own scrolling ends close to the next picture in its direction, the page goes on to it. The picture that they leave never
  // pulls them back. Their next scroll or touch stops the movement.
  // `before` is the farthest place in the direction `heading`.
  let before = scrollY, heading = 1, isTouched = false
  const settle = () => {
    clearTimeout(rest)
    rest = setTimeout(() => {
      if (frame || isTouched || !root.classList.contains('snaps')) return
      // How far each picture is ahead: from its first place on the way down, and from its last on the way up.
      const ahead = [...document.querySelectorAll('.rest.picture')].map(el => el.getBoundingClientRect()).map(({ top, bottom }) => heading > 0 ? top : innerHeight - bottom)
      const next = Math.min(...ahead.filter(far => far > 1))
      if (next < (scrolling.pull * scrolling.change * innerHeight) / 100) move(scrollY + heading * (next + innerHeight / 100))
    }, 120)
  }
  addEventListener('scroll', () => {
    // The browser itself scrolls by less than a hundredth of the window at the end, in either direction.
    if (heading * (scrollY - before) < -0.015 * innerHeight) heading = -heading
    if (heading * (scrollY - before) > 0 || frame) before = scrollY
    if (!frame) settle()
  }, { passive: true })
  addEventListener('wheel', event => { if (frame && !event.ctrlKey && event.deltaY) release() }, { passive: true })
  addEventListener('touchstart', () => { isTouched = true; if (frame) release() }, { passive: true })
  for (const end of ['touchend', 'touchcancel']) addEventListener(end, event => { isTouched = event.touches.length > 0; settle() }, { passive: true })
  addEventListener('keydown', event => {
    const way = { ArrowDown: 1, ArrowUp: -1 }[event.key]
    if (!way || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey || event.target.closest?.('input, textarea, select')) return
    event.preventDefault()
    if (!event.repeat || !frame) go(way)
  })
  up.addEventListener('click', () => go(-1))
  down.addEventListener('click', () => go(1))
  const show = () => { up.disabled = scrollY < 8; down.disabled = scrollY > root.scrollHeight - innerHeight - 8 }
  addEventListener('scroll', show, { passive: true })
  addEventListener('resize', show)
  show()
}
