// Fills and starts the parts of the page. The text is in index.html.
import { attractor } from './attractor.js'
const $ = id => document.getElementById(id),
  root = document.documentElement

// The button at the end of the page changes the theme, and the reader's choice is kept. The three websites share it, because
// they have the same address up to the name of the package.
$('theme').onclick = () => {
  root.dataset.look = root.dataset.look === 'dark' ? 'light' : 'dark'
  try {
    localStorage.setItem('look', root.dataset.look)
  } catch {}
}
new MutationObserver(() => dispatchEvent(new Event('themechange'))).observe(root, { attributeFilter: ['data-look'] }) // the live figure takes its colours again

// The kinds of plots, and the zoom into a line of ten million points.
$('kinds').innerHTML =
  ['scatter', 'lines', 'linesegments', 'text', 'heatmap', 'image', 'surface', 'mesh', 'meshscatter', 'volume', 'voxels']
    .map(
      k =>
        `<figure>${['light', 'dark'].map(t => `<img class="${t}" loading="lazy" src="figs/kind-${k}-${t}.webp" width="720" height="540" alt="A plot of the kind ${k}">`).join('')}<figcaption>${k}</figcaption></figure>`
    )
    .join('') + '<p>WgpuMakie drew these pictures too.</p>'
lens($('lens'), [
  { file: 'zoom-1', text: 'all 100 seconds', alt: 'The whole line, with one spike', from: 0.6244, to: 0.6256 },
  { file: 'zoom-2', text: '0.12 seconds', alt: 'A wave with the spike in its middle', from: 0.499, to: 0.501 },
  { file: 'zoom-3', text: '0.2 milliseconds', alt: 'The spike is one point above twenty others' }
])

// The tabs of the editor. `data-show` is the id of the picture that a tab shows.
const tabs = [...document.querySelectorAll('[data-show]')]
for (const tab of tabs)
  tab.onclick = () => {
    for (const other of tabs) {
      other.setAttribute('aria-pressed', other === tab)
      $(other.dataset.show).hidden = other !== tab
    }
  }

// The same line at three zooms: the part between the two edges of a lens is the next picture. The axis goes from FROM to TO of
// the width of each picture, which is another one on a phone, and the spike is in the middle of the last two.
function lens(el, pictures) {
  const [FROM, TO] = matchMedia('(max-width: 599px)').matches ? [44 / 640, 620 / 640] : [44 / 1200, 1164 / 1200]
  const at = v => 1200 * (FROM + v * (TO - FROM))
  el.innerHTML = pictures
    .map(
      ({ file, text, alt, from, to }, k) =>
        `<figure>${['light', 'dark'].map(t => `<picture class="${t}"><source media="(max-width: 599px)" srcset="figs/${file.replace('zoom', 'zoom-phone')}-${t}.webp" width="1280" height="500"><img loading="lazy" src="figs/${file}-${t}.webp" width="2400" height="440" alt="${alt}"></picture>`).join('')}<figcaption>${text}</figcaption></figure>` +
        (k + 1 < pictures.length
          ? `<svg viewBox="0 0 1200 50" preserveAspectRatio="none" aria-hidden="true"><path d="M${at(from) - 1} 0H${at(to) + 1}L${at(1)} 50H${at(0)}z"/></svg>`
          : '')
    )
    .join('')
}

for (const b of document.querySelectorAll('.copy'))
  b.onclick = async () => {
    try {
      await navigator.clipboard.writeText(b.parentNode.querySelector('pre').textContent)
      b.textContent = 'Copied'
    } catch {
      b.textContent = 'Not copied'
    }
    setTimeout(() => {
      b.textContent = 'Copy'
    }, 1500)
  }

// The words of the first sentences appear one after the other when the page opens. `--k` is the place of each one.
const words = (node, k = 0) => {
  for (const child of [...node.childNodes]) {
    if (child.nodeType !== Node.TEXT_NODE) {
      k = words(child, k)
      continue
    }
    child.replaceWith(
      ...child.data
        .split(/(\s+)/)
        .filter(Boolean)
        .map(w => {
          if (!w.trim()) return w
          const el = document.createElement('span')
          el.className = 'word'
          el.style.setProperty('--k', k++)
          el.textContent = w
          return el
        })
    )
  }
  return k
}
words(document.querySelector('.lead'))

attractor($('attractor'))
