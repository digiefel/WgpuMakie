// The first section: 108,000 stars in four plots. The figures and the way of each star from one to the next are in `scripts/stars.jl`. This file says when
// each figure is there, and turns the stars in space, by themselves and as the reader drags them.
import { atOnce, between, canDraw, drag, drawMoment, fitCanvas, isEarly, openViewer, orbit, present, screenOf, showPictures, smooth, still } from './helpers.js'
import { beginLoading, compile, loaded, STARS } from './loading.js'

// The moment of each figure, and how the picture gets to it. The four plots of the page are at 0, 1, 2 and 3.
const STEPS = {
  'in-space': [0],
  'of-the-map': [0.72, atOnce],
  'map': [1, smooth],
  'leave-the-map': [1.2, smooth],
  'all-of-the-diagram': [1.65, smooth],
  'of-the-diagram': [1.65],
  'diagram': [2, smooth],
  'histograms': [3, smooth],
}
const NAMES = Object.keys(STEPS), PLOTS = ['in-space', 'map', 'diagram', 'histograms']
const SPEED = 0.05 // how fast the stars turn, in radians per second

/**
 * Stream the stars into a plot, from the farthest to those near the Sun. Returns a function that shows those which are there at `share`, from 0 to 1.
 *
 * They come while the website loads. Safari shows no new frame while it compiles a shader, so anything that moves would stop again and again. Stars that
 * appear at their places hide this better.
 */
async function stream(plot) {
  // Red, green, blue and alpha of each star, and its place around the Sun.
  const colors = await plot.color, places = await plot.positions, now = colors.slice(), many = colors.length / 4
  const distances = Float32Array.from({ length: many }, (_, i) => Math.hypot(...places.subarray(3 * i, 3 * i + 3)))
  // When each star begins to show. The random part blurs the edge of the stars that are there.
  const begins = new Float32Array(many)
  Uint32Array.from(begins.keys()).sort((a, b) => distances[b] - distances[a]).forEach((i, before) => { begins[i] = 0.88 * before / many + 0.12 * Math.random() })
  return share => {
    const front = 0.05 + 1.05 * share ** 1.3 // slower at first
    for (let i = 0; i < many; i++) now[4 * i + 3] = colors[4 * i + 3] * between((front - begins[i]) / 0.1, 0, 1)
    plot.change({ color: now })
  }
}

export async function stars(section) {
  const stage = section.querySelector('.stage'), canvas = stage.querySelector('canvas')
  if (!canDraw) { showPictures(stage, ...PLOTS.map(name => `stars/${name}`)); return present(section, () => false) }
  const viewer = await openViewer(canvas), line = stage.querySelector('.live'), count = line.querySelector('output')
  line.hidden = false
  let screen, figures, camera, way, points, turn = 0, tilt = 0, before = 0, last, show, begin, share = still ? 1 : 0, isCompiled = false

  async function load() {
    screen = screenOf(canvas)
    const loaded = await Promise.all(NAMES.map(name => viewer.figure(`stars/${name}`))), scenes = loaded.map(figure => figure.content.at(-1).scene)
    if (screen !== screenOf(canvas)) return load()
    camera = orbit(scenes[0])
    way = scenes[1].plots[0]
    // A window of another size gets all stars at once.
    if (share < 1 && figures) show(share = 1)
    if (share < 1) show = await stream(scenes[0].plots[0])
    points = await Promise.all(PLOTS.map(async name => (await scenes[NAMES.indexOf(name)].plots[0].positions).length / 3))
    figures = loaded
    last = undefined
  }
  // The count appears with the map, because the stars in space go beyond the window. Between two plots it runs from the number of the one to that of the other.
  function showCount(t) {
    const plot = Math.floor(t), from = points[plot], to = points[Math.ceil(t)]
    count.textContent = Math.round(from + (to - from) * smooth(t - plot)).toLocaleString('en')
    line.style.opacity = between((t - 0.63) / 0.25, 0, 1)
  }
  const wake = present(section, (t, now) => {
    if (!figures) return false
    if (screen !== screenOf(canvas)) load().then(wake)
    // The stars turn until they are a map. They begin when the website has loaded and the shaders of the section are compiled.
    const isNew = fitCanvas(canvas) || t !== last, streams = share < 1, turns = isCompiled && !streams && t < 0.8 && !still && !stage.classList.contains('held')
    if ((turns || streams) && !isNew && isEarly(now, before)) return true
    if (turns) turn += SPEED * Math.min((now - before) / 1000, 0.1)
    if (streams) show(share = Math.min(1, (now - (begin ??= now)) / 1000 / STARS))
    before = now
    last = t
    // The stars set out from where the reader has turned them.
    if (t < 1) { camera.to(turn, tilt); way.change({ turn, tilt }) }
    showCount(t)
    return drawMoment(viewer, figures, Object.values(STEPS), t) || turns || streams
  })
  drag(stage, (dx, dy) => {
    turn -= dx * 0.005
    tilt = between(camera.start.tilt + tilt + dy * 0.005, -1.4, 1.4) - camera.start.tilt
    last = undefined
    wake()
  }, () => wake())

  fitCanvas(canvas)
  await load()
  await viewer.compile(figures[0])
  stage.classList.add('ready')
  beginLoading()
  wake()
  await compile(viewer, section, ...figures)
  await loaded // until then, the browser compiles the shaders of the other sections
  isCompiled = true
  wake()
}
