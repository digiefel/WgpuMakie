// The logo of Makie above the footer. `scripts/makie-logo.jl` makes two figures: points far apart like stars, and the same points as the logo. WgpuMakie
// draws the moments between them when the reader gets there.
import { canDraw, fitCanvas, loop, openViewer, showPart, still, unitOf } from './helpers.js'

const SECONDS = 2.8

export async function logo(section, calm) {
  const canvas = section.querySelector('canvas'), picture = section.querySelector('img')
  if (!canDraw) return
  fitCanvas(canvas)
  const viewer = await openViewer(canvas, calm), figures = await Promise.all(['stars', 'logo'].map(name => viewer.load(`figures/makie/${name}.html`)))
  // The canvas fills the section. The logo goes where the page has its picture, which has the same size.
  function place() {
    const all = canvas.getBoundingClientRect(), { left, top, width, height } = picture.getBoundingClientRect(), ratio = canvas.width / all.width
    // Two units lie between two points. They are a whole number of pixels, and so is the place of the logo, or some rows would look darker than others.
    const unit = Math.max(1, Math.round(width / 240 * ratio)) / 2, x = Math.round((left + width / 2 - all.left) * ratio) / unit, y = Math.round((top + height / 2 - all.top) * ratio) / unit
    for (const figure of figures) {
      const [{ scene }] = figure.content
      showPart(canvas, figure, scene, [-x, canvas.width / unit - x, y - canvas.height / unit, y])
      scene.plots[0].change({ markersize: 1.9 * unit / unitOf(canvas, figure) })
    }
  }
  let time = still ? SECONDS : 0, isThere = false
  const wake = loop(section, (now, seconds) => {
    if (fitCanvas(canvas)) place()
    if (isThere) time = Math.min(SECONDS, time + seconds)
    viewer.draw(...figures, time / SECONDS)
    return isThere && time < SECONDS
  })
  place()
  await viewer.compile(...figures)
  wake.once()
  section.classList.add('drawn')
  wake.canRest()
  // The points come together when most of the section shows, and are apart again when the reader comes back.
  new IntersectionObserver(([{ intersectionRatio, isIntersecting }]) => {
    if (!isIntersecting && !still) time = 0
    isThere = intersectionRatio > 0.6
    wake()
  }, { threshold: [0, 0.6] }).observe(section)
}
