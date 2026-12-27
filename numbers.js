// Numbers in the code of the start page that the reader can change: `<input class="number" data-least="60" data-most="900" data-step="5">`.
import { between } from './helpers.js'

/**
 * Let the reader change the number in `field`: drag it sideways, press the arrow keys, or click it and type. `change(value, isHeld)` gets each new number,
 * and `isHeld` is true while the reader drags. The number stays between the least and the most.
 */
export function changeNumber(field, change) {
  const least = Number(field.dataset.least), most = Number(field.dataset.most), step = Number(field.dataset.step), digits = (field.dataset.step.split('.')[1] ?? '').length
  let value = Number(field.value), from
  const show = () => { field.value = value.toFixed(digits); fit() }
  const fit = () => { field.style.width = `${Math.max(field.value.length, 1)}ch` }
  const set = (next, isHeld) => { value = between(Math.round(next / step) * step, least, most); show(); change(value, isHeld) }
  const take = () => { const next = parseFloat(field.value.replace(',', '.')); if (Number.isFinite(next) && next !== value) set(next, false); else show() }

  // A press alone doesn't put the cursor in the field, since it may become a drag.
  field.addEventListener('mousedown', e => { if (document.activeElement !== field) e.preventDefault() })
  field.addEventListener('pointerdown', e => {
    if (e.button || document.activeElement === field) return
    field.setPointerCapture(e.pointerId)
    from = { x: e.clientX, value, moved: false }
  })
  field.addEventListener('pointermove', e => {
    if (!from || (!from.moved && Math.abs(e.clientX - from.x) < 4)) return
    from.moved = true
    // The whole range is 300 pixels wide.
    set(from.value + (e.clientX - from.x) / 300 * (most - least), true)
  })
  field.addEventListener('pointerup', () => { if (from?.moved) change(value, false); else if (from) { field.focus({ preventScroll: true }); field.select() } from = undefined })
  // The browser takes the finger over to scroll.
  field.addEventListener('pointercancel', () => { if (from?.moved) change(value, false); from = undefined })
  field.addEventListener('touchstart', e => e.stopPropagation(), { passive: true })

  field.addEventListener('input', fit)
  field.addEventListener('blur', take)
  field.addEventListener('keydown', e => {
    e.stopPropagation()
    if (e.key === 'Enter') { take(); field.select() }
    if (e.key === 'Escape') { show(); field.blur() }
    if (e.key === 'ArrowUp' || e.key === 'ArrowDown') { e.preventDefault(); set(value + (e.key === 'ArrowUp' ? step : -step), false) }
  })
  fit()
}
