// The data of the report. `test/nightly/report.jl` on the branch `main` writes it, and says what is in it.
const DATA = new URL(new URLSearchParams(location.search).get('data') ?? 'https://raw.githubusercontent.com/digiefel/WgpuMakie/nightly/', location.href)
const SOURCE = 'https://github.com/digiefel/WgpuMakie'

const get = name => document.querySelector(`[name=${name}]`)
const element = (tag, attributes = {}, ...children) => {
  const made = document.createElement(tag)
  for (const [name, value] of Object.entries(attributes)) made.setAttribute(name, value)
  made.append(...children)
  return made
}
const least = values => values.length ? Math.min(...values) : null
const signed = share => `${share > 0 ? '+' : '−'}${Math.abs(100 * share).toFixed(0)} %`

// A line through the time of a plot in each night. A title shows the numbers of a night under the pointer.
function graph(entries, nights) {
  const points = entries.map((entry, i) => [i, entry && least(entry.ms[1])]).filter(([, ms]) => ms !== null)
  if (!points.length) return ''
  const most = Math.max(...points.map(([, ms]) => ms)), x = i => 220 * (nights.length > 1 ? i / (nights.length - 1) : 1), y = ms => 32 - 30 * ms / most
  const spots = points.map(([i, ms]) => `<circle cx="${x(i)}" cy="${y(ms)}" r="2"/><rect x="${x(i) - 110 / nights.length}" y="0" width="${220 / nights.length}" height="34" fill="transparent"><title>${nights[i].date}: ${ms} ms</title></rect>`)
  const holder = element('div')
  holder.innerHTML = `<svg class="graph" viewBox="0 0 220 34" role="img" aria-label="Time in each night"><polyline points="${points.map(([i, ms]) => `${x(i)},${y(ms)}`).join(' ')}"/>${spots.join('')}</svg>`
  return holder.firstChild
}

function table(rows, unit, { nights, plots }) {
  const head = element('tr', {}, element('th', {}, 'Plot'), ...['before', 'now', 'change'].map(name => element('th', { class: 'number' }, name)), element('th', {}, 'time in each night'))
  const lines = rows.map(({ name, before, now }) => element('tr', {}, element('td', {}, name), element('td', { class: 'number' }, `${before} ${unit}`), element('td', { class: 'number' }, `${now} ${unit}`),
    element('td', { class: 'number' }, signed(now / before - 1)), element('td', {}, graph(plots[name], nights))))
  return element('div', { class: 'scrolls' }, element('table', {}, head, ...lines))
}

function pictures({ name, entry }) {
  const show = (picture, text) => element('figure', {}, element('img', { src: new URL(`pictures/${picture}.png`, DATA), loading: 'lazy', alt: `${name}, ${text}` }), element('figcaption', {}, text))
  return element('section', { class: 'pictures' }, element('h3', {}, `${name}: ${entry.pixels.toLocaleString('en')} pixels changed`), show(entry.pictures[0], 'before'), show(entry.pictures[1], 'now'))
}

function report(history) {
  const { nights, plots } = history, i = Number(get('night').value), night = nights[i], limit = Number(get('percent').value) / 100
  const entries = Object.entries(plots).map(([name, all]) => ({ name, entry: all[i] })).filter(({ entry }) => entry)
  const changed = (rows) => rows.filter(({ before, now }) => before && now && Math.abs(now / before - 1) > limit).sort((a, b) => b.now / b.before - a.now / a.before)
  // The times of a commit differ a little between its two runs. A plot has another time only if both runs of one commit took longer than both runs of the other.
  const apart = ([before, now]) => Math.min(...now) > Math.max(...before) || Math.max(...now) < Math.min(...before)
  const times = changed(entries.filter(({ entry }) => apart(entry.ms)).map(({ name, entry }) => ({ name, before: least(entry.ms[0]), now: least(entry.ms[1]) })))
  const memory = changed(entries.map(({ name, entry }) => ({ name, before: entry.mb[0], now: entry.mb[1] })))
  const looks = entries.filter(({ entry }) => entry.pictures)
  const lost = entries.filter(({ entry }) => entry.mb[0] !== null && entry.mb[1] === null)

  const link = title => { const number = title.match(/\(#(\d+)\)$/)?.[1]; return element('li', {}, number ? element('a', { href: `${SOURCE}/pull/${number}` }, title) : title) }
  const parts = [element('p', {}, `${entries.length} plots drawn. `, element('a', { href: `${SOURCE}/compare/${night.before}...${night.now}` }, 'Merged since the measurement before'), ':'), element('ul', {}, ...night.changes.map(link))]
  const add = (title, ...content) => parts.push(element('h2', {}, title), ...content)
  const slower = times.filter(({ before, now }) => now > before), faster = times.filter(({ before, now }) => now < before).reverse()
  if (slower.length) add(`Slower: ${slower.length}`, table(slower, 'ms', history))
  if (faster.length) add(`Faster: ${faster.length}`, table(faster, 'ms', history))
  if (memory.length) add(`Other graphics memory: ${memory.length}`, table(memory, 'MB', history))
  if (looks.length) add(`Other pictures: ${looks.length}`, ...looks.map(pictures))
  if (lost.length) add(`Failed to draw: ${lost.length}`, element('ul', {}, ...lost.map(({ name }) => element('li', {}, name))))
  if (parts.length === 2) parts.push(element('h2', {}, 'No plot changed.'))
  document.getElementById('report').replaceChildren(...parts)
}

function all({ nights, plots }) {
  const words = get('find').value.toLowerCase().split(/\s+/)
  const names = Object.keys(plots).filter(name => words.every(word => name.toLowerCase().includes(word))).sort()
  const last = name => plots[name].findLast(entry => entry && entry.mb[1] !== null)
  document.getElementById('all').replaceChildren(element('tr', {}, element('th', {}, 'Plot'), element('th', { class: 'number' }, 'time'), element('th', { class: 'number' }, 'graphics memory'), element('th', {}, 'time in each night')),
    ...names.filter(last).map(name => element('tr', {}, element('td', {}, name), element('td', { class: 'number' }, last(name).ms[1].length ? `${least(last(name).ms[1])} ms` : ''), element('td', { class: 'number' }, `${last(name).mb[1]} MB`), element('td', {}, graph(plots[name], nights)))))
}

const answer = await fetch(new URL('history.json', DATA)).catch(() => null)
if (!answer?.ok) document.getElementById('report').textContent = 'There is no measurement yet.'
else {
  const history = await answer.json()
  get('night').append(...history.nights.map(({ date }, i) => element('option', { value: i }, date)).reverse())
  for (const name of ['night', 'percent']) get(name).addEventListener('input', () => report(history))
  get('find').addEventListener('input', () => all(history))
  report(history)
  all(history)
}
document.forms[0].addEventListener('submit', event => event.preventDefault())
document.forms[1].addEventListener('submit', event => event.preventDefault())
