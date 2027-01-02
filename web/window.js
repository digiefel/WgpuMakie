// A figure in a browser that Makie keeps up to date: it draws what Julia sends, and tells Julia what the user does.
//
//     send     ── bytes ──▶ window.js ── receive ──▶ core ──▶ canvas
//     receive! ◀─ bytes ─── window.js ◀── send ───── mouse, keyboard, fingers, size
//
// Julia does everything else, such as the new limits of an axis after a zoom. `web_window.jl` has the other side. Only when fingers move an axis, the core shows
// it at once, before the answer of Julia: see `move.jl`. `gestures.js` decides what the fingers mean.
import { openFigure } from './core.js'
import { listen } from './gestures.js'
import { onPixels } from './pixels.js'
import { isAboutTyping, openTextField } from './typing.js'

// What happened, as numbers: see `MEANINGS` in `window.jl`. Each event has 4 numbers of 64 bits: its kind, a code, x and y.
// `gestures.js` has those of the mouse and the keyboard.
const SCALE = 0, SIZE = 1, SHIFT = 11, ZOOM = 12, STEPS = 13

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
  canvas.style.cssText = 'display: block; width: 100%; height: 100%; touch-action: none'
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
    tell(SCALE, 0, devicePixelRatio, +matchMedia('(prefers-reduced-motion: reduce)').matches)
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
  const restart = () => { cancel(); text.follow(); figure.restart() }
  const receive = messages => {
    // A message can still be under way when the figure closes.
    if (signal.aborted) return
    for (const message of messages) {
      // An empty description comes before one that starts anew.
      if (message.length === 4) restart()
      else if (isAboutTyping(message)) text.follow(message)
      else figure.read(message)
      count++
    }
    changed = true
    later()
  }

  // ## The user
  // A scroll zooms in Julia, so the connection delays the frame. In Chromium, with a small figure:
  //
  //     there and back     from the last scroll to the frame     frames per second, for 15 scrolls per second
  //     0 ms               11 ms                                   15
  //     50 ms              53 ms                                   16
  //     200 ms             200 ms                                  15
  //     500 ms             503 ms                                  17
  //
  // Julia sends the next changes before the browser has confirmed the ones before, so a delay doesn't lower the rate.
  const text = openTextField(canvas, signal, tell)
  const { coast, cancel } = listen(canvas, signal, {
    tell,
    movable: figure.movable,
    coastTime: figure.coastTime,
    // The core shows each step at once, and Julia takes the same one later.
    shift(scene, by) { figure.shift(++step, scene, by); tell(SHIFT, scene, ...by); changed = true },
    zoom(scene, steps, at) { figure.zoom(++step, scene, steps, at); tell(ZOOM, scene, ...steps); changed = true },
  }, text)
  // After a flick, contents coast.
  canvas.addEventListener('pointerup', later)
  element.replaceChildren(canvas, text.element)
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
      text.element.remove()
      // WebKit keeps the memory of a canvas for long after JavaScript let go of it, unless it has no pixels.
      canvas.width = canvas.height = 0
    },
  }
}
