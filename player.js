// The controls of a section with code: play, and a line with a dot for each stop. A phone has a button back in place of the line, and an arrow forward on the one that plays.
// The page ends at the first stop until the reader starts the first transition or skips the intro.
import { beginOf, between, still, way } from './helpers.js'

const SECONDS = 3
const CONTINUE_DISTANCE = 120 // CSS pixels scrolled against the first stop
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
 * On a fresh visit, `lock()` limits scrolling to the first stop. Playing past it or following a section link releases the limit.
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

  let locked = false
  const end = () => placeAt(stops[1])
  function layOut() {
    root.classList.toggle('stops', locked)
    main.style.height = locked ? `${end() + innerHeight}px` : ''
    path.last = locked ? stops[1] : Infinity
    update()
  }
  function unlock() {
    if (!locked) return false
    locked = false
    layOut()
    return true
  }
  const hasDestination = hash => Boolean(document.getElementById(hash.slice(1)))
  function lock() {
    if (still || hasDestination(location.hash) || scrollY > end() + near()) return
    locked = true
    layOut()
    addEventListener('resize', layOut)
    // Links and keyboard focus can lead below the first stop.
    addEventListener('click', event => {
      const link = event.target.closest?.('a[href^="#"]')
      if (link && hasDestination(link.hash)) unlock()
    }, { capture: true })
    addEventListener('hashchange', () => { if (hasDestination(location.hash)) unlock() })
    addEventListener('focusin', event => { if (!section.contains(event.target)) unlock() })
  }

  // Play moves the picture itself, and the page follows when it ends. If it moved the page, a scroll that still comes to rest would pull both back.
  // `goal` is the number of the stop where it ends.
  let frame = 0, goal = 0, travel = 0
  const stop = () => {
    if (!frame) return
    cancelAnimationFrame(frame)
    frame = 0
    // The picture can still be on its way from farther down.
    const moment = between(path.shown, stops[goal - 1], stops[goal])
    if (moment > stops[1] + 0.001 && unlock()) history.replaceState(history.state, '', `#${codes[0].dataset.id}`)
    path.last = locked ? stops[1] : Infinity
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
    const waits = !frame && locked && scrollY > end() - near()
    if (!waits || !row.classList.contains('waits')) travel = 0
    row.classList.toggle('waits', waits)
  }
  // Trackpad momentum can outlast finger contact. Count travel at the stop instead of waiting for a gap in wheel events.
  let touched
  const scrolls = (distance, atStop) => {
    if (frame) {
      if (distance < 0 || !locked || goal <= 1) stop()
    } else if (atStop) {
      travel = Math.max(0, travel + distance)
      if (travel >= CONTINUE_DISTANCE) play()
    }
  }
  const listen = (kind, act) => addEventListener(kind, act, { passive: true, capture: true })
  listen('wheel', event => {
    if (event.ctrlKey || !event.deltaY) return
    const unit = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? innerHeight : 1
    scrolls(event.deltaY * unit, row.classList.contains('waits'))
  })
  listen('touchstart', event => {
    touched = event.touches.length === 1 && !row.contains(event.target) ? { y: event.touches[0].clientY, waits: row.classList.contains('waits') } : undefined
  })
  listen('touchmove', event => {
    if (!touched || event.touches.length !== 1 || stage.classList.contains('held')) return
    const y = event.touches[0].clientY, distance = touched.y - y
    if (Math.abs(distance) < 24 && !touched.waits) return
    touched.y = y
    scrolls(distance, touched.waits && row.classList.contains('waits'))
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
      if (k > 1) unlock()
      go(placeAt(moment))
    })
    return dot
  })
  line.className = 'line'
  line.append(...dots)
  const skip = document.createElement('a')
  skip.className = 'skip-intro'
  skip.href = '#line'
  skip.textContent = 'Skip intro'
  skip.addEventListener('click', stop)
  row.append(line, skip)
  /** Fill the line up to the moment `shown`, for example 1.5 in the middle between the second and the third plot. */
  function show(shown) {
    const k = between(stops.findLastIndex(moment => moment <= shown), 0, count), share = (shown - stops[k]) / (stops[k + 1] - stops[k])
    line.style.setProperty('--share', (k + share) / (count + 1))
    dots.forEach((dot, k) => dot.classList.toggle('reached', shown > stops[k] - 0.01))
  }
  return { lock, show }
}
