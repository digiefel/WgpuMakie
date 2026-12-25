// A film of Makie figures: `scripts/presentation` saves one figure for each step, and the viewer of WgpuMakie draws the moments between two steps.
import { between, open, smooth } from './helpers.js'

const EASES = { smooth: t => (smooth(smooth(t)) + smooth(t)) / 2, linear: t => t }

/** Load a film from the folder `folder`. `slides` has the title of each slide and when it begins and ends, and `draw(time)` draws the moment `time` in seconds. */
export async function openFilm(folder, canvas) {
  const slides = await (await fetch(`${folder}/slides.json`)).json(), moments = []
  // Each beat of a slide is a movement: it goes through the steps of its `path` for `seconds`, and then the picture stands still until `to`.
  let now = 0, last = 1
  for (const slide of slides) {
    slide.from = now
    for (const { steps, seconds, hold, ease } of slide.beats) {
      moments.push({ path: [last, ...steps], from: now, seconds, ease: EASES[ease], to: (now += seconds + hold) })
      last = steps.at(-1)
    }
    slide.to = now
  }
  const viewer = canvas && await open(canvas), figures = canvas && await Promise.all(Array.from({ length: last }, (_, k) => viewer.load(`${folder}/step-${k + 1}.html`)))
  return {
    slides,
    seconds: now,
    /** Compile the shaders of all moments, so that each shows at once. */
    prepare: () => viewer.compile(...figures),
    draw(time) {
      const { path, from, seconds, ease } = moments.find(moment => time < moment.to) ?? moments.at(-1)
      const share = ease(between((time - from) / Math.max(seconds, 1e-6), 0, 1)) * (path.length - 1), k = Math.min(Math.floor(share), path.length - 2)
      viewer.draw(figures[path[k] - 1], figures[path[k + 1] - 1], share - k)
    },
  }
}
