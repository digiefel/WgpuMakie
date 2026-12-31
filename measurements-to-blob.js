// The second presentation: measurements turn into a histogram, curves, a surface, a heatmap, a scatter plot and a blob. All plots and their movements are
// Makie figures and functions in Julia: `measurements-to-heatmap.jl` and `heatmap-to-blob.jl` in `scripts`. This file says which moment shows while the reader
// scrolls, moves the camera, and passes on what they drag, where the pointer is, and which markers they choose.
//
//     moment    0 ─── 1 ─── 2 ─── 3 ─── 4 ─── 5 ─── 6 ─── 7
//     figure    measurements-<moment>         heatmap-to-blob, an animation
import { between, canDraw, directions, drag, drawMoment, fitCanvas, isEarly, look, openViewer, orbit, present, screenOf, showPictures, still, unitOf } from './helpers.js'

const MOMENTS = ['0.0', '1.0', '1.8', '2.0', '2.5', '3.0', '3.33', '3.66', '3.95', '4.0', '4.25', '4.5', '4.75', '5.0'], CHANGE = 5
const BLOB_FORMED = 6.35
const PICTURES = [...['0.0', '1.0', '2.0', '3.0', '4.0', '5.0'].map(moment => `measurements-to-blob/measurements-${moment}`), 'pictures/stills/scatter-plot', 'pictures/stills/blob']
// The markers of a phone or a tablet are fewer and smaller than those of a computer.
const IS_PHONE = matchMedia('(pointer: coarse)').matches, BLOBS = IS_PHONE ? { desktop: 'tablet', phone: 'phone' } : { desktop: 'desktop', phone: 'narrow' }
const SIZE = { desktop: 6.5, tablet: 3.45, phone: 3.45, narrow: 3.45 } // of a marker, in units of the figure
const FIELD = 2 * Math.tan(5 * Math.PI / 180) // the camera sees 10 degrees from the bottom to the top of the figure

// How far something has come that begins at `from` and ends at `to`. It begins and ends at half speed.
const part = (t, from, to) => { const s = between((t - from) / (to - from), 0, 1); return (s + s * s * (3 - 2 * s)) / 2 }
const mix = (a, b, share) => a + (b - a) * share
// All plots of a scene, with those that they consist of.
const plotsIn = ({ plots, children = [] }) => [...plots, ...[...plots, ...children].flatMap(plotsIn)]

export async function show(section, calm) {
  const stage = section.querySelector('.stage'), canvas = stage.querySelector('canvas')
  const showHint = visible => stage.classList.toggle('blob-step', visible)
  if (!canDraw) {
    showPictures(stage, ...PICTURES)
    return present(section, t => {
      showHint(t >= 6.75)
      return false
    })
  }
  const viewer = await openViewer(canvas, calm)
  let screen, figures, cameras, blob, markers, scene, heatmap, axis, top, most, count, size

  async function load() {
    screen = screenOf(canvas)
    const [last, ...first] = await Promise.all([viewer.figure('measurements-to-blob/heatmap-to-blob', BLOBS[screen]), ...MOMENTS.map(moment => viewer.figure(`measurements-to-blob/measurements-${moment}`))])
    if (screen !== screenOf(canvas)) return load()
    figures = first
    cameras = figures.map(figure => orbit(figure.content.find(block => block.type === 'LScene').scene))
    blob = last
    scene = blob.content[0].scene
    ;[heatmap, markers] = scene.plots
    axis = plotsIn(blob.content[1].blockscene).filter(plot => 'seen' in plot)
    // The camera above the heatmap, from which the one of the blob sets out.
    top = { distance: scene.eyeposition[2] - scene.lookat[2], lookat: scene.lookat }
    if (most !== markers.count / 0.4) {
      most = counts.max = markers.count / 0.4
      counts.min = counts.step = most / 100
      count = counts.value = markers.count
      tell()
    }
  }

  // The reader chooses how many markers the scatter plot has and how large they are, and the blob keeps both. The slider of the size goes from one pixel of
  // the screen to sixteen.
  const controls = section.querySelector('.controls'), [counts, sizes] = controls.querySelectorAll('input'), frameTime = controls.querySelector('[data-frame-time]')
  const tell = () => { for (const el of section.querySelectorAll('[data-count]')) el.textContent = count.toLocaleString('en') }
  // A press on a slider is not a drag of the figure.
  for (const name of ['pointerdown', 'touchstart']) controls.addEventListener(name, event => event.stopPropagation(), { passive: true })
  controls.addEventListener('input', () => { count = Math.round(counts.value); size = 2 ** (4 * sizes.value); tell(); stirred = performance.now(); wake() })

  // The reader can turn the plots in space, and these also turn a little by themselves.
  let turn = 0, tilt = 0, sway = 0, before = 0, stirred = -Infinity, moment
  const inSpace = t => between((t - 2.2) / 0.7, 0, 1) * (1 - between((t - 4.1) / 0.6, 0, 1))
  function drawPlots(t) {
    const share = inSpace(t)
    if (share) for (const camera of cameras) camera.to(share * (turn + 0.16 * Math.sin(sway * 0.35)), share * tilt)
    drawMoment(viewer, figures, MOMENTS.map(at => [Number(at)]), t)
  }

  let push = [0, 0, 0], pointer = [9, 9, 9], view
  // The blob moves 60 steps each second. When the reader acts on it and the graphics card keeps up with a faster screen, it moves in steps of half the
  // length, for which its time runs twice as fast. If that is too much for the graphics card, it takes whole steps for the next five seconds.
  // `interval` is the mean time between two finished pictures.
  let isFine = false, time = 0, interval = 16.7, tired = -Infinity
  function chooseStep(now) {
    if (now - stirred > 1000) return (isFine = false)
    if (isFine && interval > 12) { isFine = false; tired = now }
    if (!isFine && interval < 10 && now - tired > 5000) isFine = true
  }
  function drawBlob(t, passed) {
    // Pixels of the screen for each unit of the figure.
    const [width, height] = blob.size, unit = unitOf(canvas, blob)
    // The camera moves at once and comes to rest slowly. At its end, the blob is a little beside the middle of a wide figure, and below that of a tall one.
    const s = between(t - 6, 0, 1), free = s * (2 - s), [aside, down] = width > height ? [0.16, 0.04] : [0, 0.12]
    const angles = [-Math.PI / 2 + free * (turn + 0.12 * sway), mix(Math.PI / 2, 0.95, free) + free * tilt], tall = mix(FIELD * top.distance, Math.max(2.2, 1.9 * height / width), free)
    const { right, up } = directions(...angles), middle = top.lookat.map((v, k) => mix(v, 0, free) + free * tall / 2 * (down * up[k] - aside * width / height * right[k]))
    look(scene, ...angles, tall / FIELD, middle)
    view = { right, up, middle, tall }

    push = Math.hypot(...push) < 1e-4 ? [0, 0, 0] : push.map(v => v * Math.exp(-passed * 8))
    // The markers cover the heatmap, go from there to the places of the scatter plot, and are free from the first bit of scrolling on.
    markers.change({
      markersize: Math.max(size * mix(0.4 / 6.5, 1, part(t, 5, 5.2)), 1) / unit, scattered: part(t, 5.1, 5.95),
      alive: part(t, 6, BLOB_FORMED), step: isFine ? 0.5 : 1, pull: t < 6.02 ? 1 : 0.15 * (1 - part(t, 6.02, BLOB_FORMED)) ** 2, count, pointer, push, right, up,
    })
    heatmap.change({ visible: t < 5.2 })
    for (const plot of axis) plot.change({ seen: 1 - part(t, 6, 6.25) })
    time += isFine ? 2 * passed : passed
    viewer.draw(blob, blob, 0, time)
  }

  function drawAt(t, passed = 0) {
    const started = performance.now(), offered = between((t - 5.6) / 0.35, 0, 1)
    controls.style.opacity = offered
    controls.inert = offered < 0.5
    if (t < CHANGE) return drawPlots(t)
    drawBlob(t, passed)
    showFrameTime(started)
  }
  // The frame time: from the start of the work for a picture until the graphics card has drawn it, without the time that it waits for the picture before.
  // The page shows the mean, twice a second.
  const { queue } = canvas.getContext('webgpu').getConfiguration().device
  let frames = [], told = 0, finished = 0
  async function showFrameTime(started) {
    await queue.onSubmittedWorkDone()
    const now = performance.now(), took = now - Math.max(started, finished)
    // The viewer leaves out a picture while the graphics card is two behind. Then both answers come at once.
    if (took < 0.2) return
    interval += 0.15 * (Math.min(now - finished, 50) - interval)
    finished = now
    frames.push(took)
    if (now - told < 500) return
    frameTime.textContent = `${(frames.reduce((a, b) => a + b) / frames.length).toFixed(1)} ms`
    frames = []
    told = now
  }

  const wake = present(section, (t, now) => {
    showHint(t >= BLOB_FORMED)
    if (!figures || !stage.classList.contains('ready')) return false
    if (screen !== screenOf(canvas)) load().then(wake)
    const resized = fitCanvas(canvas), held = stage.classList.contains('held'), sways = !still && !held && ((t > 2.2 && t < 4.6) || t > 6)
    // By itself the blob gets 60 pictures each second. While the reader acts on it, and for a second after that, it gets all that the screen shows.
    if (sways && !resized && t === moment && now - stirred > (t < CHANGE ? 200 : 1000) && isEarly(now, before, t < CHANGE ? undefined : 60)) return true
    const passed = Math.min((now - before) / 1000, 0.1)
    if (sways) sway += passed
    before = now
    if (t !== moment) stirred = now
    moment = t
    chooseStep(now)
    drawAt(t, passed)
    // The blob goes on for two minutes after the last touch. The markers need a moment to follow a choice of the reader.
    return (sways && (t < CHANGE || now - stirred < 120000)) || now - stirred < 200
  })

  drag(stage, (dx, dy) => { turn -= dx * 0.006; tilt = between(tilt + dy * 0.006, -0.5, 0.9); stirred = performance.now(); wake() }, () => wake())
  // The pointer pushes the blob: where it is in the plane through the middle of the blob, and how far it goes in a refresh.
  let last
  stage.addEventListener('pointermove', event => {
    stirred = performance.now()
    if (!view || stage.classList.contains('held')) return (last = undefined)
    const { width, height, left, top } = canvas.getBoundingClientRect(), unit = view.tall / blob.size[1] / unitOf(canvas, blob) * canvas.width / width
    const x = (event.clientX - left - width / 2) * unit, y = (top + height / 2 - event.clientY) * unit, place = view.middle.map((v, k) => v + view.right[k] * x + view.up[k] * y)
    if (last && stirred - last.at < 100) {
      const refreshes = Math.max((stirred - last.at) / 16.7, 0.5), way = place.map((v, k) => (v - last.place[k]) / refreshes), most = Math.min(1, 0.035 / (Math.hypot(...way) || 1))
      push = way.map(v => v * most)
    }
    pointer = place
    last = { place, at: stirred }
    wake()
  })
  addEventListener('scroll', () => { stirred = performance.now() }, { passive: true })

  fitCanvas(canvas)
  await load()
  // The shaders of all plots now, so that the first scroll finds them.
  await viewer.compile(...figures)
  await viewer.compile(blob)
  size ??= Math.max(SIZE[BLOBS[screen]] * unitOf(canvas, blob), 1)
  sizes.value = Math.log2(size) / 4
  stage.classList.add('ready')
  wake()
}
