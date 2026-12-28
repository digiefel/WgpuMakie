// The program of a demo, as the file that made its figure. Each parameter of the animation, such as `now.pressure`, can be lit up.
const PARTS = /(#.*$)|("(?:[^"\\]|\\.)*")|(?<![\w.])(\d[\d_]*(?:\.\d+)?(?:[ef][-+]?\d+)?)|\bnow\.(\w+)|\b(function|end|for|in|if|else|return|const|using|do|isa)\b|(@?[A-Za-z_]\w*[!]?)(?=\.?\()/gm
const KINDS = ['comment', 'string', 'number', 'parameter', 'keyword', 'call']

/**
 * Show the file `name` in `el`. `light(name)` lights up a parameter and scrolls to where the program uses it, unless the program is below
 * the figure: then the slider that the reader moves would leave the window.
 */
export async function showProgram(el, name) {
  const text = await (await fetch(name)).text()
  let words
  for (const line of text.trimEnd().split('\n')) {
    // The comments between the functions are text: a line that is indented begins a new one, such as an item of a list.
    const said = line.match(/^#( +|$)(?!#)(.*)/)
    if (said) {
      if (!said[2]) { words = undefined; continue }
      const begins = /^\d\. /.test(said[2])
      if (!words || begins) { words = document.createElement('p'); words.classList.toggle('item', begins); el.append(words) }
      words.append((words.textContent ? ' ' : '') + said[2])
      continue
    }
    words = undefined
    const row = document.createElement('div')
    // A comment that begins with ## is one inside of a function.
    const shown = line.replace(/^(\s*)## /, '$1# ')
    let at = 0
    for (const found of shown.matchAll(PARTS)) {
      const kind = found.slice(1).findIndex(Boolean), part = document.createElement('span')
      row.append(shown.slice(at, found.index))
      part.className = KINDS[kind]; part.textContent = found[0]
      if (KINDS[kind] === 'parameter') part.dataset.name = found[4]
      row.append(part)
      at = found.index + found[0].length
    }
    row.append(shown.slice(at))
    row.style.setProperty('--in', `${shown.length - shown.trimStart().length}ch`)
    if (/^# ## /.test(shown)) { row.className = 'part'; row.textContent = shown.slice(5) }
    el.append(row)
  }
  const program = {
    chosen: () => {},
    light(name, scrolls = true) {
      let first
      for (const part of el.querySelectorAll('.parameter')) {
        const on = part.dataset.name === name
        part.classList.toggle('on', on)
        part.closest('.code > div').classList.toggle('on', on)
        // `count` is in many places, and what it does begins in `move`.
        if (on) first ??= part
      }
      for (const row of el.children) if (name && !row.classList.contains('on')) row.classList.toggle('on', new RegExp(`\\b${name} =`).test(row.textContent)); else if (!name) row.classList.remove('on')
      first ??= el.querySelector('.on')
      if (!first || !scrolls || !name || innerWidth < 900) return
      const { top, bottom } = first.getBoundingClientRect()
      if (top < 90 || bottom > innerHeight - 60) first.scrollIntoView({ block: 'center', behavior: 'smooth' })
    },
  }
  el.addEventListener('pointerover', event => program.chosen(event.target.dataset?.name))
  el.addEventListener('pointerleave', () => program.chosen())
  return program
}
