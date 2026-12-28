// Three buttons for a section with code: to the plot before, play, and to the next plot.
// The page also ends at the peak of each transition until the reader has played it.
import { beginOf, between, still, way } from './helpers.js'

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
 *     play              ├──────▶                   ├──────▶     from anywhere in a transition, and from its end to that of the next
 *     next              ├──────▶                   ├──────▶     the same at once
 *
 * After `lock()`, the page ends at the *peak* of the first transition that the reader has not played. `peaks` has the peak of each, as a share of its movement:
 *
 *     address                                  the page ends
 *     index.html                               at the peak of 1 to 2
 *     index.html#<data-id of code 1 to 2>      at the peak of 2 to 3
 *     index.html#<data-id of code 2 to 3>      where it always does, as with a link to a section farther down
 *
 * Play puts the transition into the address. So a reload, a bookmark and the way back from another page don't lock again what the reader has seen.
 */
export function addPlayer(section, peaks) {
  const stage = section.querySelector('.stage'), path = way(section), codes = [...stage.querySelectorAll('.code')], count = peaks.length, root = document.documentElement, main = section.parentElement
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
  const current = () => { let k = count - 1; while (k > 0 && scrollY < path.placeOf(k, 0) - near()) k--; return k }
  /** The same, but at the end of a transition it is already the next one. */
  const coming = () => { const k = current(); return scrollY < path.placeOf(k, 1) - near() ? k : Math.min(k + 1, count - 1) }

  // How many transitions the reader has played, and where the page ends until they play the next one.
  let played = count
  const end = () => path.placeOf(played, peaks[played])
  function layOut() {
    root.classList.toggle('stops', played < count)
    main.style.height = played < count ? `${end() + innerHeight}px` : ''
    path.last = played < count ? played + beginOf(played) + peaks[played] * (1 - beginOf(played)) : Infinity
    update()
  }
  function unlock(k) {
    if (k <= played) return false
    played = k
    layOut()
    return true
  }
  /** How many transitions the reader has played if they come to the place `#name`. */
  function playedAt(name) {
    const k = codes.findIndex(code => `#${code.dataset.id}` === name)
    return k >= 0 ? k + 1 : document.getElementById(name.slice(1)) ? count : 0
  }
  /** Let the page scroll on from the transition `k`, and put it into the address. */
  const pass = k => { if (unlock(k + 1)) history.replaceState(history.state, '', `#${codes[k].dataset.id}`) }
  function lock() {
    if (still) return
    played = playedAt(location.hash)
    // The reader can already be farther down.
    while (played < count && scrollY > end() + near()) played++
    layOut()
    addEventListener('resize', layOut)
    // A link to a section, or the tab key, leads to what is below.
    addEventListener('click', event => { const link = event.target.closest?.('a[href^="#"]'); if (link) unlock(playedAt(link.hash)) }, { capture: true })
    addEventListener('hashchange', () => unlock(playedAt(location.hash)))
    addEventListener('focusin', event => { if (!section.contains(event.target)) unlock(count) })
  }

  // Play moves the picture itself, and the page follows when it ends. If it moved the page, a scroll that still comes to rest would pull both back.
  let frame = 0
  const stop = () => {
    if (!frame) return
    cancelAnimationFrame(frame)
    frame = 0
    const k = Math.min(Math.floor(path.shown), count - 1), begin = beginOf(k)
    go(path.shown > count - 0.001 ? path.placeOf(count - 1, 1) : path.placeOf(k, (path.shown - k - begin) / (1 - begin)))
    path.played = undefined
    section.classList.remove('plays')
    draw(middle, 'play')
    update()
  }
  function play() {
    if (frame) return stop()
    const k = coming(), start = between(path.shown, k + beginOf(k), k + 1), begin = performance.now()
    path.played = start
    pass(k)
    section.classList.add('plays')
    draw(middle, 'pause')
    const run = now => {
      // It takes half a second to reach its speed.
      const seconds = Math.max(now - begin, 0) / 1000, passed = seconds < 0.5 ? seconds ** 2 : seconds - 0.25
      path.played = Math.min(start + passed / SECONDS * (1 - beginOf(k)), k + 1)
      path.wake()
      frame = requestAnimationFrame(run)
      if (path.shown >= k + 1) stop()
    }
    frame = requestAnimationFrame(run)
    update()
  }
  add('before', () => {
    stop()
    const k = current(), from = path.placeOf(k, 0)
    go(scrollY > from + near() ? from : path.placeOf(Math.max(k - 1, 0), 0))
  })
  const middle = add('play', play)
  const next = add('next', () => {
    stop()
    const k = coming()
    pass(k)
    go(path.placeOf(k, 1))
  })
  function update() {
    next.disabled = scrollY > path.placeOf(count - 1, 1) - near()
    middle.disabled = next.disabled && !frame
    // At a peak, the button says that the page goes on from here.
    row.classList.toggle('waits', !frame && played < count && scrollY > end() - near())
  }
  // The reader's own scrolling, or another button, takes over.
  const leave = event => { if (!row.contains(event.target)) stop() }
  for (const kind of ['wheel', 'touchstart', 'pointerdown', 'keydown']) addEventListener(kind, leave, { passive: true, capture: true })
  addEventListener('scroll', update, { passive: true })
  stage.append(row)

  // The buttons stand below the code in one place, so all codes end at the same height. The longest is in the middle of the window.
  new ResizeObserver(() => stage.style.setProperty('--code', `${Math.max(...codes.map(code => code.offsetHeight))}px`)).observe(codes[0])
  return { lock }
}
