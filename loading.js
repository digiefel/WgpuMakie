// How the start page loads: when each section compiles its shaders, and when scrolling begins. The pages of the demos don't use this.
import { canDraw } from './helpers.js'

// How the website opens, in seconds. It compiles the shaders of one section after another until scrolling begins, but none during the wave, because it
// would stop. Those that are left wait until the reader leaves the top, where the stars turn from then on, and compile whenever the scrolling pauses. So
// they are ready before the reader is there.
//
//     0                                  5                 6
//     ├──────────────────────────────────┼─────────────────┤
//      the stars stream into the plot     a wave of light   scrolling begins,
//                                         runs through them,  and a text says so.
//                                         and they start     The wave ends at 8 s
//                                         to turn
//
export const STARS = 5, WAVE = 3
const REST = 1, root = document.documentElement
let isLoading = true, isWaving = false, end, endWave
const waved = new Promise(resolve => { endWave = resolve })
/** Resolves when scrolling begins. */
export const loaded = new Promise(resolve => { end = resolve }).then(() => { isLoading = false; root.classList.remove('loads') })
export { end as endLoading }

root.classList.add('loads')
// "Loading…", then "Scroll down", at the bottom of the window, until the reader scrolls for the first time.
const hide = () => { if (scrollY > 8) { root.classList.add('scrolled'); removeEventListener('scroll', hide) } }
addEventListener('scroll', hide, { passive: true })
/** Begin with the first stars. */
export function beginLoading() {
  setTimeout(() => { isWaving = true }, 1000 * STARS)
  setTimeout(end, 1000 * (STARS + REST))
  setTimeout(endWave, 1000 * (STARS + WAVE))
}
// Only the top of the website waits: a reader can also come back to a section farther down, or follow a link to it.
let endTop
const top = new Promise(resolve => { endTop = resolve })
const leave = () => { if (scrollY > innerHeight / 2) { end(); endTop(); removeEventListener('scroll', leave) } }
addEventListener('scroll', leave, { passive: true })
if (canDraw) leave()
else end()

/** Resolves when `el` is less than half a window away. */
export function near(el) {
  return new Promise(resolve => new IntersectionObserver(([e], own) => { if (e.isIntersecting) { own.disconnect(); resolve() } }, { rootMargin: '50%' }).observe(el))
}
/** Resolves when heavy work for `el` disturbs nobody: while the website loads, or when the reader has left the top and not scrolled for a third of a second, or when `el` is about to come into view. */
export async function calm(el) {
  // One more frame, so that stars appear between two shaders.
  if (isLoading && !isWaving) return new Promise(requestAnimationFrame)
  if (isWaving) await waved
  await top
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
