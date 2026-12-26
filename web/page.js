// A figure in a browser that Makie keeps up to date: it draws what Julia sends, and tells Julia what the user does.
//
//     display_in_client ── bytes ──▶ page.js ── receive ──▶ core ──▶ canvas
//     receive!          ◀─ bytes ─── page.js ◀── send ───── mouse, keyboard, fingers, size
//
// Julia does everything else, such as the new limits of an axis after a zoom. `page.jl` has the other side.
import { openFigure } from './core.js'
import { onPixels } from './pixels.js'

// What happened, as numbers: see `MEANINGS` in `window.jl`. Each event has 4 numbers of 64 bits: its kind, a code, x and y.
const SCALE = 0, SIZE = 1, MOVE = 2, BUTTON = 3, KEY = 4, TEXT = 5, INSIDE = 6, FOCUS = 7, SCROLL = 9, PINCH = 10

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

/** How many pixels of a touchpad count as one step of a mouse wheel. */
const STEP = 40

/**
 * Show a figure in `element`, in place of what it holds, at the size of `element`.
 *
 * `first` has the messages that `display_in_client` gave so far. `receive` takes later ones, and `send` gets each message for `receive!`.
 * After the figure has drawn a message, `applied` gets the number of all messages so far, for `confirm!`.
 * `restart` shows another figure in the same canvas, from its first messages. It returns false if the browser has lost the graphics card, for
 * example after a reset of the card: then close this viewer and open another one. `close` ends the figure.
 *
 * @param {HTMLElement} element
 * @param {Uint8Array[]} first
 * @param {(message: Uint8Array) => void} send
 * @param {{ applied?: (count: number) => void, fail?: (message: string) => void }} [options]
 */
export async function openViewer(element, first, send, { applied = () => {}, fail = console.error } = {}) {
  const canvas = document.createElement('canvas')
  canvas.style.cssText = 'display: block; width: 100%; height: 100%; touch-action: none; outline: none'
  // So that the canvas can have the keyboard.
  canvas.tabIndex = 0
  const figure = await openFigure(canvas, { fail })
  const listening = new AbortController(), { signal } = listening

  // All events until the next frame go to Julia as one message.
  let events = [], count = 0, confirmed = 0, frame = 0, changed = false, plays = false
  const tell = (kind, code = 0, x = 0, y = 0) => { events.push(kind, code, x, y); later() }
  const later = () => { frame ||= requestAnimationFrame(show) }
  // A new size clears the canvas, so the browser draws at once with the last layout, and again when that of Julia comes.
  let fitted = ''
  const fit = () => {
    const { clientWidth, clientHeight } = element, size = `${clientWidth} ${clientHeight} ${devicePixelRatio}`
    if (!clientWidth || !clientHeight || size === fitted) return
    fitted = size
    canvas.width = Math.round(clientWidth * devicePixelRatio)
    canvas.height = Math.round(clientHeight * devicePixelRatio)
    changed = true
    tell(SCALE, 0, devicePixelRatio)
    tell(SIZE, 0, canvas.width, canvas.height)
  }
  const show = () => {
    frame = 0
    fit()
    if ((changed || plays) && count) plays = figure.draw(devicePixelRatio)
    changed = false
    if (plays) later()
    if (count > confirmed) applied(confirmed = count)
    if (events.length) send(new Uint8Array(Float64Array.from(events).buffer))
    events = []
  }
  const receive = messages => {
    // A message can still be under way when the figure closes.
    if (signal.aborted) return
    for (const message of messages) {
      // An empty description comes before one that starts anew.
      if (message.length === 4) figure.restart()
      else figure.read(message)
      count++
    }
    changed = true
    later()
  }

  // ## The user
  const on = (target, name, f, options) => target.addEventListener(name, f, { signal, ...options })
  const place = event => {
    const box = canvas.getBoundingClientRect()
    return [(event.clientX - box.left) * devicePixelRatio, (event.clientY - box.top) * devicePixelRatio]
  }
  const move = at => tell(MOVE, 0, ...at)
  // GLFW numbers the buttons left, right, middle.
  const button = (event, pressed) => tell(BUTTON, [0, 2, 1][event.button] ?? event.button, +pressed)

  const press = event => {
    // A drag goes on outside of the canvas.
    canvas.setPointerCapture(event.pointerId)
    canvas.focus({ preventScroll: true })
  }
  const isTouch = event => event.pointerType === 'touch'
  on(canvas, 'pointerdown', event => { press(event); if (!isTouch(event)) { move(place(event)); button(event, true) } })
  on(canvas, 'pointermove', event => isTouch(event) || move(place(event)))
  for (const name of ['pointerup', 'pointercancel']) on(canvas, name, event => { if (!isTouch(event)) { move(place(event)); button(event, false) } })

  // One finger that moves is the left button of a mouse, and two fingers are its right button, which pans. They also zoom, as they move
  // apart or together. Two taps in a row are a click with Ctrl held, which shows the whole axis again.
  const LEFT = 0, RIGHT = 1, fingers = new Map()
  let down, started, tapped = 0
  const middle = () => {
    const [a, b = a] = [...fingers.values()]
    return { at: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], far: Math.max(Math.hypot(a[0] - b[0], a[1] - b[1]), 1) }
  }
  const hold = pressed => {
    if (down === pressed) return
    if (down !== undefined) tell(BUTTON, down, 0)
    if (pressed !== undefined) { move(middle().at); tell(BUTTON, pressed, 1) }
    down = pressed
  }
  on(canvas, 'pointerdown', event => {
    if (!isTouch(event)) return
    fingers.set(event.pointerId, place(event))
    started = fingers.size === 1 ? place(event) : undefined
    hold(fingers.size === 2 ? RIGHT : undefined)
  })
  on(canvas, 'pointermove', event => {
    if (!isTouch(event) || !fingers.has(event.pointerId)) return
    const before = middle(), at = place(event)
    // A finger is never quite still.
    if (started && Math.hypot(at[0] - started[0], at[1] - started[1]) < 6 * devicePixelRatio) return
    if (started) hold(LEFT)
    started = undefined
    fingers.set(event.pointerId, at)
    const now = middle()
    move(now.at)
    if (fingers.size === 2) tell(PINCH, 0, now.far / before.far - 1)
  })
  const lift = event => {
    if (!isTouch(event) || !fingers.has(event.pointerId)) return
    if (started && event.type === 'pointerup') {
      const again = event.timeStamp - tapped < 350
      if (again) tell(KEY, KEYS.ControlLeft, 1)
      hold(LEFT)
      hold()
      if (again) tell(KEY, KEYS.ControlLeft, 0)
      tapped = again ? 0 : event.timeStamp
    }
    started = undefined
    hold()
    fingers.delete(event.pointerId)
  }
  on(canvas, 'pointerup', lift)
  on(canvas, 'pointercancel', lift)
  let inside = false
  const enter = now => { inside = now; tell(INSIDE, +now) }
  on(canvas, 'pointerenter', () => enter(true))
  on(canvas, 'pointerleave', () => enter(false))
  on(canvas, 'contextmenu', event => event.preventDefault())
  // Makie zooms, in Julia, so the connection delays the frame. In Chromium, with a small figure:
  //
  //     there and back     from the last scroll to the frame     frames per second, for 15 scrolls per second
  //     0 ms               11 ms                                   15
  //     50 ms              53 ms                                   16
  //     200 ms             200 ms                                  15
  //     500 ms             503 ms                                  17
  //
  // Julia sends the next changes before the browser has confirmed the ones before, so a delay doesn't lower the rate.
  on(canvas, 'wheel', event => {
    event.preventDefault()
    move(place(event))
    const pixels = event.deltaMode === 1 ? 20 : event.deltaMode === 2 ? canvas.clientHeight : 1
    // Browsers send two fingers that move apart on a touchpad as a scroll with Ctrl held, although no key is down.
    if (event.ctrlKey && !held.has(KEYS.ControlLeft) && !held.has(KEYS.ControlRight)) return tell(PINCH, 0, Math.exp(-event.deltaY / 100) - 1)
    tell(SCROLL, 0, (-event.deltaX * pixels) / STEP, (-event.deltaY * pixels) / STEP)
  }, { passive: false })

  const held = new Set()
  const release = () => { for (const key of held) tell(KEY, key, 0); held.clear() }
  const pressKey = event => {
    const key = KEYS[event.code]
    if (key) { held.add(key); tell(KEY, key, event.repeat ? 2 : 1) }
  }
  on(canvas, 'keydown', event => {
    pressKey(event)
    // On Windows, AltGr counts as Ctrl and Alt, and types characters such as @.
    const shortcut = (event.ctrlKey || event.metaKey) && !event.getModifierState('AltGraph')
    if (event.key.length === 1 && !shortcut) tell(TEXT, event.key.codePointAt(0))
    // The browser keeps its own shortcuts, such as F5, and Tab still leaves the figure.
    if (!shortcut && event.key !== 'Tab' && !/^F\d+$/.test(event.key)) event.preventDefault()
  })
  // Holding x or y limits a zoom to that direction, also before the first click on the figure. So while the mouse is over it,
  // the figure gets the keys that nothing else on the webpage takes as text.
  on(window, 'keydown', event => {
    if (inside && !event.target?.closest?.('canvas, input, textarea, select, [contenteditable]')) pressKey(event)
  })
  // With `capture`, the rest of the webpage can't stop the event before it comes here, which would leave the key down.
  on(window, 'keyup', event => {
    const key = KEYS[event.code]
    if (!key || !held.delete(key)) return
    tell(KEY, key, 0)
    // macOS doesn't tell when a key goes up while Cmd is down.
    if (key === KEYS.MetaLeft || key === KEYS.MetaRight) release()
  }, { capture: true })
  on(canvas, 'focus', () => tell(FOCUS, 1))
  on(canvas, 'blur', () => { release(); tell(FOCUS, 0) })
  // The browser doesn't tell us of a key that goes up in another window.
  on(window, 'blur', release)

  element.replaceChildren(canvas)
  fit()
  receive(first)
  const stop = onPixels(element, later)
  return {
    receive,
    restart(first) {
      if (signal.aborted || figure.isLost()) return false
      figure.restart()
      count = confirmed = 0
      fitted = ''
      receive(first)
      return true
    },
    close() {
      stop()
      listening.abort()
      cancelAnimationFrame(frame)
      figure.close()
      canvas.remove()
      // WebKit keeps the memory of a canvas for long after JavaScript let go of it, unless it has no pixels.
      canvas.width = canvas.height = 0
    },
  }
}
