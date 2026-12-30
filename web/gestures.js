// What the user does with the mouse, with fingers and with the keyboard, for a figure that Julia keeps up to date (`page.js`) and for a saved one (`control.js`).
//
//     browser ── a finger went down, moved, … ──▶ `listen` ──▶ `figure.shift`, `figure.zoom`: move a scene at once
//             ── the mouse moved, scrolled, … ──▶          ──▶ `figure.tell`: what a mouse does, also for fingers that act as one
//
// Fingers do the same in both:
//
//                    something that moves, such as the scene of an `Axis`     anything else, such as a 3D scene, a slider or a button
//     tap            click                                                    click
//     two taps       show everything                                          the same
//     one finger     move                                                     drag, as the left button of a mouse does
//     hold, then
//     move           drag: this draws the rectangle to zoom                   drag
//     two fingers    move and zoom. Beside each other, they stretch           move and zoom, as the right button of a mouse and a pinch do
//                    only x of an axis, and above each other only y
//
// Contents that scroll move up and down, and coast after a flick. Over them, a finger that starts sideways drags, for example a slider. While a tool of
// the bar waits for a drag, for example to select points, an axis counts as anything else.

// What `tell` gets, with the numbers of `MEANINGS` in `window.jl`.
export const MOVE = 2, BUTTON = 3, KEY = 4, TEXT = 5, INSIDE = 6, FOCUS = 7, SCROLL = 9, PINCH = 10, COMPOSE = 13
export const LEFT = 0, RIGHT = 1
/** How many pixels of a touchpad count as one step of a mouse wheel. */
const STEP = 40
/** How long a finger rests before it means something else, and the longest time between two taps, in milliseconds. */
const HOLD = 500, SECOND_TAP = 350

/**
 * Listen to the mouse and the fingers over `canvas`, and to the keyboard, until `signal` ends it. All places are in pixels of the canvas from its upper left corner.
 *
 * `figure` has these functions:
 *
 *     tell(kind, code, x, y)            the mouse or a key did something. Returns whether anything follows, so that a scroll or a key doesn't also move the webpage
 *     movable(place)                    the scene there that a finger can move, or nothing
 *     shift(scene, [right, down])       move it
 *     zoom(scene, [x, y], place)        show so many times its width and height, around a place that stays where it is
 *     coastTime(scene)                  how long the contents of a scene coast, in seconds, or 0
 *
 * While `text` is there, the user can also type in its `element`, a text field of the browser: see `typing.js`.
 *
 * Returns `coast(now)`, which moves contents that coast and says whether they go on, for each frame, and `cancel()`, which forgets the fingers.
 */
export function listen(canvas, signal, { tell, movable, shift, zoom, coastTime: coastTimeOf }, text) {
  const on = (name, f, target = canvas, capture = false) => target.addEventListener(name, f, { signal, capture, passive: false })
  const sharpness = () => canvas.width / canvas.clientWidth
  const place = event => {
    const box = canvas.getBoundingClientRect(), px = canvas.width / box.width
    return [(event.clientX - box.left) * px, (event.clientY - box.top) * px]
  }
  const isTouch = event => event.pointerType === 'touch'

  // ## The mouse
  // GLFW numbers the buttons left, right, middle.
  const press = (event, isDown) => { tell(MOVE, 0, ...place(event)); tell(BUTTON, [0, 2, 1][event.button] ?? event.button, +isDown) }
  on('contextmenu', event => event.preventDefault())
  on('wheel', event => {
    tell(MOVE, 0, ...place(event))
    const pixels = event.deltaMode === 1 ? 20 : event.deltaMode === 2 ? canvas.clientHeight : 1
    // Browsers send two fingers that move apart on a touchpad as a scroll with Ctrl held, although no key is down.
    const isPinch = event.ctrlKey && !held.has(KEYS.ControlLeft) && !held.has(KEYS.ControlRight)
    const follows = isPinch ? tell(PINCH, 0, Math.exp(-event.deltaY / 100) - 1) : tell(SCROLL, 0, (-event.deltaX * pixels) / STEP, (-event.deltaY * pixels) / STEP)
    if (follows) event.preventDefault()
  })

  // Whether the mouse or a finger is over the figure.
  let inside = false
  const enter = now => { inside = now; tell(INSIDE, +now) }
  on('pointerenter', () => enter(true))
  on('pointerleave', event => isTouch(event) || enter(false))
  // A finger leaves the canvas whenever it lifts, but the user can still want a button of the bar. So the bar stays until a touch elsewhere.
  on('pointerdown', event => { if (inside && isTouch(event) && event.target !== canvas) enter(false) }, window, true)

  // ## Fingers
  // Where one finger that moves up or down scrolls the webpage, only a movement to the side counts for the figure.
  const scrollsPage = canvas.style.touchAction === 'pan-y'
  const fingers = new Map()
  // The button that the fingers hold down, where the first finger started if it hasn't moved yet, the scene under it that moves, and what two fingers stretch.
  let down, started, scene, stretches, timer, tapped = 0
  // How fast the finger scrolls, in pixels per second, when it last moved, and for how long the contents under it coast. While they do, `coasts` is true.
  let speed = 0, moved = 0, coastTime = 0, coasts = false, stopped = false
  // A speed loses 63 % in `time` seconds.
  const slowDown = (time, now = performance.now()) => { speed *= Math.exp((moved - now) / 1000 / time); moved = now }
  const middle = () => {
    const [a, b = a] = fingers.values(), apart = [0, 1].map(i => Math.abs(a[i] - b[i]))
    // Fingers that are close together in one direction would zoom without limit there.
    return { at: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], apart: apart.map(length => Math.max(length, 20 * sharpness())), far: Math.max(Math.hypot(...apart), 1) }
  }
  const hold = button => {
    if (down === button) return
    if (down !== undefined) tell(BUTTON, down, 0)
    if (button !== undefined) { tell(MOVE, 0, ...middle().at); tell(BUTTON, button, 1) }
    down = button
  }
  const touch = event => {
    if (fingers.size === 2) return
    clearTimeout(timer)
    fingers.set(event.pointerId, place(event))
    if (fingers.size === 1) {
      stopped = coasts
      coasts = false
      speed = 0
      started = place(event)
      scene = movable(started)
      coastTime = scene ? coastTimeOf(scene) : 0
      if (scene) timer = setTimeout(() => { started = undefined; hold(LEFT) }, HOLD)
      return
    }
    started = undefined
    // The direction of the line between the fingers, within 30 degrees.
    const { apart: [x, y] } = middle()
    stretches = [x >= 0.58 * y, y >= 0.58 * x]
    hold(scene ? undefined : RIGHT)
  }
  const drag = event => {
    // The figure can start anew while a finger is down.
    if (!fingers.has(event.pointerId)) return touch(event)
    const before = middle(), at = place(event)
    if (started) {
      const [right, down] = [at[0] - started[0], at[1] - started[1]]
      // A finger is never quite still.
      if ((scrollsPage ? Math.abs(right) : Math.hypot(right, down)) < 6 * sharpness()) return
      clearTimeout(timer)
      if (coastTime && Math.abs(right) > Math.abs(down)) { scene = undefined; coastTime = 0 }
      started = undefined
      if (!scene) hold(LEFT)
      // It starts to move from here, without a jump.
      else return void fingers.set(event.pointerId, at)
    }
    fingers.set(event.pointerId, at)
    const now = middle(), by = [0, 1].map(i => now.at[i] - before.at[i]), step = before.far / now.far
    tell(MOVE, 0, ...now.at)
    if (!scene || down !== undefined) return fingers.size === 2 && tell(PINCH, 0, 1 / step - 1)
    shift(scene, by)
    slowDown(0.04)
    speed += by[1] / 0.04
    if (fingers.size === 2) zoom(scene, stretches[0] === stretches[1] ? [step, step] : [0, 1].map(i => stretches[i] ? before.apart[i] / now.apart[i] : 1), now.at)
  }
  const lift = event => {
    if (!fingers.has(event.pointerId)) return
    clearTimeout(timer)
    if (started && event.type === 'pointerup' && !stopped) {
      const isSecond = event.timeStamp - tapped < SECOND_TAP
      // A click with Ctrl shows everything.
      if (isSecond) tell(KEY, KEYS.ControlLeft, 1)
      hold(LEFT)
      hold()
      if (isSecond) tell(KEY, KEYS.ControlLeft, 0)
      tapped = isSecond ? 0 : event.timeStamp
    }
    if (!started && coastTime && down === undefined && fingers.size === 1) {
      slowDown(0.04)
      coasts = Math.abs(speed) > 50 * sharpness()
    }
    started = undefined
    hold()
    fingers.delete(event.pointerId)
  }
  on('pointerdown', event => {
    // A drag goes on outside of the canvas, and the keyboard follows a click.
    canvas.setPointerCapture(event.pointerId)
    canvas.focus({ preventScroll: true })
    isTouch(event) ? touch(event) : press(event, true)
  })
  on('pointermove', event => isTouch(event) ? drag(event) : tell(MOVE, 0, ...place(event)))
  // The webpage doesn't scroll while two fingers zoom, or a finger drags.
  on('touchmove', event => { if (event.touches.length > 1 || down !== undefined) event.preventDefault() })
  for (const name of ['pointerup', 'pointercancel']) on(name, event => isTouch(event) ? lift(event) : press(event, false))

  // ## The keyboard
  // So that the canvas can have it.
  canvas.tabIndex = 0
  canvas.style.outline = 'none'
  const held = new Set()
  const release = () => { for (const key of held) tell(KEY, key, 0); held.clear() }
  const pressKey = event => {
    const key = keyOf(event)
    if (key) { held.add(key); return tell(KEY, key, event.repeat ? 2 : 1) }
  }
  on('keydown', event => {
    const follows = pressKey(event), shortcut = isShortcut(event)
    if (event.key.length === 1 && !shortcut) tell(TEXT, event.key.codePointAt(0))
    // The browser keeps its own shortcuts, such as F5, and Tab still leaves the figure.
    if (follows && !shortcut && event.key !== 'Tab' && !/^F\d+$/.test(event.key)) event.preventDefault()
  })
  // Holding x or y limits a zoom to that direction, also before the first click on the figure. So while the mouse is over it,
  // the figure gets the keys that nothing else on the webpage takes as text.
  on('keydown', event => { if (inside && !event.target?.closest?.('canvas, input, textarea, select, [contenteditable]')) pressKey(event) }, window)
  // With `capture`, the rest of the webpage can't stop the event before it comes here, which would leave the key down.
  on('keyup', event => {
    const key = keyOf(event)
    if (!key || !held.delete(key)) return
    tell(KEY, key, 0)
    // macOS doesn't tell when a key goes up while Cmd is down.
    if (key === KEYS.MetaLeft || key === KEYS.MetaRight) release()
  }, window, true)
  if (text) on('keydown', event => {
    if (text.keeps(event)) return
    if (pressKey(event) && !text.allows(event) && event.key !== 'Tab' && !/^F\d+$/.test(event.key)) event.preventDefault()
  }, text.element)
  // When the text field takes the keyboard from the canvas or gives it back, the figure still has it.
  const takers = [canvas, ...text ? [text.element] : []]
  for (const taker of takers) {
    on('focus', event => takers.includes(event.relatedTarget) || tell(FOCUS, 1), taker)
    on('blur', event => { if (!takers.includes(event.relatedTarget)) { release(); tell(FOCUS, 0) } }, taker)
  }
  // The browser doesn't tell us of a key that goes up in another window.
  on('blur', release, window)
  signal.addEventListener('abort', () => clearTimeout(timer))
  return {
    coast(now) {
      if (!coasts) return false
      const before = speed
      slowDown(coastTime, now)
      shift(scene, [0, (before - speed) * coastTime])
      return coasts = Math.abs(speed) > 10 * sharpness()
    },
    cancel() {
      clearTimeout(timer)
      hold()
      fingers.clear()
      coasts = false
    },
  }
}

/** Whether a key is part of a shortcut, such as Ctrl + C. On Windows, AltGr counts as Ctrl and Alt, and types characters such as @. */
export const isShortcut = event => (event.ctrlKey || event.metaKey) && !event.getModifierState('AltGraph')

// The number that GLFW, and with it Makie, gives a key, by the browser's name for its place on the keyboard.
const KEYS = {
  Space: 32, Quote: 39, Comma: 44, Minus: 45, Period: 46, Slash: 47, Semicolon: 59, Equal: 61, BracketLeft: 91, Backslash: 92, BracketRight: 93, Backquote: 96,
  Escape: 256, Enter: 257, Tab: 258, Backspace: 259, Insert: 260, Delete: 261, ArrowRight: 262, ArrowLeft: 263, ArrowDown: 264, ArrowUp: 265, PageUp: 266, PageDown: 267,
  Home: 268, End: 269, CapsLock: 280, ScrollLock: 281, NumLock: 282, PrintScreen: 283, Pause: 284, NumpadDecimal: 330, NumpadDivide: 331, NumpadMultiply: 332,
  NumpadSubtract: 333, NumpadAdd: 334, NumpadEnter: 335, NumpadEqual: 336, ShiftLeft: 340, ControlLeft: 341, AltLeft: 342, MetaLeft: 343, ShiftRight: 344,
  ControlRight: 345, AltRight: 346, MetaRight: 347, ContextMenu: 348,
}
for (let i = 0; i < 26; i++) KEYS['Key' + String.fromCharCode(65 + i)] = 65 + i
for (let i = 0; i < 10; i++) { KEYS['Digit' + i] = 48 + i; KEYS['Numpad' + i] = 320 + i }
for (let i = 1; i < 25; i++) KEYS['F' + i] = 289 + i
// The keyboard on the screen of a phone gives its keys no place, only a name, which is the same for keys such as Backspace.
const keyOf = event => KEYS[event.code || event.key]
