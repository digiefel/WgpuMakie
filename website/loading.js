// How the start page loads: when each section compiles its shaders, and when scrolling begins. The pages of the demos don't use this.
import { canDraw } from './helpers.js'

/**
 * How many seconds the website loads, at most: it compiles the shaders of one section after another while the stars at the top appear, and doesn't scroll.
 * `endLoading` ends it earlier. The shaders that are left then wait until the reader comes near the second section, because the stars turn from then on.
 */
export const LOADING = 5
let isLoading = true, endLoading
document.documentElement.classList.add('loads')
/** Resolves when the website has loaded. */
export const loaded = new Promise(resolve => { endLoading = resolve }).then(() => { isLoading = false; document.documentElement.classList.remove('loads') })
if (canDraw) setTimeout(endLoading, 1000 * LOADING)
else endLoading()
export { endLoading }

/** Resolves when `el` is less than `windows` windows away. */
export function near(el, windows = 0.5) {
  return new Promise(resolve => new IntersectionObserver(([e], own) => { if (e.isIntersecting) { own.disconnect(); resolve() } }, { rootMargin: `${100 * windows}%` }).observe(el))
}
/** Resolves when heavy work for `el` disturbs nobody: while the website loads, or when the reader has not scrolled for a third of a second, or when `el` is about to come into view. */
export async function calm(el) {
  // One more frame, so that stars appear between two shaders.
  if (isLoading) return new Promise(requestAnimationFrame)
  await Promise.race([near(el, 1.5), near(document.getElementById('line'), 1.5)])
  await new Promise(resolve => {
    const comes = new IntersectionObserver(([e]) => { if (e.isIntersecting) done() }, { rootMargin: '5%' })
    let timer
    const left = () => scrolled + 330 - performance.now()
    // While the page is busy, news of a scroll comes late. So look again after the next pictures.
    const look = () => requestAnimationFrame(() => requestAnimationFrame(() => (left() > 0 ? wait() : done())))
    const wait = () => { clearTimeout(timer); timer = setTimeout(look, Math.max(0, left())) }
    function done() { comes.disconnect(); clearTimeout(timer); removeEventListener('scroll', wait); resolve() }
    comes.observe(el)
    addEventListener('scroll', wait, { passive: true })
    wait()
  })
}
/**
 * Compile the shaders of `figures` and of the way from each to the next, a few at a time, and each time only when `calm` allows it:
 * Safari holds back every new frame of the page while it compiles a shader, about a tenth of a second when it sees the shader for the first time.
 */
export async function compile(viewer, section, ...figures) {
  for (let k = 0; k < figures.length; k++) {
    await calm(section)
    await viewer.compile(figures[k])
    if (k) await calm(section), await viewer.compile(figures[k - 1], figures[k])
  }
}
let scrolled = -Infinity
addEventListener('scroll', () => { scrolled = performance.now() }, { passive: true })
