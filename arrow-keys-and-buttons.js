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
      else { stop(); root.classList.remove('moves') }
    }
    frame = requestAnimationFrame(draw)
  }
  function go(way) {
    // During a movement, one more press goes one step farther.
    const from = goal ?? scrollY, places = stops(), next = way > 0 ? places.find(place => place > from + 0.12 * innerHeight) : places.findLast(place => place < from - 0.12 * innerHeight)
    if (next !== undefined) move(next)
  }
  // The reader's own scrolling always wins. When it ends in a change where the page is locked, the page goes on to a finished step, and the
  // browser takes over again.
  let heading = 1
  const settle = () => {
    clearTimeout(rest)
    rest = setTimeout(() => {
      const inside = [...document.querySelectorAll('.lock')].map(el => el.getBoundingClientRect()).some(({ top, bottom }) => top <= 1 && bottom >= innerHeight - 1)
      if (inside || !root.classList.contains('snaps')) return root.classList.remove('moves')
      const places = stops(), after = places.find(place => place > scrollY) ?? scrollY, before = places.findLast(place => place < scrollY) ?? scrollY
      move((scrolling.pull < 1 ? after - scrollY < scrollY - before : heading > 0) ? after : before)
    }, 220)
  }
  // The notches of a mouse wheel come one by one, and the browser would take each back to the rest before. So with such a wheel, the page
  // does the work of the browser. A touchpad sends its events without a pause.
  let notches = 0, wheeled = 0
  const isNotched = event => {
    const pause = event.timeStamp - wheeled
    wheeled = event.timeStamp
    if (event.deltaMode === 1 || (Math.abs(event.wheelDeltaY) >= 120 && event.wheelDeltaY % 120 === 0 && Math.abs(event.wheelDeltaY / event.deltaY) < 2)) return true
    notches = pause < 45 ? 0 : pause < 400 ? notches + 1 : notches
    return notches > 1
  }
  addEventListener('wheel', event => {
    if (event.ctrlKey || !event.deltaY) return
    heading = Math.sign(event.deltaY)
    if (isNotched(event)) root.classList.add('moves')
    if (frame) stop()
    if (root.classList.contains('moves')) settle()
  }, { passive: true })
  addEventListener('touchmove', () => { if (frame) { stop(); settle() } }, { passive: true })
  addEventListener('scroll', () => { if (!frame && root.classList.contains('moves')) settle() }, { passive: true })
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
