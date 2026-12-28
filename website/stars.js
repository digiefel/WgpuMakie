// The first section: 108,000 stars in four plots. The figures and the way of each star, from the first moment on, are in `scripts/stars.jl`. This file
// says when each figure is there, and gives the stars in space the time and the angles to which the reader has dragged them.
import { atOnce, beginOf, between, canDraw, compileCalmly, drag, drawMoment, fitCanvas, isEarly, openViewer, orbit, present, screenOf, showPictures, smooth, still } from './helpers.js'
import { beginLoading, STARS, WAVE } from './loading.js'
import { changeNumber } from './numbers.js'
import { addPlayer } from './player.js'

// On the way to the map, the stars first gather on a sphere, and rest there. Then the sphere opens. See `unroll` in `scripts/stars.jl`.
const SPHERE = 0.35
const gatherAndOpen = share => share < SPHERE ? atOnce(share / SPHERE) / 3 : (1 + 2 * smooth((share - SPHERE) / (1 - SPHERE))) / 3

// The moment of each figure, and how the picture gets to it. The four plots of the page are at 0, 1, 2 and 3.
const STEPS = {
  'in-space': [0],
  'of-the-map': [0.72, gatherAndOpen],
  'map': [1, smooth],
  'leave-the-map': [1.2, smooth],
  'all-of-the-diagram': [1.65, smooth],
  'of-the-diagram': [1.65],
  'diagram': [2, smooth],
  'room-for-histograms': [2.35, smooth],
  'histograms': [3],
}
const NAMES = Object.keys(STEPS), PLOTS = ['in-space', 'map', 'diagram', 'histograms']

// The page scrolls into a transition up to this share of it, and goes on when the reader has played it: when the stars form a sphere, before it opens, and
// in the other two when the text beside the finished plot has changed to that of the transition.
const PEAKS = [0.72 * SPHERE, 0, 0]

// The stars stand still while a text gives way to the next one.
function momentOf(scrolled) {
  const plot = Math.floor(scrolled)
  return plot + between((scrolled - plot - beginOf(plot)) / (1 - beginOf(plot)), 0, 1)
}
/** All plots of a figure that take the parameter `name`. */
function plotsWith(figure, name) {
  const inside = plot => [plot, ...plot.plots.flatMap(inside)]
  return figure.content.flatMap(({ scene }) => scene?.plots ?? []).flatMap(inside).filter(plot => name in plot)
}

export async function stars(section, calm) {
  const stage = section.querySelector('.stage'), canvas = stage.querySelector('canvas')
  if (!canDraw) { showPictures(stage, ...PLOTS.map(name => `stars/${name}`)); return present(section, () => false) }
  const viewer = await openViewer(canvas)
  // The time of the stars in space.
  let seconds = still ? 60 : 0
  let screen, figures, start, way, turn = 0, tilt = 0, before, last, isReady = false

  // The numbers in the code that the reader has changed. The figures take them as parameters.
  const numbers = {}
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
    // A phone has a smaller sphere, for example.
    for (const field of section.querySelectorAll('.number')) {
      const [plot] = field.name in numbers ? [] : figures.flatMap(figure => plotsWith(figure, field.name)), value = Number(plot?.[field.name])
      if (Math.abs(value - field.value) > 1e-6) field.value = value
    }
    last = undefined
  }
  const wake = present(section, (scrolled, now) => {
    if (!figures) return false
    const t = momentOf(scrolled)
    if (screen !== screenOf(canvas)) load().then(wake)
    // The time runs until the stars are a map, and after the opening it stands still while the reader drags them.
    const isNew = fitCanvas(canvas) || t !== last, opens = seconds < STARS + WAVE + 1
    const runs = isReady && !still && (opens || (t < 0.8 && !stage.classList.contains('held')))
    if (runs && !opens && !isNew && isEarly(now, before)) return true
    if (runs) seconds += (now - (before ?? now)) / 1000
    before = now
    last = t
    player.show(scrolled)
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
  const player = addPlayer(section, PEAKS)
  for (const field of section.querySelectorAll('.number')) changeNumber(field, value => {
    numbers[field.name] = value
    give(field.name)
    last = undefined
    wake()
  })

  fitCanvas(canvas)
  await load()
  // All shaders until the map while the window is still black, so that no star stops later. The others while the reader looks at the map.
  const map = NAMES.indexOf('map')
  await viewer.compile(...figures.slice(0, map + 1))
  isReady = true
  stage.classList.add('ready')
  player.lock()
  beginLoading()
  wake()
  await compileCalmly(viewer, calm, ...figures.slice(map))
  wake.canRest()
}
