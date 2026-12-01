// When the pixels of the screen under an element change.
//
// A browser does not change the number of pixels that a canvas holds. The number that fills an
// element is its size times `devicePixelRatio`, and this ratio changes while the size stays the
// same, as when the window moves to another screen. So code that draws on a canvas reads the size
// and the ratio at each draw and keeps neither, and `onPixels` tells it when to draw again.

/**
 * Call `changed` when `element` changes its size, and when `devicePixelRatio` changes. Returns the
 * function that stops this.
 *
 * @param {Element} element
 * @param {() => void} changed
 * @returns {() => void}
 */
export function onPixels(element, changed) {
  const observer = new ResizeObserver(changed)
  observer.observe(element)
  // The query matches the current ratio alone, so a new ratio needs a new query.
  let ratio
  const follow = () => {
    ratio = matchMedia(`(resolution: ${devicePixelRatio}dppx)`)
    ratio.addEventListener('change', moved, { once: true })
  }
  const moved = () => {
    follow()
    changed()
  }
  follow()
  return () => {
    observer.disconnect()
    ratio.removeEventListener('change', moved)
  }
}
