// A figure in a browser that Makie keeps up to date: it draws what Julia sends, and tells Julia what the user does.
//
//     display_in_client ── bytes ──▶ page.js ── receive ──▶ core ──▶ canvas
//     receive!          ◀─ bytes ─── page.js ◀── send ───── mouse, keyboard, fingers, size
//
// Julia does everything else, such as the new limits of an axis after a zoom. `page.jl` has the other side. Only when fingers move an axis, the core shows
// it at once, before the answer of Julia: see `move.jl`. `gestures.js` decides what the fingers mean.
import { openFigure } from './core.js'
import { KEY, KEYS, listen, listenToKeys } from './gestures.js'
import { onPixels } from './pixels.js'

// What happened, as numbers: see `MEANINGS` in `window.jl`. Each event has 4 numbers of 64 bits: its kind, a code, x and y.
// `gestures.js` has those of the mouse and the keyboard.
const SCALE = 0, SIZE = 1, TEXT = 5, INSIDE = 6, FOCUS = 7, SHIFT = 11, ZOOM = 12, STEPS = 13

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
  let events = [], step = 0, told = 0, count = 0, confirmed = 0, frame = 0, changed = false, plays = false
  const tell = (kind, code = 0, x = 0, y = 0) => { events.push(kind, code, x, y); later(); return true }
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
    const coasts = coast(performance.now())
    if ((changed || plays) && count) plays = figure.draw(devicePixelRatio)
    changed = false
    if (plays || coasts) later()
    if (count > confirmed) applied(confirmed = count)
    if (step > told) events.push(STEPS, told = step, 0, 0)
    if (events.length) send(new Uint8Array(Float64Array.from(events).buffer))
    events = []
  }
  // Another figure has nothing of what the fingers hold.
  const restart = () => { cancel(); figure.restart() }
  const receive = messages => {
    // A message can still be under way when the figure closes.
    if (signal.aborted) return
    for (const message of messages) {
      // An empty description comes before one that starts anew.
      if (message.length === 4) restart()
      else figure.read(message)
      count++
    }
    changed = true
    later()
  }

  // ## The user
  const on = (target, name, f, options) => target.addEventListener(name, f, { signal, ...options })
  // So that the keyboard follows a click.
  on(canvas, 'pointerdown', () => canvas.focus({ preventScroll: true }))
  let inside = false
  const enter = now => { inside = now; tell(INSIDE, +now) }
  on(canvas, 'pointerenter', () => enter(true))
  on(canvas, 'pointerleave', event => event.pointerType === 'touch' || enter(false))
  // A finger leaves the canvas whenever it lifts, but the user can still want a button of the bar. So the bar stays until a touch elsewhere.
  on(window, 'pointerdown', event => { if (inside && event.pointerType === 'touch' && event.target !== canvas) enter(false) }, { capture: true })
  // A scroll zooms in Julia, so the connection delays the frame. In Chromium, with a small figure:
  //
  //     there and back     from the last scroll to the frame     frames per second, for 15 scrolls per second
  //     0 ms               11 ms                                   15
  //     50 ms              53 ms                                   16
  //     200 ms             200 ms                                  15
  //     500 ms             503 ms                                  17
  //
  // Julia sends the next changes before the browser has confirmed the ones before, so a delay doesn't lower the rate.
  const { coast, cancel } = listen(canvas, canvas, signal, {
    tell,
    movable: figure.movable,
    coastTime: figure.coastTime,
    // The core shows each step at once, and Julia takes the same one later.
    shift(scene, by) { figure.shift(++step, scene, by); tell(SHIFT, scene, ...by); changed = true },
    zoom(scene, steps, at) { figure.zoom(++step, scene, steps, at); tell(ZOOM, scene, ...steps); changed = true },
    // A click with Ctrl shows everything.
    tap(click, isSecond) {
      if (isSecond) tell(KEY, KEYS.ControlLeft, 1)
      click()
      if (isSecond) tell(KEY, KEYS.ControlLeft, 0)
    },
    isPinch: event => event.ctrlKey && !held.has(KEYS.ControlLeft) && !held.has(KEYS.ControlRight),
  })
  // After a flick, contents coast.
  on(canvas, 'pointerup', later)
  const { held, press, release } = listenToKeys(signal, tell)
  on(canvas, 'keydown', event => {
    press(event)
    // On Windows, AltGr counts as Ctrl and Alt, and types characters such as @.
    const shortcut = (event.ctrlKey || event.metaKey) && !event.getModifierState('AltGraph')
    if (event.key.length === 1 && !shortcut) tell(TEXT, event.key.codePointAt(0))
    // The browser keeps its own shortcuts, such as F5, and Tab still leaves the figure.
    if (!shortcut && event.key !== 'Tab' && !/^F\d+$/.test(event.key)) event.preventDefault()
  })
  // Holding x or y limits a zoom to that direction, also before the first click on the figure. So while the mouse is over it,
  // the figure gets the keys that nothing else on the webpage takes as text.
  on(window, 'keydown', event => {
    if (inside && !event.target?.closest?.('canvas, input, textarea, select, [contenteditable]')) press(event)
  })
  on(canvas, 'focus', () => tell(FOCUS, 1))
  on(canvas, 'blur', () => { release(); tell(FOCUS, 0) })
  element.replaceChildren(canvas)
  fit()
  receive(first)
  const stop = onPixels(element, later)
  return {
    receive,
    restart(first) {
      if (signal.aborted || figure.isLost()) return false
      restart()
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
