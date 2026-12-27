// The page lists the files that it has loaded, and how long they took.
// The compressed sizes of all files in bytes, because some browsers report 0 for them: `scripts/write-lists.mjs` writes them.
import { SIZES } from './figures/sizes.js'

const RENDERER = 'figures/viewer.js'
const kilobytes = bytes => (bytes >= 999500 ? `${(bytes / 1e6).toFixed(1)} MB` : `${bytes < 1000 ? (bytes / 1000).toFixed(1) : Math.round(bytes / 1000)} kB`)

export async function size(section) {
  breakdown(section.querySelector('.parts'))
  // A file from the cache took no time.
  const [loaded] = performance.getEntriesByName(new URL(RENDERER, import.meta.url).href)
  if (loaded?.transferSize > 0) section.querySelector('[data-measured]').textContent = `Loaded in ${Math.max(1, Math.round(loaded.responseEnd - loaded.startTime))} ms`
}

// ---------- All files of the page ----------
// The parts of the page, each with the files that belong to it. A file belongs to the first part that fits.
const DATA = 'Data of the figures'
const PARTS = [
  ['Renderer', '#8ea4ff', /^figures\/viewer\.js$/],
  [DATA, '#c2569b', /^figures\/.*\.(html|bin)$/],
  ['Pictures', '#ff9b6a', /\.(webp|png|svg)$/],
  ['Videos', '#ffd07a', /\.(mp4|webm)$/],
  ['Fonts', '#7fd6b0', /^fonts\//],
  ['Page', '#8f8f9a', /^[^/]*$/],
]
// How long at least one of the requests was running.
function timeOf(files) {
  let time = 0, until = -Infinity
  for (const { start, end } of files.toSorted((a, b) => a.start - b.start)) { time += Math.max(0, end - Math.max(start, until)); until = Math.max(until, end) }
  return time
}
const milliseconds = files => (files.every(file => file.isStored) ? 'cached' : `${Math.max(1, Math.round(timeOf(files.filter(file => !file.isStored))))} ms`)
const make = (tag, className, text) => { const el = document.createElement(tag); if (className) el.className = className; if (text !== undefined) el.textContent = text; return el }
const line = (name, own) => [make('span', '', name), make('span', '', kilobytes(own.reduce((sum, f) => sum + f.bytes, 0))), make('span', '', milliseconds(own))]
const inOrder = files => files.sort((a, b) => a.path.localeCompare(b.path, 'en', { numeric: true }))
const lineOf = (file, folder = '') => { const el = make('p', 'part'); el.append(...line(file.path.slice(folder.length), [file])); return el }
// '2d-plots' is the folder of the '2D plots'.
const titleOf = folder => folder.replaceAll('-', ' ').replace(/^\d?\w/, start => start.toUpperCase())

function breakdown(box) {
  const base = new URL('.', import.meta.url).href, files = new Map(), folders = new Map()
  const strip = make('div', 'strip'), list = make('div'), total = make('p', 'part')
  const rows = PARTS.map(([name, color]) => {
    const segment = make('i'), row = make('details'), head = make('summary', 'part'), inside = make('div')
    segment.style.background = color; segment.title = name
    row.style.setProperty('--color', color)
    row.append(head, inside)
    // A part and its piece of the strip light up together.
    for (const el of [segment, row]) for (const [event, on] of [['pointerenter', true], ['pointerleave', false]]) el.addEventListener(event, () => { strip.classList.toggle('chosen', on); segment.classList.toggle('on', on); row.classList.toggle('on', on) })
    segment.addEventListener('click', () => { row.open = !row.open })
    strip.append(segment); list.append(row)
    return { name, segment, row, head, inside }
  })
  // An arrow points at the renderer, which is a small piece of all that the page loads.
  rows[0].segment.innerHTML = '<span class="here"><svg viewBox="0 0 30 34" aria-hidden="true"><path d="M28 6C14 6 7 14 7 31M2 25l5 6 5-6"/></svg>The renderer</span>'
  box.append(strip, list, total)

  // The data of each figure is in a folder. A folder stays open when the list grows.
  function foldersOf(files) {
    const groups = Map.groupBy(files, file => file.path.split('/').slice(0, 2).join('/') + '/')
    return [...groups].map(([path, own]) => {
      if (!folders.has(path)) { const el = make('details', 'folder'); el.append(make('summary', 'part'), make('div')); folders.set(path, el) }
      const folder = folders.get(path), [head, inside] = folder.children
      head.replaceChildren(...line(titleOf(path.split('/').at(-2)), own))
      inside.replaceChildren(...own.map(file => lineOf(file, path)))
      return folder
    })
  }
  const draw = () => {
    const all = [...files.values()]
    for (const { name, segment, row, head, inside } of rows) {
      const own = inOrder(all.filter(file => file.part === name)), bytes = own.reduce((sum, f) => sum + f.bytes, 0)
      row.hidden = segment.hidden = !own.length
      segment.style.flexGrow = bytes
      head.replaceChildren(...line(name, own))
      inside.replaceChildren(...(name === DATA ? foldersOf(own) : own.map(file => lineOf(file))))
    }
    total.replaceChildren(...line('Together', all))
  }
  const add = entries => {
    for (const entry of entries) {
      const url = entry.entryType === 'navigation' ? `${base}index.html` : entry.name.split(/[?#]/)[0], path = url.slice(base.length)
      // The first request for a file brought it. Files of other sites, such as those that a host adds, are not part of the page.
      if (!url.startsWith(base) || files.has(path)) continue
      const part = PARTS.find(([, , fits]) => fits.test(path))?.[0] ?? 'Page'
      files.set(path, { path, part, bytes: SIZES[path] ?? 0, start: entry.startTime, end: entry.responseEnd, isStored: entry.transferSize === 0 })
    }
    draw()
  }
  // The list gets its height at once, before the website scrolls to the section of the address, which can be below it.
  add([...performance.getEntriesByType('navigation'), ...performance.getEntriesByType('resource')])
  // Figures load when the reader comes near them, so the list grows.
  for (const type of ['navigation', 'resource']) new PerformanceObserver(list => add(list.getEntries())).observe({ type, buffered: true })
}
