// Tell the core where the mouse and the fingers are. `gestures.jl` decides what that means, for a figure that Julia keeps up to date and for a saved one.
// Everything that depends on the browser is here: how it reports the pointers, the scrolls and the time.

// The kinds of events, with the numbers of `gestures.jl`.
export const MOVE = 2, BUTTON = 3, KEY = 4, SCROLL = 9, PINCH = 10, TOUCH = 14, DRAG = 15, LIFT = 16, CANCEL = 17, REST = 18
/** How many pixels of a touchpad count as one step of a mouse wheel. */
const STEP = 40

/**
 * Listen to the mouse and the fingers over `element`, which `canvas` fills, until `signal` ends it.
 *
 * `tell(kind, code, x, y, time)` gets each event, for `user` of `openFigure`. The place is in pixels of the canvas. It returns whether anything follows
 * from the event. If nothing follows from a scroll, the webpage scrolls. `isPinch` says whether a scroll comes from two fingers on a touchpad.
 */
export function listen(element, canvas, signal, tell, isPinch = event => event.ctrlKey) {
  const on = (name, f) => element.addEventListener(name, f, { signal, passive: false })
  const at = (kind, code, event) => {
    const box = canvas.getBoundingClientRect(), px = canvas.width / box.width
    return tell(kind, code, (event.clientX - box.left) * px, (event.clientY - box.top) * px, event.timeStamp / 1000)
  }
  // The keys that are down, as `gestures.jl` counts them.
  const keys = event => event.ctrlKey + 2 * event.shiftKey + 4 * event.altKey
  const isTouch = event => event.pointerType === 'touch'
  // GLFW numbers the buttons left, right, middle.
  const press = (event, isDown) => { at(MOVE, keys(event), event); tell(BUTTON, [0, 2, 1][event.button] ?? event.button, +isDown, 0, event.timeStamp / 1000) }
  on('pointerdown', event => {
    // A drag goes on outside of the element.
    element.setPointerCapture(event.pointerId)
    if (!isTouch(event)) return press(event, true)
    at(TOUCH, event.pointerId, event)
    // A finger that has rested for half a second means something else: see `HOLD`.
    setTimeout(() => signal.aborted || tell(REST), 510)
  })
  on('pointermove', event => at(...isTouch(event) ? [DRAG, event.pointerId] : [MOVE, keys(event)], event))
  on('pointerup', event => isTouch(event) ? at(LIFT, event.pointerId, event) : press(event, false))
  on('pointercancel', event => isTouch(event) ? tell(CANCEL) : press(event, false))
  on('contextmenu', event => event.preventDefault())
  on('wheel', event => {
    at(MOVE, keys(event), event)
    const pixels = event.deltaMode === 1 ? 20 : event.deltaMode === 2 ? canvas.clientHeight : 1
    // Browsers send two fingers that move apart on a touchpad as a scroll with Ctrl held, although no key is down.
    const follows = isPinch(event) ? tell(PINCH, 0, Math.exp(-event.deltaY / 100) - 1) : tell(SCROLL, 0, (-event.deltaX * pixels) / STEP, (-event.deltaY * pixels) / STEP)
    if (follows) event.preventDefault()
  })
}

// The number that GLFW, and with it Makie, gives a key, by the browser's name for its place on the keyboard.
export const KEYS = {
  Space: 32, Quote: 39, Comma: 44, Minus: 45, Period: 46, Slash: 47, Semicolon: 59, Equal: 61, BracketLeft: 91, Backslash: 92, BracketRight: 93, Backquote: 96,
  Escape: 256, Enter: 257, Tab: 258, Backspace: 259, Insert: 260, Delete: 261, ArrowRight: 262, ArrowLeft: 263, ArrowDown: 264, ArrowUp: 265, PageUp: 266, PageDown: 267,
  Home: 268, End: 269, CapsLock: 280, ScrollLock: 281, NumLock: 282, PrintScreen: 283, Pause: 284, NumpadDecimal: 330, NumpadDivide: 331, NumpadMultiply: 332,
  NumpadSubtract: 333, NumpadAdd: 334, NumpadEnter: 335, NumpadEqual: 336, ShiftLeft: 340, ControlLeft: 341, AltLeft: 342, MetaLeft: 343, ShiftRight: 344,
  ControlRight: 345, AltRight: 346, MetaRight: 347, ContextMenu: 348,
}
for (let i = 0; i < 26; i++) KEYS['Key' + String.fromCharCode(65 + i)] = 65 + i
for (let i = 0; i < 10; i++) { KEYS['Digit' + i] = 48 + i; KEYS['Numpad' + i] = 320 + i }
for (let i = 1; i < 25; i++) KEYS['F' + i] = 289 + i

/**
 * Keep track of the keys that are down, until `signal` ends it. `press` takes the event of a key that goes down, and `release` lets go of all keys. `tell(KEY, key, x)`
 * gets each key: `x` is 1 if it went down, 2 if it stays down, and 0 if it went up.
 */
export function listenToKeys(signal, tell) {
  const held = new Set()
  const release = () => { for (const key of held) tell(KEY, key, 0); held.clear() }
  const press = event => {
    const key = KEYS[event.code]
    if (key) { held.add(key); return tell(KEY, key, event.repeat ? 2 : 1) }
  }
  // With `capture`, the rest of the webpage can't stop the event before it comes here, which would leave the key down.
  addEventListener('keyup', event => {
    const key = KEYS[event.code]
    if (!key || !held.delete(key)) return
    tell(KEY, key, 0)
    // macOS doesn't tell when a key goes up while Cmd is down.
    if (key === KEYS.MetaLeft || key === KEYS.MetaRight) release()
  }, { signal, capture: true })
  // The browser doesn't tell us of a key that goes up in another window.
  addEventListener('blur', release, { signal })
  return { held, press, release }
}
