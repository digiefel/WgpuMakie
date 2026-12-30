// The text field of the browser that takes the keyboard while the user types in a text field of a figure.
//
// Makie draws its text fields, so for the browser they are only colors. But one key press doesn't always give one character: ´ and then e give é, an input method
// makes a Japanese word from many letters, and an emoji comes from a list without any key. The browser does all this for its own text fields alone.
// So while a text field of the figure has the keyboard, an invisible one of the browser lies over its cursor:
//
//     user ── ´, e ──▶ text field of the browser ── é ──────────────▶ `tell(TEXT, …)` ──▶ text field of the figure
//          ── ← ─────▶                           ── the key itself ──▶ `tell(KEY, …)` ───▶
//
// It holds the text that is selected in the figure, so that the browser can copy it, and nothing else. Julia draws the text that the user composes: see `typing.jl`.
import { COMPOSE, KEY, TEXT, isShortcut } from './gestures.js'

// The keys that Makie knows, by what the browser would do to the text.
const BACKSPACE = 259, ENTER = 257
// Cut and paste belong to the browser, because the clipboard of Julia is that of another computer if Julia runs there. Both of them copy, because a figure can
// copy a text in a form of its own.
const CLIPBOARD = /^(key)?[xv]$/i
// These shortcuts would change the text field of the browser, which is not the text that the user sees.
const EDITING = /^key[ayz]$/i

/** Whether `message` of Julia says where the user types: see `typing.jl`. */
export const isAboutTyping = message => message.length >= 16 && new DataView(message.buffer, message.byteOffset).getUint32(0, true) === 0

/** Add the text field for the figure in `canvas`. */
export function openTextField(canvas, signal, tell) {
  const field = document.createElement('textarea')
  Object.assign(field, { hidden: true, tabIndex: -1, spellcheck: false, autocomplete: 'off', autocapitalize: 'off' })
  field.setAttribute('autocorrect', 'off')
  field.setAttribute('aria-label', 'Text in the figure')
  field.style.cssText = 'position: absolute; box-sizing: content-box; margin: 0; padding: 0; border: 0; outline: 0; resize: none; overflow: hidden; white-space: pre; width: 1px; opacity: 0; pointer-events: none'
  const on = (name, f, target = field) => target.addEventListener(name, f, { signal })

  // Where the cursor is and what is selected, as Julia said last, and whether several keys are making up a text.
  let place = { height: 0 }, selected = '', composes = false
  const update = () => {
    if (composes) return
    const { x, y, height } = place, hasFocus = document.activeElement === field
    if (!height) {
      if (hasFocus) canvas.focus({ preventScroll: true })
      field.hidden = true
      return
    }
    field.hidden = false
    // The list of an input method opens at the cursor.
    Object.assign(field.style, { left: `${canvas.offsetLeft + x}px`, top: `${canvas.offsetTop + y}px`, height: `${height}px`, fontSize: `${height}px` })
    if (field.value !== selected) field.value = selected
    if (document.activeElement === canvas) field.focus({ preventScroll: true })
    if (document.activeElement === field) field.select()
  }
  // A click on the figure gives the keyboard to the canvas.
  on('focus', update, canvas)

  const press = key => { tell(KEY, key, 1); tell(KEY, key, 0) }
  const send = kind => { for (const character of field.value) tell(kind, character.codePointAt(0)) }
  const type = () => { send(TEXT); field.value = '' }
  on('input', event => {
    if (event.isComposing) { tell(COMPOSE); return send(COMPOSE) }
    // Cutting deletes too, and the keyboard of a phone does so without a key.
    if (event.inputType?.startsWith('delete')) return press(BACKSPACE)
    if (event.inputType === 'insertLineBreak') { field.value = ''; return press(ENTER) }
    type()
  })
  on('compositionstart', () => { composes = true })
  on('compositionend', () => { composes = false; tell(COMPOSE); type(); update() })
  return {
    element: field,
    /** Follow a message of Julia about typing, or nothing if the figure starts anew. */
    follow(message) {
      if (message) {
        const numbers = new DataView(message.buffer, message.byteOffset)
        place = { x: numbers.getFloat32(4, true), y: numbers.getFloat32(8, true), height: numbers.getFloat32(12, true) }
        selected = new TextDecoder().decode(message.subarray(16))
      } else place = { height: 0 }
      update()
    },
    /** Whether the key of `event` belongs to the browser alone. */
    keeps: event => event.isComposing || event.key === 'Dead' || event.keyCode === 229 || isShortcut(event) && (CLIPBOARD.test(event.key) || CLIPBOARD.test(event.code)),
    /** Whether the browser may also do what it does with this key in a text field. */
    allows: event => isShortcut(event) ? !EDITING.test(event.code) : event.key.length === 1,
  }
}
