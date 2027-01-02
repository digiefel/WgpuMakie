// A film of Makie figures: `figures.jl` saves one figure for each step, and the viewer of WgpuMakie draws the moments between two steps.
import { between, download, open, smooth } from '../../helpers.js'

const EASES = { smooth: t => (smooth(smooth(t)) + smooth(t)) / 2, linear: t => t }
const nextFrame = () => new Promise(requestAnimationFrame)

/**
 * Open the film in the folder `folder`. `slides` has the title of each slide and when it begins and ends, and `draw(time)` draws the moment `time` in seconds.
 * The film plays as soon as its first slide is there, and the other slides load meanwhile: `isReady(slide)` says whether a slide can be drawn, and lets it load
 * next if not. `loadFrom(slide, isStill, ready)` loads all slides, beginning with this one, and calls `ready` after each.
 *
 * In Safari, nothing on the screen moves while a shader compiles. So the film reads a figure and compiles its shaders only when `isStill()` says that the
 * picture stands still, and `canMove` says whether the next movement has to wait for that.
 */
export async function openFilm(folder, canvas) {
  const slides = await (await fetch(`${folder}/slides.json`)).json(), moments = []
  // Each beat of a slide is a movement: it goes through the steps of its `path` for `seconds`, and then the picture stands still until `to`.
  let now = 0, last = 1
  for (const slide of slides) {
    slide.from = now
    // The first movement of a slide begins with the last step of the slide before.
    slide.steps = [last]
    for (const { steps, seconds, hold, ease } of slide.beats) {
      moments.push({ path: [last, ...steps], from: now, seconds, ease: EASES[ease], to: (now += seconds + hold) })
      last = steps.at(-1)
      slide.steps.push(...steps)
    }
    slide.to = now
  }
  const viewer = canvas && await open(canvas), figures = {}, ready = new Set()
  const pageOf = step => `${folder}/step-${step}.html`, momentAt = time => moments.find(moment => time < moment.to) ?? moments.at(-1)
  let next = 0, isCompiling = false
  async function prepare(step, before, isStill) {
    do await nextFrame(); while (!isStill())
    isCompiling = true
    try {
      figures[step] ??= await viewer.load(pageOf(step))
      await viewer.compile(...before ? [figures[before]] : [], figures[step])
    } finally { isCompiling = false }
  }
  return {
    slides,
    seconds: now,
    isReady(slide) { next = slide; return ready.has(slide) },
    /** Whether the picture at `time` stands still, because its movement is over. */
    rests(time) { const { from, seconds } = momentAt(time); return time >= from + seconds },
    canMove: (time, next) => !isCompiling || momentAt(time) === momentAt(next),
    async loadFrom(slide, isStill, done) {
      next = slide
      while (ready.size < slides.length) {
        const missing = slides.map((_, k) => k).filter(k => !ready.has(k)), k = missing.find(k => k >= next) ?? missing[0], { steps } = slides[k]
        await Promise.all(steps.filter(step => !figures[step]).map(step => download(pageOf(step))))
        for (let i = 0; i < steps.length; i++) await prepare(steps[i], steps[i - 1], isStill)
        ready.add(k)
        done(k)
      }
    },
    draw(time) {
      const { path, from, seconds, ease } = momentAt(time)
      const share = ease(between((time - from) / Math.max(seconds, 1e-6), 0, 1)) * (path.length - 1), k = Math.min(Math.floor(share), path.length - 2)
      viewer.draw(figures[path[k]], figures[path[k + 1]], share - k)
    },
  }
}
