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
// Where the way to each plot stands still while the reader drags one of its numbers: where the number changes most.
const HELD = [0, 0.25, 1.4, 2.6]
const NAMES = Object.keys(STEPS), PLOTS = ['in-space', 'map', 'diagram', 'histograms']

/** All plots of a figure that take the parameter `name`. */
function plotsWith(figure, name) {
  const inside = plot => [plot, ...plot.plots.flatMap(inside)]
  return figure.content.flatMap(({ scene }) => scene?.plots ?? []).flatMap(inside).filter(plot => name in plot)
}

/**
 * Plays the transition to one of the plots again, after the reader has changed a number of its code. `moment(t, passed)` gives the moment to draw, where `t`
 * is that of the scroll and `passed` the seconds since the last frame.
 *
 *     the reader    drags the number          lets go                                          scrolls
 *     moment        in the middle of the way  back to the plot before, then to the plot again  that of the scroll
 */
function replay() {
  let plot, at, phase, seconds
  return {
    begin(k, isHeld, duration) {
      if (still) return
      if (plot !== k) at = k
      plot = k
      phase = isHeld ? 'held' : 'back'
      seconds = duration
    },
    get isOn() { return plot !== undefined },
    moment(t, passed) {
      if (plot === undefined) return t
      if (Math.abs(t - plot) > 0.05) phase = 'left'
      const near = goal => { at += (goal - at) * (1 - Math.exp(-passed / 0.12)) }
      if (phase === 'held') near(HELD[plot])
      if (phase === 'back') { at = Math.max(at - 3 * passed, plot - 1); if (at === plot - 1) phase = 'forth' }
      else if (phase === 'forth') { at += passed / seconds; if (at >= plot) plot = undefined }
      if (phase === 'left') { near(t); if (Math.abs(at - t) < 0.01) plot = undefined }
      return plot === undefined ? t : at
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
  const numbers = {}, again = replay()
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
    const isPlaying = again.isOn, t = again.moment(scrolled, before ? between((now - before) / 1000, 0, 0.1) : 0)
    if (screen !== screenOf(canvas)) load().then(wake)
    // The time runs until the stars are a map, and after the opening it stands still while the reader drags them.
    const isNew = fitCanvas(canvas) || t !== last, opens = seconds < STARS + WAVE + 1
    const runs = isPlaying || isReady && !still && (opens || (t < 0.8 && !stage.classList.contains('held')))
    if (runs && !opens && !isNew && isEarly(now, before)) return true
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
      if (!again.isOn) before = undefined
      again.begin(k, isHeld, field.name === 'duration' ? value : 2)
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
