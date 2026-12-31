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
const positionKey = () => `homepage-position:${location.href}`
addEventListener('pagehide', () => {
  const section = sections.findLast(el => el.getBoundingClientRect().top <= 1)
  if (section) sessionStorage.setItem(positionKey(), JSON.stringify([section.id, -section.getBoundingClientRect().top]))
})
const navigation = performance.getEntriesByType('navigation')[0]?.type
const saved = navigation === 'reload' || navigation === 'back_forward' ? sessionStorage.getItem(positionKey()) : null
const [id, offset] = JSON.parse(saved ?? '[]')
const restored = id && document.getElementById(id)
if (restored) {
  scrollTo({ top: scrollY + restored.getBoundingClientRect().top + offset, behavior: 'instant' })
} else if (location.hash) {
  // The fragment targets for the transitions were created above.
  document.getElementById(location.hash.slice(1))?.scrollIntoView({ behavior: 'instant' })
}

loaded.then(() => followArrowKeys())

// The stars at the top come first. The other sections download their files when scrolling begins, or when the reader comes near, and compile their shaders one
// section after another: see `loading.js`.
let turn = stars(document.getElementById('stars'), () => calm(loaded)).catch(error => { console.error(error); endLoading() })
for (const [section, id] of [[line, 'line'], [show, 'show'], [plots2d, 'flat'], [plots3d, 'kinds'], [logo, 'makie']]) {
  const el = document.getElementById(id), before = turn
  turn = Promise.race([loaded, near(el)]).then(() => start(section, el, () => calm(before, el)))
}
