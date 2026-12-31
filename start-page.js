import { stars } from './stars.js'
import { line } from './line.js'
import { show } from './measurements-to-blob.js'
import { plots3d } from './plots-3d.js'
import { plots2d } from './plots-2d.js'
import { demos } from './gallery.js'
import { logo } from './makie-logo.js'
import { size } from './loaded-files.js'
import { followArrowKeys } from './arrow-keys.js'
import { way } from './helpers.js'
import { calm, endLoading, loaded, near } from './loading.js'

const start = (section, el, calm) => section(el, calm).catch(error => console.error(error))
// The gallery gets its cards at once, because they give it its height.
start(demos, document.getElementById('demos'))
// Then the length of all other sections, because the browser chooses from them where scrolling ends.
for (const section of [...document.querySelectorAll('.scroll')].reverse()) way(section)
// The list of the loaded files also has a height.
start(size, document.getElementById('size'))
// Restore the section and its offset after the scroll stages have their heights.
const sections = [...document.querySelectorAll('main > section[id]')]
function readPosition() {
  const section = sections.findLast(el => el.getBoundingClientRect().top <= 1)
  if (section) return { section, offset: Math.max(0, -section.getBoundingClientRect().top) }
}
function goToPosition(section, offset) {
  const { top, height } = section.getBoundingClientRect()
  const distance = top + Math.min(offset, Math.max(0, height - 1))
  if (Math.abs(distance) > 1) scrollTo({ top: scrollY + distance, behavior: 'instant' })
}
const positionKey = () => `homepage-position:${location.href}`
addEventListener('pagehide', () => {
  const current = readPosition()
  if (current) sessionStorage.setItem(positionKey(), JSON.stringify([current.section.id, current.offset]))
})
const navigation = performance.getEntriesByType('navigation')[0]?.type
const saved = navigation === 'reload' || navigation === 'back_forward' ? sessionStorage.getItem(positionKey()) : null
const [id, offset] = JSON.parse(saved ?? '[]')
const restored = id && document.getElementById(id)
if (restored) {
  goToPosition(restored, offset)
} else if (location.hash) {
  // The fragment targets for the transitions were created above.
  document.getElementById(location.hash.slice(1))?.scrollIntoView({ behavior: 'instant' })
}

// Keep the same section in view when the mobile layout changes the height of earlier sections.
const mobile = matchMedia('(max-width: 799px)')
let wasMobile = mobile.matches, position = readPosition()
addEventListener('scroll', () => {
  if (mobile.matches === wasMobile) position = readPosition()
}, { passive: true })
mobile.addEventListener('change', event => {
  wasMobile = event.matches
  if (position) goToPosition(position.section, position.offset)
  position = readPosition()
})

loaded.then(() => followArrowKeys())

// The stars at the top come first. The other sections download their files when scrolling begins, or when the reader comes near, and compile their shaders one
// section after another: see `loading.js`.
let turn = stars(document.getElementById('stars'), () => calm(loaded)).catch(error => { console.error(error); endLoading() })
for (const [section, id] of [[line, 'line'], [show, 'show'], [plots2d, 'flat'], [plots3d, 'kinds'], [logo, 'makie']]) {
  const el = document.getElementById(id), before = turn
  turn = Promise.race([loaded, near(el)]).then(() => start(section, el, () => calm(before, el)))
}
