// The first section: 108,000 stars in four plots. The figures and the way of each star, from the first moment on, are in `scripts/stars.jl`. This file
// says when each figure is there, and gives the stars in space the time and the angles to which the reader has dragged them.
import { atOnce, between, canDraw, drag, drawMoment, fitCanvas, isEarly, openViewer, orbit, present, screenOf, showPictures, smooth, still } from './helpers.js'
import { beginLoading, compile, STARS, WAVE } from './loading.js'
import { changeNumber } from './numbers.js'

// The moment of each figure, and how the picture gets to it. The four plots of the page are at 0, 1, 2 and 3.
const STEPS = {
  'in-space': [0],
  'of-the-map': [0.72, atOnce],
  'map': [1, smooth],
  'leave-the-map': [1.2, smooth],
  'all-of-the-diagram': [1.65, smooth],
  'of-the-diagram': [1.65],
  'diagram': [2, smooth],
  'room-for-histograms': [2.35, smooth],
  'histograms': [3],
}
const NAMES = Object.keys(STEPS), PLOTS = ['in-space', 'map', 'diagram', 'histograms']

/** All plots of a figure that take the parameter `name`. */
function plotsWith(figure, name) {
  const inside = plot => [plot, ...plot.plots.flatMap(inside)]
  return figure.content.flatMap(({ scene }) => scene?.plots ?? []).flatMap(inside).filter(plot => name in plot)
}

/**
 * Which moment to draw. It is that of the scroll, with two exceptions.
 *
 * The scroll only starts the transition from the map to the diagram, or back. It then takes the `duration` in the code beside the map:
 *
 *     scroll    1.00   1.04          1.96   2.00
 *               map    starts        starts diagram
 *                      forward ──▶   ◀── backward
 *
 * When the reader changes a number, they see the transition that comes next, and then the plot again:
 *
 *     the reader    drags the number          lets go
 *     moment        in the middle of the way  back to the plot, forward to the next one, a rest, and back
 */
function pace() {
  const MAP = 1, DIAGRAM = 2
  let at, target, last = MAP, isLate = false, shown, duration = 2
  const step = (goal, by) => { at = goal > at ? Math.min(at + by, goal) : Math.max(at - by, goal) }
  const near = (goal, passed) => { at += (goal - at) * (1 - Math.exp(-passed / 0.12)) }

  function preview(passed) {
    const { plot, seconds } = shown
    if (shown.phase === 'held') near(plot + 0.6, passed)
    else if (shown.phase === 'back') { step(plot, 3 * passed); if (at === plot) shown.phase = 'forward' }
    else if (shown.phase === 'forward') { step(plot + 1, passed / seconds); if (at === plot + 1) shown.phase = 'rest' }
    else if ((shown.rest -= passed) < 0) { step(plot, 1.5 * passed); if (at === plot) shown = undefined }
  }
  return {
    set duration(seconds) { duration = seconds },
    /** Show the transition from `plot` to the next one, in so many seconds. */
    show(plot, isHeld, seconds = 2) { if (!still) shown = { plot, seconds, phase: isHeld ? 'held' : 'back', rest: 0.8 } },
    get isMoving() { return !!shown || at !== target },
    /** The moment to draw when that of the scroll is `scrolled`, `passed` seconds after the last one. */
    moment(scrolled, passed) {
      if (still) return at = target = scrolled
      if (shown && Math.abs(scrolled - shown.plot) > 0.04) { shown = undefined; isLate = true }
      if (shown) { preview(passed); return at }
      const isBetween = scrolled >= MAP && scrolled <= DIAGRAM
      if (scrolled <= MAP + 0.04) last = MAP
      if (scrolled >= DIAGRAM - 0.04) last = DIAGRAM
      if (!isBetween) target = scrolled
      else if (scrolled <= MAP + 0.04 || scrolled >= DIAGRAM - 0.04) target = last
      else target = MAP + DIAGRAM - last
      at ??= target
      if (isBetween && at >= MAP && at <= DIAGRAM) { step(target, passed / duration); isLate = at !== target }
      // The reader has scrolled on before a transition was over.
      else if (isLate && Math.abs(target - at) > 0.02) near(target, passed)
      else { at = target; isLate = false }
      return at
    },
  }
}

export async function stars(section) {
  const stage = section.querySelector('.stage'), canvas = stage.querySelector('canvas')
  if (!canDraw) { showPictures(stage, ...PLOTS.map(name => `stars/${name}`)); return present(section, () => false) }
  const viewer = await openViewer(canvas)
  // The time of the stars in space.
  let seconds = still ? 60 : 0
  let screen, figures, start, way, turn = 0, tilt = 0, before, last, isReady = false

  // The numbers that the reader has changed. The figures take them as parameters, except for the duration.
  const numbers = {}, clock = pace()
  const give = name => { for (const figure of figures ?? []) for (const plot of plotsWith(figure, name)) plot.change({ [name]: numbers[name] }) }

  async function load() {
    screen = screenOf(canvas)
    const loaded = await Promise.all(NAMES.map(name => viewer.figure(`stars/${name}`))), scenes = loaded.map(figure => figure.content.at(-1).scene)
    if (screen !== screenOf(canvas)) return load()
    start = orbit(scenes[0]).start
    way = scenes[1].plots[0]
    way.change({ streams: STARS, wave: WAVE })
    figures = loaded
    for (const name of Object.keys(numbers)) give(name)
    last = undefined
  }
  const wake = present(section, (scrolled, now) => {
    if (!figures) return false
    const t = clock.moment(scrolled, before ? between((now - before) / 1000, 0, 0.1) : 0), isPlaying = clock.isMoving
    if (screen !== screenOf(canvas)) load().then(wake)
    // The time runs until the stars are a map, and after the opening it stands still while the reader drags them.
    const isNew = fitCanvas(canvas) || t !== last, opens = seconds < STARS + WAVE + 1
    const runs = isPlaying || isReady && !still && (opens || (t < 0.8 && !stage.classList.contains('held')))
    if (runs && !isPlaying && !opens && !isNew && isEarly(now, before)) return true
    if (runs && !still) seconds += (now - (before ?? now)) / 1000
    before = now
    last = t
    if (t < 1) way.change({ seconds, turn, tilt })
    // At the moment 0 the viewer would show the first figure without the function that has the stream and the wave.
    return drawMoment(viewer, figures, Object.values(STEPS), Math.max(t, 0.0001)) || runs
  })
  drag(stage, (dx, dy) => {
    turn -= dx * 0.005
    tilt = between(start.tilt + tilt + dy * 0.005, -1.4, 1.4) - start.tilt
    last = undefined
    wake()
  }, () => wake())
  stage.querySelectorAll('.card').forEach((card, k) => {
    for (const field of card.querySelectorAll('.number')) changeNumber(field, (value, isHeld) => {
      numbers[field.name] = value
      give(field.name)
      if (!clock.isMoving) before = undefined
      if (field.name === 'duration') clock.duration = value
      // The duration only shows once the transition plays.
      if (field.name !== 'duration') clock.show(k, isHeld)
      else if (!isHeld) clock.show(k, false, value)
      last = undefined
      wake()
    })
  })

  fitCanvas(canvas)
  await load()
  await viewer.compile(figures[0], figures[1])
  isReady = true
  stage.classList.add('ready')
  beginLoading()
  wake()
  await compile(viewer, section, ...figures.slice(1))
}
