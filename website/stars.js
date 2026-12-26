// The first section: 108,000 stars in four plots. The figures and the way of each star, from the first moment on, are in `scripts/stars.jl`. This file
// says when each figure is there, and gives the stars in space the time and the angles to which the reader has dragged them.
import { atOnce, between, canDraw, drag, drawMoment, fitCanvas, isEarly, openViewer, orbit, present, screenOf, showPictures, smooth, still } from './helpers.js'
import { beginLoading, compile, STARS, WAVE } from './loading.js'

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

export async function stars(section) {
  const stage = section.querySelector('.stage'), canvas = stage.querySelector('canvas')
  if (!canDraw) { showPictures(stage, ...PLOTS.map(name => `stars/${name}`)); return present(section, () => false) }
  const viewer = await openViewer(canvas), line = stage.querySelector('.live'), count = line.querySelector('output'), cards = stage.querySelectorAll('.card')
  line.hidden = false
  // The time of the stars in space.
  let seconds = still ? 60 : 0
  let screen, figures, start, way, points, turn = 0, tilt = 0, before, last, isReady = false

  async function load() {
    screen = screenOf(canvas)
    const loaded = await Promise.all(NAMES.map(name => viewer.figure(`stars/${name}`))), scenes = loaded.map(figure => figure.content.at(-1).scene)
    if (screen !== screenOf(canvas)) return load()
    start = orbit(scenes[0]).start
    way = scenes[1].plots[0]
    way.change({ streams: STARS, wave: WAVE })
    points = await Promise.all(PLOTS.map(async name => (await scenes[NAMES.indexOf(name)].plots[0].positions).length / 3))
    figures = loaded
    last = undefined
  }
  // The count appears with the map, because the stars in space go beyond the window. Between two plots it runs from the number of the one to that of the
  // other, and moves from under the code of the one to under that of the other.
  function showCount(t) {
    const plot = Math.floor(t), from = points[plot], to = points[Math.ceil(t)]
    const share = smooth(t - plot), [above, below] = [Math.max(plot, 1), Math.max(Math.ceil(t), 1)].map(k => cards[k].offsetHeight / 2)
    count.textContent = Math.round(from + (to - from) * share).toLocaleString('en')
    line.style.translate = `0 ${above + (below - above) * share}px`
    line.style.opacity = between((t - 0.63) / 0.25, 0, 1)
  }
  const wake = present(section, (t, now) => {
    if (!figures) return false
    if (screen !== screenOf(canvas)) load().then(wake)
    // The time runs until the stars are a map, and after the opening it stands still while the reader drags them.
    const isNew = fitCanvas(canvas) || t !== last, opens = seconds < STARS + WAVE + 1
    const runs = isReady && !still && (opens || (t < 0.8 && !stage.classList.contains('held')))
    if (runs && !opens && !isNew && isEarly(now, before)) return true
    if (runs) seconds += (now - (before ?? now)) / 1000
    before = now
    last = t
    if (t < 1) way.change({ seconds, turn, tilt })
    showCount(t)
    // At the moment 0 the viewer would show the first figure without the function that has the stream and the wave.
    return drawMoment(viewer, figures, Object.values(STEPS), Math.max(t, 0.0001)) || runs
  })
  drag(stage, (dx, dy) => {
    turn -= dx * 0.005
    tilt = between(start.tilt + tilt + dy * 0.005, -1.4, 1.4) - start.tilt
    last = undefined
    wake()
  }, () => wake())

  fitCanvas(canvas)
  await load()
  await viewer.compile(figures[0], figures[1])
  isReady = true
  stage.classList.add('ready')
  beginLoading()
  wake()
  await compile(viewer, section, ...figures.slice(1))
}
