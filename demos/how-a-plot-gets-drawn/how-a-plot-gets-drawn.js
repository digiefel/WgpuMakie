// The player of the presentation: play and pause, a timeline with a piece for each slide, and the arrow keys.
import { between, canDraw, pictureOf, still } from '../../helpers.js'
import { openFilm } from './film.js'

const $ = name => document.querySelector(name), stage = $('.film .stage'), canvas = $('.film canvas'), line = $('.timeline'), tip = $('.timeline output'), list = $('.slides')
const FOLDER = '../../figures/how-a-plot-gets-drawn', { slides, seconds: LENGTH } = await openFilm(FOLDER), pageOf = slide => `${FOLDER}/step-${slide.picture}.html`
// The address can name a slide, as in #3.
const asked = Number(location.hash.slice(1))
let time = slides[asked - 1]?.from ?? 0, plays = false, frame = 0, before = 0, shown, screen

const clock = seconds => `${Math.floor(seconds / 60)}:${String(Math.floor(seconds % 60)).padStart(2, '0')}`
const slideAt = at => slides.findIndex(slide => at < slide.to) >= 0 ? slides.findIndex(slide => at < slide.to) : slides.length - 1
const pictures = slides.map((slide, k) => {
  const piece = document.createElement('i')
  piece.style.flexGrow = slide.to - slide.from
  line.append(piece)
  const item = document.createElement('li'), button = document.createElement('button')
  const picture = Object.assign(new Image(1280, 720), { alt: '', loading: 'lazy' })
  pictureOf(pageOf(slide)).then(url => { picture.src = url })
  button.append(picture)
  button.append(slide.title)
  button.addEventListener('click', () => { stage.scrollIntoView({ block: 'nearest' }); if (screen) { go(slide.from); play(true) } })
  item.append(button)
  list.append(item)
  return { piece, item }
})
line.setAttribute('aria-valuemax', Math.round(LENGTH))

function show() {
  const k = slideAt(time)
  slides.forEach((slide, n) => pictures[n].piece.style.setProperty('--done', between((time - slide.from) / (slide.to - slide.from), 0, 1)))
  $('.time').textContent = `${clock(time)} / ${clock(LENGTH)}`
  line.setAttribute('aria-valuenow', Math.round(time)); line.setAttribute('aria-valuetext', `${slides[k].title}, ${clock(time)}`)
  if (shown === k) return
  pictures.forEach(({ item }, n) => item.classList.toggle('now', n === k))
  shown = k
}
function fit() {
  // The picture has 16 units of width for 9 of height.
  const { clientWidth, clientHeight } = stage, width = Math.min(clientWidth, clientHeight * 16 / 9), ratio = Math.min(devicePixelRatio, 2)
  Object.assign(canvas.style, { width: `${width}px`, height: `${width * 9 / 16}px` })
  const size = [Math.round(width * ratio), Math.round(width * 9 / 16 * ratio)]
  if (canvas.width !== size[0] || canvas.height !== size[1]) [canvas.width, canvas.height] = size
}
function run(now) {
  frame = 0
  let next = plays ? Math.min(time + between((now - before) / 1000, 0, 0.1), LENGTH - 1e-3) : time
  if (!screen.canMove(time, next)) next = time
  const isReady = screen.isReady(slideAt(next))
  before = now
  // The time stands still until the slide has loaded, and then `wake` goes on.
  stage.classList.toggle('ready', isReady)
  if (!isReady) return show()
  time = next
  screen.draw(time)
  show()
  if (plays && time >= LENGTH - 2e-3) play(false)
  if (plays) wake()
}
function wake() { if (screen && !frame) { if (!plays) before = performance.now(); frame = requestAnimationFrame(run) } }
function go(at) { time = between(at, 0, LENGTH - 1e-3); wake() }
function play(on) {
  if (on && time >= LENGTH - 0.1) time = 0
  plays = on; before = performance.now()
  $('[data-play]').setAttribute('aria-label', on ? 'Pause' : 'Play')
  $('[data-play] path').setAttribute('d', on ? 'M6.500 4.500h4v15h-4zM13.500 4.500h4v15h-4z' : 'M7 4.500v15L20 12z')
  wake()
}
// A step back within the first second of a slide goes to the slide before it.
const jump = by => { const k = slideAt(time); go(slides[between(by < 0 && time - slides[k].from > 1.5 ? k : k + by, 0, slides.length - 1)].from) }


// The pieces have gaps between them, so the time comes from the piece under the pointer.
function point(event) {
  const x = event.clientX, k = Math.max(0, pictures.findLastIndex(({ piece }) => piece.getBoundingClientRect().left <= x)), box = pictures[k].piece.getBoundingClientRect()
  pictures.forEach(({ piece }, n) => piece.classList.toggle('under', n === k))
  tip.textContent = slides[k].title
  const whole = line.getBoundingClientRect(), half = tip.offsetWidth / 2
  line.style.setProperty('--at', `${between(x - whole.left, Math.min(half - 10, whole.width / 2), Math.max(whole.width - half + 10, whole.width / 2))}px`)
  line.classList.add('pointed')
  return slides[k].from + between((x - box.left) / box.width, 0, 0.999) * (slides[k].to - slides[k].from)
}
let held
// A finger may be about to scroll the page: then it moves the time only when it goes sideways or is lifted, and `pointercancel` ends it.
line.addEventListener('pointerdown', event => { held = { plays }; line.setPointerCapture(event.pointerId); if (event.pointerType !== 'touch') { play(false); go(point(event)) } })
line.addEventListener('pointermove', event => {
  const at = point(event)
  if (!held || event.pointerType === 'touch' && !held.moves && Math.abs(event.clientX - (held.from ??= event.clientX)) < 8) return
  if (!held.moves) { held.moves = true; play(false) }
  go(at)
})
line.addEventListener('pointerup', event => { if (held) go(point(event)) })
for (const name of ['pointerup', 'pointercancel']) line.addEventListener(name, () => { if (held?.plays) play(true); held = undefined })
line.addEventListener('pointerleave', () => { line.classList.remove('pointed'); pictures.forEach(({ piece }) => piece.classList.remove('under')) })
$('[data-play]').addEventListener('click', () => play(!plays))
$('[data-back]').addEventListener('click', () => jump(-1))
$('[data-next]').addEventListener('click', () => jump(1))
stage.addEventListener('click', () => play(!plays))
addEventListener('keydown', event => {
  if (event.metaKey || event.ctrlKey || event.altKey || !screen) return
  if (event.key === ' ' && event.target.tagName !== 'BUTTON') play(!plays)
  else if (event.key === 'ArrowRight') jump(1)
  else if (event.key === 'ArrowLeft') jump(-1)
  else return
  event.preventDefault()
})
addEventListener('resize', () => { fit(); wake() })
document.addEventListener('visibilitychange', () => { before = performance.now() })

show()
if (canDraw) {
  fit()
  screen = await openFilm(FOLDER, canvas)
  if (!still) play(true)
  await screen.loadFrom(slideAt(time), () => !plays || !stage.classList.contains('ready') || screen.rests(time), wake)
} else {
  stage.innerHTML = `<img class="still" src="${await pictureOf(pageOf(slides[slideAt(time)]))}" alt="" style="object-fit:contain">`
  $('.loading').textContent = ''
  $('.controls-row').innerHTML = '<p>This browser cannot draw with WebGPU, so it shows one picture of each slide.</p>'
}
