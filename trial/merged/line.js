// The second section: one line of ten million points, which `scripts/line.jl` makes. The graphics card computes them with a function in Julia. This file moves
// the camera and draws the axis: it calculates the ticks anew for each view.
import { between, canDraw, drag, fitCanvas, loop, openViewer, screenOf, showPart, showPictures, still, unitOf, way } from './helpers.js'

const LAST = 36 // how many points show at the end
const ROOM = 3 // the points get markers when each has more pixels than this

export async function line(section, calm) {
  const stage = section.querySelector('.stage'), [canvas, scale] = stage.querySelectorAll('canvas'), title = stage.querySelector('.title'), count = title.querySelector('output')
  if (!canDraw) return section.classList.add('one'), showPictures(stage, 'random-walk/line')
  const momentOf = way(section), steps = Number(section.dataset.steps), viewer = await openViewer(canvas, calm)

  let screen, figure, data, plot, markers, many, middle
  async function load() {
    screen = screenOf(canvas)
    figure = await viewer.figure('random-walk/line')
    data = figure.content[0].scene
    ;[plot, markers] = data.plots[0].plots
    many = plot.many // the number of points
    // The zoom ends at this point. The points of the figure count from there, where their numbers are most precise.
    middle = Math.floor(many / 25) * 14
  }

  // The lowest and the highest y of the line between two values of x. WgpuMakie finds them on the graphics card, where the points are, so the answer comes a
  // picture or two later. Until then the range stays as it was, and only one question waits at a time.
  let range = [-1, 1], asked = [], isAsking = false, answer
  async function follow(left, right) {
    if (isAsking || (asked[0] === left && asked[1] === right)) return
    isAsking = true
    asked = [left, right]
    range = await plot.dataLimits(left, right) ?? range
    isAsking = false
    wake()
  }

  let shown = 0, pan = 0, early = steps - 1
  const wake = loop(stage, (now, seconds) => {
    if (!figure) return false // the reader is here before the figure
    if (screen !== screenOf(canvas)) load().then(wake)
    fitCanvas(canvas)
    const goal = early ?? momentOf()
    shown += (goal - shown) * (still || early !== undefined ? 1 : 1 - Math.exp(-seconds * 10))
    if (Math.abs(goal - shown) < 0.001) shown = goal

    // The zoom: scrolling by the same length always makes the view the same number of times smaller.
    const across = many * (LAST / many) ** (shown / (steps - 1)), half = across / 2
    const middleOfAll = (0.5 * many - middle) * between((across / many - 0.5) * 2, 0, 1) ** 2
    // A drag moves along the line, and the height follows it. The step in the middle of the zoom stays at the place on the screen to which the reader has dragged it.
    pan = between(pan, (half - middle - middleOfAll) / across, (many - 1 - middle - middleOfAll - half) / across)
    const x = middleOfAll + pan * across, [low, high] = range
    // The line fills the window between the title and the numbers of the axis.
    const width = canvas.clientWidth, height = canvas.clientHeight, top = title.offsetTop + title.offsetHeight + 16
    const above = Math.max(height < width ? 0.2 : 0.17, (top + 12) / height), below = 0.17, tall = (high - low) / (1 - above - below)
    showPart(canvas, figure, data, [x - half, x + half, low - below * tall, high + above * tall])
    // The points themselves show when there is room for them.
    const size = between((width / across - ROOM) / 1.6, 0, 8), ratio = canvas.width / width
    markers.change({ visible: size > 0 && !location.search.includes('plain'), markersize: size * ratio / unitOf(canvas, figure) })
    viewer.draw(figure)

    const from = Math.max(0, Math.floor(x - half) + middle), to = Math.min(many - 1, Math.ceil(x + half) + middle)
    count.textContent = Math.max(0, to - from + 1).toLocaleString('en')
    drawAxis(x - half + middle, across, top)
    answer = follow(x - half, x + half)
    return goal !== shown
  })

  // The axis: a number and a line at each tick. The distance between two ticks is the smallest of 1, 2, 5, 10, 20, … that leaves room for the numbers.
  const pen = scale.getContext('2d'), style = getComputedStyle(stage)
  // A canvas without pixels takes no memory. The next frame of the line gives it its size back.
  new IntersectionObserver(([entry]) => { if (!entry.isIntersecting) scale.width = 0 }, { rootMargin: '50%' }).observe(stage)
  function drawAxis(left, across, top) {
    const width = canvas.clientWidth, height = canvas.clientHeight, ratio = canvas.width / width
    if (scale.width !== canvas.width || scale.height !== canvas.height) Object.assign(scale, { width: canvas.width, height: canvas.height })
    pen.setTransform(ratio, 0, 0, ratio, 0, 0)
    pen.clearRect(0, 0, width, height)
    pen.font = `${width < 700 ? 11 : 13}px ${style.fontFamily}`
    pen.textAlign = 'center'
    const least = across * (width < 700 ? 90 : 170) / width, ten = 10 ** Math.floor(Math.log10(least)), step = Math.max(1, ten * [1, 2, 5, 10].find(k => k * ten >= least))
    for (let tick = Math.max(0, Math.ceil(left / step)) * step; tick <= Math.min(many, left + across); tick += step) {
      const at = (tick - left) / across * width
      if (at < 30 || at > width - 30) continue // no room for the whole number
      pen.fillStyle = style.getPropertyValue('--line')
      pen.fillRect(Math.round(at), top, 1, height - 40 - top)
      pen.fillStyle = style.getPropertyValue('--dim')
      pen.fillText(tick.toLocaleString('en'), at, height - 20)
    }
  }
  drag(stage, dx => { pan -= dx / canvas.clientWidth; wake() })
  addEventListener('scroll', wake, { passive: true })
  await load()
  await document.fonts.load(`13px ${style.fontFamily}`).catch(() => {}) // a canvas doesn't wait for its font
  // The end of the zoom, the moment when the markers appear and the start of the zoom once, before anyone sees them, because each needs shaders of its own.
  // The start comes last, with its own vertical range.
  const momentWith = points => (steps - 1) * Math.log(points / many) / Math.log(LAST / many)
  const drawOnce = async () => { wake.once(); await viewer.compile(figure); await answer; wake.once() }
  for (early of [steps - 1, momentWith(canvas.clientWidth / (ROOM + 0.1)), undefined]) {
    shown = early ?? momentOf()
    await drawOnce()
  }
  stage.classList.add('ready')
  wake()
}
