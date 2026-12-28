// Three buttons for a section with code: to the plot before, play, and to the next plot. They only scroll the page, which moves the picture.
import { way } from './helpers.js'

const SECONDS = 3
const KINDS = {
  before: ['The plot before', 'M17 6l-7 6 7 6M7 6v12'],
  play: ['Play the transition', 'M8 5v14l11-7z'],
  pause: ['Pause', 'M8 6v12M16 6v12'],
  next: ['The next plot', 'M7 6l7 6-7 6M17 6v12'],
}

/**
 * Add the buttons to a section. Each press of `before` and `next` leads to another plot:
 *
 *     plot       1 ───────────▶ 2           2 ───────────▶ 3
 *     text       code of 1 to 2             code of 2 to 3
 *     before     ◀──────┤                   ◀──────┤            from anywhere in a transition, and from its beginning to that of the one before
 *     next              ├──────▶                   ├──────▶     from anywhere in a transition, and from its end to that of the next
 */
export function addPlayer(section) {
  const stage = section.querySelector('.stage'), path = way(section), count = stage.querySelectorAll('.code').length, root = document.documentElement
  const row = document.createElement('div')
  row.className = 'player'
  const draw = (button, kind) => { button.className = kind; button.ariaLabel = KINDS[kind][0]; button.querySelector('path').setAttribute('d', KINDS[kind][1]); return button }
  const add = (kind, act) => {
    const button = document.createElement('button')
    button.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path/></svg>'
    button.addEventListener('click', act)
    row.append(button)
    return draw(button, kind)
  }
  const go = top => scrollTo({ top, behavior: 'instant' })
  // The browser ends a scroll at a whole hundredth of the window.
  const near = () => 0.015 * innerHeight
  /** The transition where the page is: it lasts until the next one begins. */
  const current = () => { let k = count - 1; while (k > 0 && scrollY < path.movement(k)[0] - near()) k--; return k }

  let frame = 0
  const stop = () => { if (!frame) return; cancelAnimationFrame(frame); frame = 0; root.classList.remove('moves'); section.classList.remove('plays'); draw(middle, 'play') }
  function play() {
    if (frame) return stop()
    const [from, to] = path.movement(current()), start = scrollY > to - near() || scrollY < from ? from : scrollY, begin = performance.now()
    root.classList.add('moves')
    section.classList.add('plays')
    draw(middle, 'pause')
    const scroll = now => {
      const top = Math.min(start + (now - begin) / 1000 / SECONDS * (to - from), to)
      go(Math.max(top, start))
      frame = requestAnimationFrame(scroll)
      if (top >= to) stop()
    }
    frame = requestAnimationFrame(scroll)
  }
  add('before', () => {
    stop()
    const k = current(), [from] = path.movement(k)
    go(scrollY > from + near() ? from : path.movement(Math.max(k - 1, 0))[0])
  })
  const middle = add('play', play)
  const next = add('next', () => {
    stop()
    const k = current(), [, to] = path.movement(k)
    go(scrollY < to - near() ? to : path.movement(Math.min(k + 1, count - 1))[1])
  })
  // The reader's own scrolling, or another button, takes over.
  const leave = event => { if (!row.contains(event.target)) stop() }
  for (const kind of ['wheel', 'touchstart', 'pointerdown', 'keydown']) addEventListener(kind, leave, { passive: true, capture: true })
  addEventListener('scroll', () => { next.disabled = scrollY > path.movement(count - 1)[1] - near() }, { passive: true })
  stage.append(row)
}
