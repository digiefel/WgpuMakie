// The three buttons under the code of a transition: to its beginning, play, and to its end. They only scroll the page, which moves the picture.
import { way } from './helpers.js'

const SECONDS = 3
const ICONS = { begin: 'M17 6l-7 6 7 6M7 6v12', play: 'M8 5v14l11-7z', pause: 'M8 6v12M16 6v12', end: 'M7 6l7 6-7 6M17 6v12' }
const NAMES = { begin: 'To the beginning of the transition', play: 'Play the transition', pause: 'Pause', end: 'To the end of the transition' }

/** Add the buttons to each code of a section. */
export function addPlayers(section) {
  section.querySelectorAll('.code').forEach((code, k) => {
    const row = document.createElement('div'), path = way(section), root = document.documentElement
    row.className = 'player'
    const add = (kind, act) => {
      const button = document.createElement('button')
      button.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path/></svg>'
      button.addEventListener('click', act)
      row.append(button)
      return draw(button, kind)
    }
    const draw = (button, kind) => { button.className = kind; button.ariaLabel = NAMES[kind]; button.querySelector('path').setAttribute('d', ICONS[kind]); return button }
    const go = top => scrollTo({ top, behavior: 'instant' })
    let frame = 0
    const stop = () => { if (!frame) return; cancelAnimationFrame(frame); frame = 0; root.classList.remove('moves'); section.classList.remove('plays'); draw(middle, 'play') }
    function play() {
      if (frame) return stop()
      const [from, to] = path.movement(k), start = scrollY > to - 0.02 * (to - from) || scrollY < from ? from : scrollY, begin = performance.now()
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
    add('begin', () => { stop(); go(path.movement(k)[0]) })
    const middle = add('play', play)
    add('end', () => { stop(); go(path.movement(k)[1]) })
    // The reader's own scrolling, or another button, takes over.
    const leave = event => { if (!row.contains(event.target)) stop() }
    for (const kind of ['wheel', 'touchstart', 'pointerdown', 'keydown']) addEventListener(kind, leave, { passive: true, capture: true })
    code.append(row)
  })
}
