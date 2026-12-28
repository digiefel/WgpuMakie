// A figure in a browser that Makie keeps up to date: it draws what Julia sends, and tells Julia what the user does.
//
//     send     ── bytes ──▶ page.js ── receive ──▶ core ──▶ canvas
//     receive! ◀─ bytes ─── page.js ◀── send ───── mouse, keyboard, fingers, size
//
// Julia does everything else, such as the new limits of an axis after a zoom. `page.jl` has the other side. Only when fingers move an axis, the core shows
// it at once, before the answer of Julia: see `move.jl`.
import { openFigure } from './core.js'
import { onPixels } from './pixels.js'

// What happened, as numbers: see `MEANINGS` in `window.jl`. Each event has 4 numbers of 64 bits: its kind, a code, x and y.
const SCALE = 0, SIZE = 1, MOVE = 2, BUTTON = 3, KEY = 4, TEXT = 5, INSIDE = 6, FOCUS = 7, SCROLL = 9, PINCH = 10, SHIFT = 11, ZOOM = 12, STEPS = 13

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
 * `first` has the messages that the `send` of the `WgpuMakie.Screen` got so far. `receive` takes later ones, and `send` gets each message for `receive!`.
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
  let events = [], step = 0, told = 0, count = 0, confirmed = 0, frame = 0, changed = false, plays = false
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
    tell(SCALE, 0, devicePixelRatio, +matchMedia('(prefers-reduced-motion: reduce)').matches)
    tell(SIZE, 0, canvas.width, canvas.height)
  }
  const show = () => {
    frame = 0
    fit()
    if (coasts) coast(performance.now())
    if ((changed || plays) && count) plays = figure.draw(devicePixelRatio)
    changed = false
    if (plays || coasts) later()
    if (count > confirmed) applied(confirmed = count)
    if (step > told) events.push(STEPS, told = step, 0, 0)
    if (events.length) send(new Uint8Array(Float64Array.from(events).buffer))
    events = []
  }
  const receive = messages => {
    // A message can still be under way when the figure closes.
    if (signal.aborted) return
    for (const message of messages) {
      // An empty description comes before one that starts anew.
      if (message.length === 4) { figure.restart(); axis = coastTime = 0; coasts = false }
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

  // ## Fingers
  //
  //                    axis, or contents that scroll                    anything else, such as a 3D axis, a slider or a button
  //     tap            click                                            click
  //     two taps       shows everything, as a click with Ctrl does      the same
  //     one finger     moves                                            drags, as the left button of a mouse does
  //     hold, then
  //     move           drags: Makie draws its rectangle to zoom         drags
  //     two fingers    move and zoom. Beside each other, they           move and zoom, as the right button of a mouse and a scroll do
  //                    stretch only x, and above each other only y
  //
  // Contents that scroll move up and down, and coast after a flick. Over them, a finger that starts sideways drags, for example a slider.
  // While a tool of the bar waits for a drag, for example to select points, an axis counts as anything else.
  const LEFT = 0, RIGHT = 1, HOLD = 500, fingers = new Map()
  // The button that the fingers hold down, where and when the first finger started if it hasn't moved yet, and the axis under it, or 0.
  let down, started, axis = 0, directions, timer, tapped = 0
  // How fast the finger scrolls, in pixels per second, when it last moved, and for how long the contents under it coast. While they do, `coasts` is true.
  let speed = 0, moved = 0, coastTime = 0, coasts = false, stopped = false
  // Move contents that coast by as much as they cover until `now`, in milliseconds. A touch stops them, and presses nothing.
  const coast = now => {
    const slower = speed * Math.exp((moved - now) / 1000 / coastTime), by = [0, (speed - slower) * coastTime]
    figure.shift(++step, axis, by)
    tell(SHIFT, axis, ...by)
    speed = slower
    moved = now
    coasts = Math.abs(speed) > 10 * devicePixelRatio
    changed = true
  }
  const middle = () => {
    const [a, b = a] = [...fingers.values()]
    // Fingers that are close together in one direction would zoom without limit there.
    const apart = [0, 1].map(i => Math.max(Math.abs(a[i] - b[i]), 20 * devicePixelRatio))
    return { at: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], apart, far: Math.max(Math.hypot(a[0] - b[0], a[1] - b[1]), 1) }
  }
  const hold = pressed => {
    if (down === pressed) return
    if (down !== undefined) tell(BUTTON, down, 0)
    if (pressed !== undefined) { move(middle().at); tell(BUTTON, pressed, 1) }
    down = pressed
  }
  const moveAxis = (before, now) => {
    const by = [0, 1].map(i => now.at[i] - before.at[i])
    move(now.at)
    figure.shift(++step, axis, by)
    tell(SHIFT, axis, ...by)
    const time = performance.now()
    speed = speed * Math.exp((moved - time) / 40) + by[1] / 0.04
    moved = time
    if (fingers.size === 2) {
      const shown = directions === 'both' ? [before.far / now.far, before.far / now.far] : [0, 1].map(i => i === directions ? before.apart[i] / now.apart[i] : 1)
      figure.zoom(++step, axis, shown, now.at)
      tell(ZOOM, axis, ...shown)
    }
    changed = true
  }
  on(canvas, 'pointerdown', event => {
    if (!isTouch(event) || fingers.size === 2) return
    clearTimeout(timer)
    fingers.set(event.pointerId, place(event))
    if (fingers.size === 1) {
      stopped = coasts
      coasts = false
      speed = 0
      started = place(event)
      axis = figure.movable(started)
      coastTime = axis && figure.coastTime(axis)
      if (axis) timer = setTimeout(() => { started = undefined; hold(LEFT) }, HOLD)
      return
    }
    started = undefined
    // The direction of the line between the fingers, within 30 degrees.
    const [a, b] = [...fingers.values()], [x, y] = [0, 1].map(i => Math.abs(a[i] - b[i]))
    directions = y < 0.58 * x ? 0 : x < 0.58 * y ? 1 : 'both'
    hold(axis ? undefined : RIGHT)
  })
  on(canvas, 'pointermove', event => {
    if (!isTouch(event) || !fingers.has(event.pointerId)) return
    const before = middle(), at = place(event)
    if (started) {
      // A finger is never quite still.
      if (Math.hypot(at[0] - started[0], at[1] - started[1]) < 6 * devicePixelRatio) return
      clearTimeout(timer)
      if (coastTime && Math.abs(at[0] - started[0]) > Math.abs(at[1] - started[1])) axis = coastTime = 0
      started = undefined
      if (!axis) hold(LEFT)
      // An axis starts to move from here, without a jump.
      else return void fingers.set(event.pointerId, at)
    }
    fingers.set(event.pointerId, at)
    const now = middle()
    if (axis && down === undefined) return moveAxis(before, now)
    move(now.at)
    if (fingers.size === 2) tell(PINCH, 0, now.far / before.far - 1)
  })
  const lift = event => {
    if (!isTouch(event) || !fingers.has(event.pointerId)) return
    clearTimeout(timer)
    if (started && event.type === 'pointerup' && !stopped) {
      const again = event.timeStamp - tapped < 350
      if (again) tell(KEY, KEYS.ControlLeft, 1)
      hold(LEFT)
      hold()
      if (again) tell(KEY, KEYS.ControlLeft, 0)
      tapped = again ? 0 : event.timeStamp
    }
    if (!started && coastTime && down === undefined && fingers.size === 1) {
      const now = performance.now()
      speed *= Math.exp((moved - now) / 40)
      moved = now
      coasts = Math.abs(speed) > 50 * devicePixelRatio
      later()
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
  on(canvas, 'pointerleave', event => isTouch(event) || enter(false))
  // A finger leaves the canvas whenever it lifts, but the user can still want a button of the bar. So the bar stays until a touch elsewhere.
  on(window, 'pointerdown', event => { if (inside && isTouch(event) && event.target !== canvas) enter(false) }, { capture: true })
  on(canvas, 'contextmenu', event => event.preventDefault())
  // A scroll zooms in Julia, so the connection delays the frame. In Chromium, with a small figure:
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
      count = confirmed = axis = 0
      fitted = ''
      receive(first)
      return true
    },
    close() {
      stop()
      clearTimeout(timer)
      listening.abort()
      cancelAnimationFrame(frame)
      figure.close()
      canvas.remove()
      // WebKit keeps the memory of a canvas for long after JavaScript let go of it, unless it has no pixels.
      canvas.width = canvas.height = 0
    },
  }
}
