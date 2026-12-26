// The gallery of the demos: figures and recordings that move while they can be seen, and buttons for those who can't scroll sideways.
import { still } from './helpers.js'
import { drawCards } from './gallery-cards.js'
// The demos, from the folders in `demos`: `scripts/write-lists.mjs` writes them.
import { DEMOS } from './figures/demos.js'

/** The card of a demo is a link with a picture. A demo with the file `card.js` also has a figure, which takes the picture's place, and one with `card.mp4` a recording. */
function cardOf({ name, title, files }) {
  const card = document.createElement('a'), folder = `demos/${name}`, picture = `${folder}/card.webp`
  card.className = 'demo'
  card.href = `${folder}/`
  card.innerHTML = '<span class="frame"></span><b></b>'
  card.querySelector('b').textContent = title
  card.querySelector('.frame').innerHTML = files.includes('card.mp4')
    ? `<video poster="${picture}" muted loop playsinline preload="none" aria-hidden="true"><source src="${folder}/card.mp4" type="video/mp4"><source src="${folder}/card.webm" type="video/webm"></video>`
    : `<img src="${picture}" alt="" loading="lazy">${files.includes('card.js') ? `<canvas data-demo="${name}" aria-hidden="true"></canvas>` : ''}`
  return card
}

export function demos(section) {
  const row = section.querySelector('.demos'), [before, after] = section.querySelectorAll('.turns button'), cards = DEMOS.map(cardOf)
  row.append(...cards)
  // When a browser refuses to play, for example to save power, the first picture stays.
  const plays = new IntersectionObserver(entries => { for (const { target, isIntersecting } of entries) isIntersecting ? target.play().catch(() => {}) : target.pause() }, { threshold: 0.3 })
  if (!still) for (const video of row.querySelectorAll('video')) plays.observe(video)
  const go = k => row.scrollTo({ left: cards[k].offsetLeft - cards[0].offsetLeft, behavior: still ? 'auto' : 'smooth' })
  // One mark for each demo.
  const marks = cards.map((card, k) => { const mark = document.createElement('button'); mark.ariaLabel = card.textContent; mark.addEventListener('click', () => go(k)); return mark })
  section.querySelector('.marks').append(...marks)
  let middle = 0
  before.addEventListener('click', () => go(Math.max(middle - 1, 0)))
  after.addEventListener('click', () => go(Math.min(middle + 1, cards.length - 1)))
  const show = () => {
    middle = Math.round(row.scrollLeft / (cards[1].offsetLeft - cards[0].offsetLeft))
    cards.forEach((card, k) => { card.classList.toggle('now', k === middle); marks[k].classList.toggle('now', k === middle) })
    before.disabled = middle === 0; after.disabled = middle === cards.length - 1
  }
  row.addEventListener('scroll', show, { passive: true })
  addEventListener('resize', show)
  show()
  return drawCards(section, cards)
}
