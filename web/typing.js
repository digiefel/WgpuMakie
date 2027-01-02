// The text field of the browser that takes the keyboard while the user types in a text field of a figure.
//
// Makie draws its text fields, so for the browser they are only colors: it would give the keys to the shortcuts of the webpage, and neither paste nor copy. So an
// invisible text field of the browser takes the keyboard while one of the figure is focused:
//
//     user ── é, or a pasted text ──▶ text field of the browser ── its characters ──▶ `tell(TEXT, …)` ──▶ text field of the figure
//          ── ← ────────────────────▶                           ── the key itself ──▶ `tell(KEY, …)` ───▶
//
// It holds the text that is selected in the figure, so that the browser can copy it, and nothing else.
import { KEY, TEXT, isShortcut } from './gestures.js'

// The keys that Makie knows, by what the browser would do to the text.
const BACKSPACE = 259, ENTER = 257
// Cut and paste belong to the browser, because the clipboard of Julia is that of another computer if Julia runs there. Both of them copy, because a figure can
// copy a text in a form of its own.
const CLIPBOARD = /^(key)?[xv]$/i
// These shortcuts would change the text field of the browser, which is not the text that the user sees.
const EDITING = /^key[ayz]$/i

/** Whether `message` of Julia says whether the user types: see `tell_typing!` in `web_window.jl`. */
export const isAboutTyping = message => message.length > 4 && new DataView(message.buffer, message.byteOffset).getUint32(0, true) === 0

/** Add the text field for the figure in `canvas`. */
export function openTextField(canvas, signal, tell) {
  const field = document.createElement('textarea')
  Object.assign(field, { hidden: true, tabIndex: -1, spellcheck: false, autocomplete: 'off', autocapitalize: 'off' })
  field.setAttribute('autocorrect', 'off')
  field.setAttribute('aria-label', 'Text in the figure')
  field.style.cssText = 'position: absolute; left: 0; top: 0; width: 1px; height: 1px; margin: 0; padding: 0; border: 0; opacity: 0; pointer-events: none; font-size: 16px'
  const on = (name, f, target = field) => target.addEventListener(name, f, { signal })

  // What Julia said last, and whether the user has begun a letter of several keys, such as ´ and e for é.
  let types = false, selected = '', hasBegun = false
  const update = () => {
    if (hasBegun) return
    if (!types) {
      if (document.activeElement === field) canvas.focus({ preventScroll: true })
      field.hidden = true
      return
    }
    field.hidden = false
    if (field.value !== selected) field.value = selected
    if (document.activeElement === canvas) field.focus({ preventScroll: true })
    if (document.activeElement === field) field.select()
  }
  // A click on the figure gives the keyboard to the canvas.
  on('focus', update, canvas)

  const press = key => { tell(KEY, key, 1); tell(KEY, key, 0) }
  const type = () => {
    for (const character of field.value) tell(TEXT, character.codePointAt(0))
    field.value = ''
  }
  on('input', event => {
    if (event.isComposing) return
    // Cutting deletes too, and the keyboard on the screen does so without a key.
    if (event.inputType?.startsWith('delete')) return press(BACKSPACE)
    if (event.inputType === 'insertLineBreak') { field.value = ''; return press(ENTER) }
    type()
  })
  on('compositionstart', () => { hasBegun = true })
  on('compositionend', () => { hasBegun = false; type(); update() })
  return {
    element: field,
    /** Follow a message of Julia about typing, or nothing if the figure starts anew. */
    follow(message) {
      types = message?.[4] === 1
      selected = types ? new TextDecoder().decode(message.subarray(5)) : ''
      update()
    },
    /** Whether the key of `event` belongs to the browser alone. */
    keeps: event => event.isComposing || event.key === 'Dead' || event.keyCode === 229 || isShortcut(event) && (CLIPBOARD.test(event.key) || CLIPBOARD.test(event.code)),
    /** Whether the browser may also do what it does with this key in a text field. */
    allows: event => isShortcut(event) ? !EDITING.test(event.code) : event.key.length === 1,
  }
}
