// The figure of Makie's layout tutorial, step by step. `scripts/demos.jl` saves the figure after each part of its program. The reader chooses the step, and the renderer
// draws the change from the shown figure to the chosen one. Nothing moves otherwise.
import { between, canDraw, open, smooth, still } from './helpers.js'
import { showProgram } from './program.js'

const $ = name => document.querySelector(name), stage = $('.stage'), canvas = $('canvas'), code = $('.code'), box = $('.blob'), SIZE = [1000, 700]
await showProgram(code, 'four-panels.jl')
// The lines of the program that belong to each part, with its heading first.
const parts = []
for (const row of code.children) { if (row.classList.contains('part')) parts.push([]); parts.at(-1)?.push(row) }

if (canDraw) {
  const viewer = await open(canvas), figures = await Promise.all(parts.map((_, k) => viewer.load(`figures/composite-figures/step-${k + 1}.html`))), last = parts.length - 1
  // The figure changes from step `from` to step `to`, for so many milliseconds from `start` on.
  const CHANGE = 700
  let from = 0, to = 0, start = -Infinity, frame = 0

  function draw(now) {
    frame = 0
    // A phone shows the figure small, and its user zooms in. So the canvas has more pixels than the screen needs at first.
    const width = Math.min(stage.clientWidth, stage.clientHeight * SIZE[0] / SIZE[1]), pixels = Math.round(between(width * devicePixelRatio, 1400, 2400))
    Object.assign(canvas.style, { width: `${width}px`, height: `${width * SIZE[1] / SIZE[0]}px` })
    if (canvas.width !== pixels) { canvas.width = pixels; canvas.height = Math.round(pixels * SIZE[1] / SIZE[0]) }
    const share = still ? 1 : between((now - start) / CHANGE, 0, 1)
    viewer.draw(figures[from], figures[to], smooth(share))
    if (share < 1) wake()
  }
  const wake = () => { frame ||= requestAnimationFrame(draw) }

  const marks = parts.map(([heading], k) => { const mark = document.createElement('button'); mark.ariaLabel = heading.textContent; mark.addEventListener('click', () => go(k)); return mark })
  $('.marks').append(...marks)
  function show() {
    $('.step-by-step p').textContent = parts[to][0].textContent
    marks.forEach((mark, k) => mark.classList.toggle('now', k === to))
    parts.forEach((rows, k) => rows.forEach(row => row.classList.toggle('on', k === to)))
    $('[data-back]').disabled = to === 0; $('[data-next]').disabled = to === last
  }
  /** Change the figure to that of step `k`, and bring its part of the program into view. */
  function go(k) {
    if (k < 0 || k > last || k === to) return
    from = to; to = k; start = performance.now()
    show(); wake()
    // On a phone the figure covers the top of the window.
    const top = innerWidth < 900 ? box.offsetHeight + 12 : 0.2 * innerHeight
    scrollBy({ top: parts[k][0].getBoundingClientRect().top - top, behavior: still ? 'instant' : 'smooth' })
  }
  $('[data-back]').addEventListener('click', () => go(to - 1))
  $('[data-next]').addEventListener('click', () => go(to + 1))
  addEventListener('keydown', e => {
    if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) return
    if (e.key === 'ArrowLeft') go(to - 1); else if (e.key === 'ArrowRight') go(to + 1)
  })
  parts.forEach(([heading], k) => { heading.style.cursor = 'pointer'; heading.addEventListener('click', () => go(k)) })
  addEventListener('resize', wake)
  show()
  await viewer.compile(...figures)
  draw(performance.now())
  stage.classList.add('ready')
} else {
  $('.step-by-step').remove()
  stage.innerHTML = '<img class="still" src="pictures/demos/four-panels.webp" alt="A figure with four panels." style="object-fit:contain">'
}
