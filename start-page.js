import { stars } from './stars.js'
import { line } from './line.js'
import { show } from './measurements-to-blob.js'
import { plots3d } from './plots-3d.js'
import { plots2d } from './plots-2d.js'
import { demos } from './demos.js'
import { logo } from './makie-logo.js'
import { size } from './loaded-files.js'
import { steps } from './arrow-keys-and-buttons.js'
import { calm, near, way } from './helpers.js'

// First the length of all sections, because the browser chooses from them where scrolling ends.
for (const section of [...document.querySelectorAll('.scroll')].reverse()) way(section)
// The browser went to the section of the address before the sections had their length.
if (location.hash) document.getElementById(location.hash.slice(1))?.scrollIntoView({ behavior: 'instant' })

const start = (section, el) => section(el).catch(error => console.error(error))
demos(document.getElementById('demos'))
steps(document.querySelector('.up'), document.querySelector('.down'))
// The points of the line take the longest to make, so they begin at once. All heavy work waits while the reader scrolls.
const ready = start(stars, document.getElementById('stars')), drawn = start(el => line(el, ready), document.getElementById('line'))
await ready

// Then the others, one after another.
let turn = drawn
for (const [section, id] of [[show, 'show'], [plots2d, 'flat'], [plots3d, 'kinds'], [logo, 'makie']]) {
  const el = document.getElementById(id)
  turn = Promise.race([turn, near(el)]).then(() => calm(el)).then(() => start(section, el))
}
start(size, document.getElementById('size'))
