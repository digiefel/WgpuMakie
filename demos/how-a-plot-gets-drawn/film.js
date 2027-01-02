// A film of Makie figures: `figures.jl` saves one figure for each step, and the viewer of WgpuMakie draws the moments between two steps.
import { between, compileCalmly, open, smooth } from '../../helpers.js'

const EASES = { smooth: t => (smooth(smooth(t)) + smooth(t)) / 2, linear: t => t }
const nextFrame = () => new Promise(requestAnimationFrame)

/**
 * Open the film in the folder `folder`. `slides` has the title of each slide and when it begins and ends, and `draw(time)` draws the moment `time` in seconds.
 * The film plays as soon as its first slide is there, and the other slides load meanwhile: `isReady(slide)` says whether a slide can be drawn, and lets it load
 * next if not. `loadFrom(slide, ready)` loads all slides, beginning with this one, and calls `ready` after each.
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
  const viewer = canvas && await open(canvas), loading = {}, figures = {}, ready = new Set()
  const load = async step => { figures[step] = await (loading[step] ??= viewer.load(`${folder}/step-${step}.html`)) }
  let next = 0
  return {
    slides,
    seconds: now,
    isReady(slide) { next = slide; return ready.has(slide) },
    async loadFrom(slide, done) {
      next = slide
      while (ready.size < slides.length) {
        const missing = slides.map((_, k) => k).filter(k => !ready.has(k)), k = missing.find(k => k >= next) ?? missing[0], { steps } = slides[k]
        await Promise.all(steps.map(load))
        // Compile the shaders of one movement in each frame, so that the slide on the screen keeps moving.
        await compileCalmly(viewer, nextFrame, ...steps.map(step => figures[step]))
        ready.add(k)
        done(k)
      }
    },
    draw(time) {
      const { path, from, seconds, ease } = moments.find(moment => time < moment.to) ?? moments.at(-1)
      const share = ease(between((time - from) / Math.max(seconds, 1e-6), 0, 1)) * (path.length - 1), k = Math.min(Math.floor(share), path.length - 2)
      viewer.draw(figures[path[k]], figures[path[k + 1]], share - k)
    },
  }
}
