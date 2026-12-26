// Six plots in two dimensions, in one figure: `scripts/plots-2d.jl`. They grow to their values while the reader scrolls to them: a transition of WgpuMakie. The
// buttons below show them in another theme of Makie.
import { between, canDraw, fitCanvas, loop, openViewer, screenOf, showPictures, smooth, still } from './helpers.js'
import { compile } from './loading.js'

export async function plots2d(section) {
  const box = section.querySelector('.grid'), canvas = box.querySelector('canvas'), buttons = [...section.querySelectorAll('.themes button')]
  let theme = buttons[0].value, choose = () => showPictures(box, `2d-plots/${theme}-theme`)
  for (const button of buttons) button.addEventListener('click', () => {
    theme = button.value
    for (const other of buttons) other.setAttribute('aria-pressed', other === button)
    choose()
  })
  if (!canDraw) return choose()
  const viewer = await openViewer(canvas)
  let figures, screen, shown, grown = false
  async function load() {
    screen = screenOf(canvas)
    const name = theme, loaded = await Promise.all(['before-they-grow', `${name}-theme`].map(kind => viewer.figure(`2d-plots/${kind}`)))
    if (screen === screenOf(canvas) && name === theme) figures = loaded
    wake()
  }
  const wake = loop(box, (now, passed) => {
    if (!figures) return false
    if (screen !== screenOf(canvas)) load()
    fitCanvas(canvas)
    // 0 when a quarter of the figure is on the screen, and 1 when nearly all of it is.
    const { top, height } = box.getBoundingClientRect(), goal = still || grown ? 1 : between(((innerHeight - top) / height - 0.25) / 0.65, 0, 1)
    shown ??= goal
    shown += (goal - shown) * (1 - Math.exp(-passed / 0.07))
    if (Math.abs(goal - shown) < 0.002) shown = goal
    viewer.draw(...figures, smooth(shown))
    return shown !== goal
  })
  // The plots grow only in the first theme. Another theme shows at once.
  choose = () => { grown = true; shown = 1; load() }
  addEventListener('scroll', wake, { passive: true })
  fitCanvas(canvas)
  await load()
  await compile(viewer, section, ...figures)
  box.classList.add('ready')
  wake()
}
