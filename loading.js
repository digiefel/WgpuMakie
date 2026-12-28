// How the start page loads: when each section compiles its shaders, and when scrolling begins. The pages of the demos don't use this.
import { canDraw, still, way } from './helpers.js'

// How the website opens, in seconds. Shaders compile only while nothing moves: Safari before version 27.3 shows no new frame while it compiles one, about a tenth
// of a second. At such a moment the browser gets several shaders together, and a newer one can compile them side by side.
//
//                  0                                  5                 6
//     ├────────────┼──────────────────────────────────┼─────────────────┤
//      black: the   the stars stream into the plot     a wave of light   scrolling begins, a text says so,
//      shaders of                                      runs through      and the files of the other
//      the stars                                       them, and they    sections download. The wave
//      until the                                       start to turn     ends at 8 s
//      map
//
// The stars turn until they are a map. From there on, each time the reader rests, the shaders of the next plots compile: those of the stars first, then those of one
// section after another.
export const STARS = 5, WAVE = 3
const REST = 1, root = document.documentElement
let end
/** Resolves when scrolling begins. */
export const loaded = new Promise(resolve => { end = resolve }).then(() => root.classList.replace('loads', 'loaded'))
export { end as endLoading }

root.classList.add('loads')
// "Scroll down" stays at the bottom of the window until the reader scrolls for the first time.
const hide = () => { if (scrollY > 8) { root.classList.add('scrolled'); removeEventListener('scroll', hide) } }
addEventListener('scroll', hide, { passive: true })
/** Begin with the first stars. */
export function beginLoading() { setTimeout(end, 1000 * (STARS + REST)) }
// Only the top of the website waits: a reader can also come back to a section farther down, or follow a link to it.
const leave = () => { if (scrollY > innerHeight / 10) { end(); removeEventListener('scroll', leave) } }
addEventListener('scroll', leave, { passive: true })
if (canDraw) leave()
else end()

/** Resolves when `el` is less than half a window away. */
export function near(el) {
  return new Promise(resolve => new IntersectionObserver(([e], own) => { if (e.isIntersecting) { own.disconnect(); resolve() } }, { rootMargin: '50%' }).observe(el))
}
let moved = -Infinity
for (const name of ['scroll', 'pointerdown', 'pointermove', 'touchmove']) addEventListener(name, () => { moved = performance.now() }, { passive: true })
const drags = () => document.querySelector('.held')
// The stars turn until they are a map, which is at the moment 1.
function rests() {
  if (drags() || document.querySelector('.plays')) moved = performance.now()
  return still || (way(document.getElementById('stars'))() > 0.99 && performance.now() - moved > 330)
}
/** Resolves when `before` is done and nothing moves, or when `el` is about to come into view and can't wait. It always waits while the reader drags a plot. */
export async function calm(before, el) {
  let comes = false, observer
  const coming = el && new Promise(resolve => {
    observer = new IntersectionObserver(([entry]) => { if (entry.isIntersecting) { comes = true; resolve() } }, { rootMargin: '5%' })
    observer.observe(el)
  })
  await Promise.race([before, coming ?? before])
  while (comes ? drags() : !rests()) await new Promise(resolve => setTimeout(resolve, 100))
  observer?.disconnect()
}
