// The viewer of WgpuMakie in a web page: it draws one figure on a canvas, with the toolbar and the
// editor panel of WgpuMakie around it, and turns the mouse, the fingers and the keyboard into the messages that
// change the figure. The page brings the messages to it and from it:
//
//     display_in_client ── messages ──▶ page ── receive ──▶ viewer ──▶ canvas
//     receive!          ◀─ messages ─── page ◀── send ───── viewer ◀── mouse, keyboard
//
// `build.sh` builds the WebAssembly module that this file loads, in `module/` beside it.

import init, { WebViewer } from './module/wgpu_makie_web.js'
import { onPixels } from './pixels.js'

let loading
// The last call of `WebViewer.create`. The first call makes the device that the viewers of the page
// share, so each call waits for the one before it.
let creating = Promise.resolve()
// Set while the graphics card compiles programs for a viewer of the page: a promise that resolves when
// it is done. Meanwhile no viewer makes a graphics call, because in WebKit the page would stand still.
let compiling

// Compile what the next frame of `viewer` needs. Gives a promise to wait for before that frame, or
// `undefined` when the viewer can draw now.
function compile(viewer) {
  const compiled = compiling ? undefined : viewer.compile()
  if (compiled) compiling = compiled.then(() => (compiling = undefined))
  return compiling
}

/**
 * Draw a figure in `element`, in place of what it holds, at the size of `element`.
 *
 * `first` holds the first messages of the figure, as `display_in_client` gives them. `send` is
 * called with each message for `receive!`. The toolbar and the editor panel take part of
 * `element`; `resized` is called with the size that is left for the figure, in logical pixels,
 * each time it changes, for the page to give it to the figure in Julia.
 *
 * `receive` applies later messages, and the viewer draws them at the next frame. `restart` starts a
 * new figure with its first messages, in the same canvas and with the same panels, and frees the
 * graphics memory of the old figure; it returns `false`, and draws nothing, when the graphics device
 * of the page was lost, as after a reset of the graphics card, so that the page opens a new viewer.
 *
 * @param {HTMLElement} element
 * @param {Uint8Array[]} first
 * @param {(message: Uint8Array) => void} send
 * @param {(size: { width: number, height: number }) => void} [resized]
 * @returns {Promise<{ receive(messages: Uint8Array[]): void, restart(first: Uint8Array[]): boolean, close(): void }>}
 */
export async function openViewer(element, first, send, resized = () => {}) {
  await (loading ??= init())
  const canvas = document.createElement('canvas')
  canvas.style.cssText = 'display: block; width: 100%; height: 100%; touch-action: none; outline: none'
  // The canvas takes the focus, so that the text fields of the editor get the keyboard.
  canvas.tabIndex = 0
  // Give the canvas one pixel for each pixel of the screen that it covers. Each frame starts with
  // this, so no frame has the resolution of another screen. A new size clears the canvas, and in
  // WebKit it waits for the graphics process, as each change of the size of the canvas does.
  let fitted = '' // the size and the ratio of the last frame
  const fitCanvas = () => {
    const { clientWidth: width, clientHeight: height } = element
    const size = `${width} ${height} ${devicePixelRatio}`
    if (!width || !height || size === fitted) return
    fitted = size
    canvas.width = Math.round(width * devicePixelRatio)
    canvas.height = Math.round(height * devicePixelRatio)
    return [width, height, devicePixelRatio]
  }
  const size = fitCanvas()
  const create = async () => {
    await compiling
    return WebViewer.create(canvas)
  }
  const viewer = await (creating = creating.then(create, create))
  const figure = document.createElement('div')
  figure.style.cssText = 'position: relative; width: 100%; height: 100%; overflow: hidden'
  figure.append(canvas)
  if (size) viewer.resize(...size)
  const fit = () => {
    const size = fitCanvas()
    if (size) viewer.resize(...size)
  }

  // Draw at the next frame, and at the two after it, which show what reaches the graphics card
  // late. The viewer can ask for more frames, such as for the blinking cursor of a text field.
  let frames = 0
  let later
  let plot = '' // the size of the figure in the last frame
  const frame = () => {
    if (!frames) return
    const compiled = compile(viewer)
    if (compiled) return void compiled.then(frame)
    fit()
    const delay = viewer.render_frame()
    afterFrame()
    if (--frames) requestAnimationFrame(frame)
    else if (Number.isFinite(delay)) {
      clearTimeout(later)
      later = setTimeout(draw, delay)
    }
  }
  const draw = () => {
    if (!frames) requestAnimationFrame(frame)
    frames = 3
  }
  // What a frame changed: the messages of the editor, the text copied, the cursor and the size of
  // the figure.
  const afterFrame = () => {
    for (const message of viewer.drain_outbound_bytes()) send(message)
    const copied = viewer.take_copied_text()
    if (copied !== undefined) navigator.clipboard?.writeText(copied).catch(() => {})
    canvas.style.cursor = viewer.cursor()
    const [width, height] = viewer.plot_size()
    if (`${width} ${height}` !== plot) {
      plot = `${width} ${height}`
      resized({ width, height })
    }
  }
  const receive = messages => {
    for (const message of messages) viewer.apply_message_bytes(message)
    draw()
  }

  // The viewer numbers the buttons left, right, middle.
  const button = event => [0, 2, 1][event.button] ?? 0
  const listening = new AbortController()
  const signal = listening.signal
  // The bits of the keys held, as `WebViewer` takes them.
  const modifiers = event =>
    (event.shiftKey ? 1 : 0) |
    (event.ctrlKey || event.metaKey ? 2 : 0) |
    (event.altKey ? 4 : 0) |
    (event.metaKey ? 32 : 0) |
    (event.ctrlKey ? 64 : 0)
  const on = (target, name, f, options = {}) =>
    target.addEventListener(
      name,
      event => {
        f(event)
        draw()
      },
      { signal, ...options },
    )
  // The place of the mouse in logical pixels from the top left corner of the canvas.
  const place = event => {
    const box = canvas.getBoundingClientRect()
    return [event.clientX - box.left, event.clientY - box.top]
  }
  const move = event => viewer.on_pointer_move(...place(event))
  const isTouch = event => event.pointerType === 'touch'
  on(canvas, 'pointermove', event => isTouch(event) || move(event))
  on(canvas, 'pointerleave', () => viewer.on_pointer_leave())
  on(canvas, 'pointerdown', event => {
    // A drag goes on outside the canvas.
    canvas.setPointerCapture(event.pointerId)
    canvas.focus({ preventScroll: true })
    if (isTouch(event)) return
    move(event)
    viewer.on_pointer_down(...place(event), button(event), modifiers(event))
  })
  on(canvas, 'pointerup', event => isTouch(event) || viewer.on_pointer_up(...place(event), button(event)))

  // One finger that moves is the left button of a mouse, and two fingers are its right button, which pans. They also
  // zoom, as they move apart or together. Two taps in a row are a click with Ctrl held, which shows the whole axis
  // again. A finger presses its button once it moves, so that a second finger can still land first.
  const LEFT = 0
  const RIGHT = 1
  const CTRL = 2 | 64
  const fingers = new Map() // the place of each finger, by the id of its pointer
  let down // the button that the fingers hold
  let started // the place of a finger that has not moved yet
  let tapped = -Infinity // the time of the last tap
  let before // where the fingers were at the last step of their gesture
  let step = 0 // the animation frame that takes the next step
  const middle = () => {
    const [a, b = a] = [...fingers.values()]
    return { at: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], apart: Math.max(Math.hypot(a[0] - b[0], a[1] - b[1]), 1) }
  }
  const hold = (next, held = 0) => {
    if (down === next) return
    const { at } = middle()
    if (down !== undefined) viewer.on_pointer_up(...at, down)
    if (next !== undefined) {
      viewer.on_pointer_move(...at)
      viewer.on_pointer_down(...at, next, held)
    }
    down = next
    before = fingers.size ? middle() : undefined
  }
  // Take the fingers to where they are now. Each finger that moves sends events of its own, more than there are
  // pictures, so the figure follows them once for each picture.
  const follow = () => {
    cancelAnimationFrame(step)
    step = 0
    const now = middle()
    viewer.on_pointer_move(...now.at)
    // One step of the wheel scales the axis by 0.9.
    const steps = Math.log(now.apart / before.apart) / -Math.log(0.9)
    if (fingers.size === 2 && Math.abs(steps) > 0.01) viewer.on_wheel(...now.at, 0, steps, 0, 0, 0)
    before = now
    draw()
  }
  on(canvas, 'pointerdown', event => {
    if (!isTouch(event)) return
    // The first button goes up where its finger is, before the second finger moves the middle.
    if (step) follow()
    if (fingers.size) hold()
    fingers.set(event.pointerId, place(event))
    started = fingers.size === 1 ? place(event) : undefined
    if (fingers.size === 2) hold(RIGHT)
  })
  on(canvas, 'pointermove', event => {
    if (!fingers.has(event.pointerId)) return
    const at = place(event)
    // A finger is never quite still.
    if (started && Math.hypot(at[0] - started[0], at[1] - started[1]) < 6) return
    if (started) hold(LEFT)
    started = undefined
    fingers.set(event.pointerId, at)
    step ||= requestAnimationFrame(follow)
  })
  const lift = event => {
    if (!fingers.has(event.pointerId)) return
    if (step) follow()
    if (started && event.type === 'pointerup') {
      const again = event.timeStamp - tapped < 350
      if (again) viewer.on_page_key('Control', true, CTRL)
      hold(LEFT, again ? CTRL : 0)
      hold()
      if (again) viewer.on_page_key('Control', false, 0)
      tapped = again ? -Infinity : event.timeStamp
    }
    started = undefined
    hold()
    fingers.delete(event.pointerId)
  }
  on(canvas, 'pointerup', lift)
  on(canvas, 'pointercancel', lift)

  // One step of the plot is a notch of a mouse wheel, or 40 pixels of a touchpad. Browsers send a
  // pinch on a touchpad as a scroll with Ctrl held, in small amounts, so it zooms 5 times as fast,
  // as in d3-zoom. On a Mac, a scroll with Cmd held has its usual speed. The panels of the editor
  // scroll by the pixels of the wheel.
  // TODO: tune the speed of a pinch by feel; on Windows and Linux, it also applies to Ctrl + wheel.
  on(
    canvas,
    'wheel',
    event => {
      event.preventDefault()
      const speed = event.ctrlKey && !event.metaKey ? 5 : 1
      const pixels = event.deltaMode === 1 ? 20 : event.deltaMode === 2 ? canvas.clientHeight : 1
      viewer.on_pointer_move(...place(event))
      viewer.on_wheel(
        ...place(event),
        -event.deltaX / 40,
        (-event.deltaY / 40) * speed,
        -event.deltaX * pixels,
        -event.deltaY * pixels,
        modifiers(event),
      )
    },
    { passive: false },
  )
  // The right button pans.
  canvas.addEventListener('contextmenu', event => event.preventDefault(), { signal })
  // Makie gets each key that the editor leaves, so that holding x or y limits a zoom to that
  // direction. It also gets the keys pressed elsewhere on the page, outside text fields, while the
  // canvas does not have the focus. `held` keeps the keys that Makie sees held down.
  const held = new Set()
  const remember = (event, pressed) => (pressed ? held.add(event.key) : held.delete(event.key))
  // While a text field of the editor has the keyboard, the keys go to it and not to the page.
  const key = pressed => event => {
    if (viewer.on_key(event.key, pressed, event.repeat, modifiers(event))) {
      // Cmd or Ctrl + V keeps its default, so that the browser sends the paste event below.
      const paste = (event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'v'
      if (!paste) event.preventDefault()
      event.stopPropagation()
      const printable = event.key.length === 1 || event.key === 'Unidentified'
      if (pressed && printable && !event.ctrlKey && !event.metaKey && event.key !== 'Unidentified') viewer.on_text(event.key)
    } else {
      remember(event, pressed)
    }
  }
  on(canvas, 'keydown', key(true))
  on(canvas, 'keyup', key(false))
  const pageKey = pressed => event => {
    if (event.target === canvas || event.target?.closest?.('input, textarea, [contenteditable]')) return
    remember(event, pressed)
    viewer.on_page_key(event.key, pressed, modifiers(event))
  }
  addEventListener('keydown', pageKey(true), { signal })
  addEventListener('keyup', pageKey(false), { signal })
  // The page gets no key release while another window has the focus, so Makie gets one for each
  // key still held.
  addEventListener(
    'blur',
    () => {
      for (const name of held) viewer.on_page_key(name, false, 0)
      held.clear()
    },
    { signal },
  )
  on(canvas, 'paste', event => {
    const text = event.clipboardData?.getData('text/plain')
    if (text && viewer.wants_keyboard()) {
      event.preventDefault()
      viewer.on_paste(text)
    }
  })
  on(canvas, 'blur', () => viewer.on_key('', false, false, 0))

  // The first message has the size at which Julia made the figure, so the size of the page comes after it.
  for (const message of first) viewer.apply_message_bytes(message)
  for (let compiled; (compiled = compile(viewer)); ) await compiled
  fit()
  viewer.render_frame()
  afterFrame()
  element.replaceChildren(figure)
  draw()
  const stop = onPixels(element, draw)

  return {
    receive,
    restart(first) {
      if (!viewer.restart()) return false
      receive(first)
      return true
    },
    close() {
      stop()
      listening.abort()
      clearTimeout(later)
      frames = 0
      figure.remove()
      // WebKit keeps the drawing buffers of a canvas until its garbage collector collects the
      // canvas, which can take hundreds of figures; a canvas without pixels has no buffers.
      canvas.width = canvas.height = 0
      viewer.free()
    },
  }
}
