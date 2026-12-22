// How a page opens: first the squares and the lines, then the drawings, and the text last. The stylesheet draws the lines and
// writes the text, and starts the text after the time `--words`. A page with a live figure sets that time here, because the
// text has to wait until the viewer is loaded and the figure is nearly drawn.
//
//     0 s        0.4 s        0.9 s        2 s                     3.3 s
//     lines ───▶ star ──────▶ plots ─────▶ titles ──▶ headline ──▶ sentences, buttons
const LONGEST = 4000 // the text appears after this time even if the viewer is still loading, in milliseconds

/** Returns a function that lets the text of `hero` start at a time, which is on the clock of `performance.now()`. `born` is when the page opened. */
export function makeText(hero, born) {
  let done = 0
  const set = wait => hero.style.setProperty('--words', wait + 'ms')
  return time => {
    const wait = Math.round(Math.min(LONGEST, time - born))
    set(wait)
    clearTimeout(done)
    done = setTimeout(set, born + wait + 3000 - performance.now(), 0) // text that is added later appears at once
    return born + wait
  }
}
