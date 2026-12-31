// The controls of a section with code: play, and a line with a dot for each stop. A phone has a button back in place of the line, and an arrow forward on the one that plays.
// The page also ends at the stop of each transition until the reader has played it.
import { beginOf, between, still, way } from './helpers.js'

const SECONDS = 3
const KINDS = {
  before: ['The plot before', 'M15 5l-7 7 7 7'],
  play: ['Play the transition', 'M8 5v14l11-7z'],
  pause: ['Pause', 'M8 6v12M16 6v12'],
}

/**
 * Add the controls to a section. They lead from one *stop* to the next: a place where the picture stands still until the reader goes on. `peaks` says where
 * the stop of each transition is, as a share of its movement. There is also a stop at the beginning and one at the end. With `peaks = [0.25, 0, 0]`:
 *
 *     plot     1 ───────────────▶ 2           2 ───────────▶ 3           3 ───────────▶ 4
 *     text     code of 1 to 2                 code of 2 to 3             code of 3 to 4
 *     stop     0    1                         2                          3              4
 *     play          ├────────────────────────▶├─────────────────────────▶├─────────────▶
 *     before   ◀────┤◀────────────────────────┤◀─────────────────────────┤◀─────────────┤
 *
 * After `lock()`, the page ends at the stop of the first transition that the reader has not played:
 *
 *     address                                  the page ends
 *     index.html                               at stop 1
 *     index.html#<data-id of code 1 to 2>      at stop 2
 *     index.html#<data-id of code 2 to 3>      at stop 3
 *     index.html#<data-id of code 3 to 4>      where it always does, as with a link to a section farther down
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
    button.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path/><path class="forward" d="M9 5l7 7-7 7"/></svg>'
    button.addEventListener('click', act)
    row.append(button)
    return draw(button, kind)
  }
  const go = top => scrollTo({ top, behavior: 'instant' })
  // The browser ends a scroll at a whole hundredth of the window.
  const near = () => 0.015 * innerHeight
  // The moment of each stop, such as 1.2 in the way from the second plot to the third, and where the page is at a moment.
  const stops = [0, ...peaks.map((peak, k) => k + beginOf(k) + peak * (1 - beginOf(k))), count]
  const placeAt = moment => { const k = Math.min(Math.floor(moment), count - 1); return path.placeOf(k, (moment - k - beginOf(k)) / (1 - beginOf(k))) }
  path.alignPlayerStops(() => stops.slice(1, -1).map(placeAt))

  // How many transitions the reader has played, and where the page ends until they play the next one.
  let played = count
  const end = () => placeAt(stops[played + 1])
  function layOut() {
    root.classList.toggle('stops', played < count)
    main.style.height = played < count ? `${end() + innerHeight}px` : ''
    path.last = played < count ? stops[played + 1] : Infinity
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
  // `goal` is the number of the stop where it ends.
  let frame = 0, goal = 0, stopped = 0
  const stop = () => {
    if (!frame) return
    cancelAnimationFrame(frame)
    frame = 0
    // The picture can still be on its way from farther down.
    const moment = between(path.shown, stops[goal - 1], stops[goal])
    for (let k = played; k < count && moment > stops[k + 1] + 0.001; k++) pass(k)
    layOut()
    go(placeAt(moment))
    path.played = undefined
    section.classList.remove('plays')
    draw(middle, 'play')
    update()
  }
  function play() {
    if (frame) return stop()
    const next = stops.findIndex(moment => placeAt(moment) > scrollY + near())
    if (next < 0) return
    goal = next
    const k = Math.min(Math.floor(stops[goal - 1]), count - 1), start = between(path.shown, stops[goal - 1], stops[goal]), begin = performance.now()
    path.played = start
    path.last = Infinity
    section.classList.add('plays')
    draw(middle, 'pause')
    const run = now => {
      // It takes half a second to reach its speed.
      const seconds = Math.max(now - begin, 0) / 1000, passed = seconds < 0.5 ? seconds ** 2 : seconds - 0.25
      path.played = Math.min(start + passed / SECONDS * (1 - beginOf(k)), stops[goal])
      path.wake()
      frame = requestAnimationFrame(run)
      if (path.shown >= stops[goal]) stop()
    }
    frame = requestAnimationFrame(run)
    update()
  }
  add('before', () => {
    stop()
    go(placeAt(stops.findLast(moment => placeAt(moment) < scrollY - near()) ?? 0))
  })
  const middle = add('play', play)
  function update() {
    middle.disabled = !frame && scrollY > placeAt(count) - near()
    // At a stop, the button says that the website goes on from here.
    const waits = !frame && played < count && scrollY > end() - near()
    if (waits && !row.classList.contains('waits')) stopped = performance.now()
    row.classList.toggle('waits', waits)
  }
  // At a stop, one more scroll or swipe down also plays. It has to be a new one, a moment later, because the last of a fast scroll still comes after the page has stopped.
  // The page can't scroll past its end before the transition is played, so more of the same changes nothing. Any other act of the reader ends the play.
  let last = 0, touched
  const scrolls = (down, isNew) => {
    if (!frame) { if (down && isNew && row.classList.contains('waits') && performance.now() - stopped > 400) play() }
    else if (!down || goal <= played + 1) stop()
  }
  const listen = (kind, act) => addEventListener(kind, act, { passive: true, capture: true })
  listen('wheel', event => { if (event.ctrlKey || !event.deltaY) return; scrolls(event.deltaY > 0, event.timeStamp - last > 200); last = event.timeStamp })
  listen('touchstart', event => { touched = event.touches.length === 1 && !row.contains(event.target) ? { y: event.touches[0].clientY, waits: row.classList.contains('waits') } : undefined })
  listen('touchmove', event => {
    const moved = touched && !stage.classList.contains('held') ? touched.y - event.touches[0].clientY : 0
    if (Math.abs(moved) < 24) return
    scrolls(moved > 0, touched.waits)
    touched = undefined
  })
  for (const kind of ['pointerdown', 'keydown']) listen(kind, event => { if (event.pointerType !== 'touch' && !row.contains(event.target)) stop() })
  addEventListener('scroll', update, { passive: true })
  stage.append(row)

  // A line with a dot for each stop, which fills with the moment that the picture shows. A click on a dot leads there. A phone has the button back instead.
  const line = document.createElement('div'), titles = ['The beginning', ...codes.map(code => code.querySelector('h2').textContent.replace(/\s+/g, ' ').trim()), 'The end']
  const dots = stops.map((moment, k) => {
    const dot = document.createElement('button')
    dot.className = 'dot'
    dot.style.left = `${100 * k / (count + 1)}%`
    dot.ariaLabel = dot.title = titles[k]
    dot.addEventListener('click', () => {
      stop()
      if (k > 1) pass(k - 2)
      go(placeAt(moment))
    })
    return dot
  })
  line.className = 'line'
  line.append(...dots)
  row.append(line)
  /** Fill the line up to the moment `shown`, for example 1.5 in the middle between the second and the third plot. */
  function show(shown) {
    const k = between(stops.findLastIndex(moment => moment <= shown), 0, count), share = (shown - stops[k]) / (stops[k + 1] - stops[k])
    line.style.setProperty('--share', (k + share) / (count + 1))
    dots.forEach((dot, k) => dot.classList.toggle('reached', shown > stops[k] - 0.01))
  }
  return { lock, show }
}
