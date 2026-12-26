import { stars } from './stars.js'
import { line } from './line.js'
import { show } from './measurements-to-blob.js'
import { plots3d } from './plots-3d.js'
import { plots2d } from './plots-2d.js'
import { demos } from './gallery.js'
import { logo } from './makie-logo.js'
import { size } from './loaded-files.js'
import { steps } from './arrow-keys-and-buttons.js'
import { way } from './helpers.js'
import { calm, endLoading, loaded, near } from './loading.js'

const start = (section, el) => section(el).catch(error => console.error(error))
// The gallery gets its cards at once, because they give it its height.
start(demos, document.getElementById('demos'))
// Then the length of all other sections, because the browser chooses from them where scrolling ends.
for (const section of [...document.querySelectorAll('.scroll')].reverse()) way(section)
// The browser went to the section of the address before the sections had their length.
if (location.hash) document.getElementById(location.hash.slice(1))?.scrollIntoView({ behavior: 'instant' })

loaded.then(() => steps(document.querySelector('.up'), document.querySelector('.down')))

// The stars at the top come first. The website loads while they appear: one section begins after another, or when the reader comes near it.
let turn = stars(document.getElementById('stars')).catch(error => { console.error(error); endLoading() })
for (const [section, id] of [[line, 'line'], [show, 'show'], [plots2d, 'flat'], [plots3d, 'kinds'], [logo, 'makie']]) {
  const el = document.getElementById(id)
  turn = Promise.race([turn, near(el)]).then(() => calm(el)).then(() => start(section, el))
}
start(size, document.getElementById('size'))
