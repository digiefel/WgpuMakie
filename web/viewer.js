// The viewer of WgpuMakie in a web page: it draws one figure on a canvas, and turns the mouse into
// the messages that change the figure. The page brings the messages to it and from it:
//
//     display_in_client ── messages ──▶ page ── receive ──▶ viewer ──▶ canvas
//     receive!          ◀─ messages ─── page ◀── send ───── viewer ◀── mouse
//
// `build.sh` builds the WebAssembly module that this file loads.
// TODO: touch.
// TODO: tooltips: the WebAssembly viewer does not look for the point under the mouse.

import init, { WebViewer } from '../crates/target/web-module/wgpu_makie_web.js'
import { onPixels } from './pixels.js'

let loading

/**
 * Draw a figure in `element`, in place of what it holds, at the size of `element`.
 *
 * `first` holds the first messages of the figure, as `display_in_client` gives them. `send` is
 * called with each message for `receive!`.
 *
 * `receive` applies later messages, and the viewer draws them at the next frame. The viewer
 * follows the size of `element` and the pixels of the screen, but it does not tell the host of the
 * size: give the figure in Julia the size of `element` after a change.
 *
 * @param {HTMLElement} element
 * @param {Uint8Array[]} first
 * @param {(message: Uint8Array) => void} send
 * @returns {Promise<{ receive(messages: Uint8Array[]): void, close(): void }>}
 */
export async function openViewer(element, first, send) {
  await (loading ??= init())
  const canvas = document.createElement('canvas')
  canvas.style.cssText = 'display: block; width: 100%; height: 100%; touch-action: none'
  const viewer = await WebViewer.create(canvas)

  // The rectangle of a drag that zooms, above the canvas.
  const rectangle = document.createElement('div')
  rectangle.hidden = true
  rectangle.style.cssText =
    'position: absolute; box-sizing: border-box; pointer-events: none; border: 1.5px solid rgb(60 140 230); background: rgb(60 140 230 / 20%)'
  const figure = document.createElement('div')
  figure.style.cssText = 'position: relative; width: 100%; height: 100%; overflow: hidden'
  figure.append(canvas, rectangle)

  // Give the canvas one pixel for each pixel of the screen that it covers. Each frame starts with
  // this, so no frame has the resolution of another screen. A new size clears the canvas.
  let fitted = '' // the size and the ratio of the last frame
  const fit = () => {
    const { clientWidth: width, clientHeight: height } = element
    if (!width || !height) return
    const size = `${width} ${height} ${devicePixelRatio}`
    if (size === fitted) return
    fitted = size
    canvas.width = Math.round(width * devicePixelRatio)
    canvas.height = Math.round(height * devicePixelRatio)
    viewer.resize(width, height, devicePixelRatio)
  }

  // Draw at the next frame, and at the two after it, which show what reaches the graphics card late.
  let frames = 0
  const frame = () => {
    if (!frames) return
    fit()
    viewer.render_frame()
    if (--frames) requestAnimationFrame(frame)
  }
  const draw = () => {
    if (!frames) requestAnimationFrame(frame)
    frames = 3
  }
  const receive = messages => {
    for (const message of messages) viewer.apply_message_bytes(message)
    draw()
  }

  // The viewer counts the mouse in logical pixels from the bottom left corner, and numbers the
  // buttons left, right, middle.
  const button = event => [0, 2, 1][event.button] ?? 0
  // Holding x or y limits a zoom or a pan to that direction, as in Makie. The keys reach the page
  // and not the canvas, which takes no focus.
  const directions = { x: 8, y: 16 }
  let held = 0
  const listening = new AbortController()
  addEventListener('keydown', event => (held |= directions[event.key?.toLowerCase()] ?? 0), { signal: listening.signal })
  addEventListener('keyup', event => (held &= ~(directions[event.key?.toLowerCase()] ?? 0)), { signal: listening.signal })
  // The page gets no key release while another window has the focus.
  addEventListener('blur', () => (held = 0), { signal: listening.signal })
  const modifiers = event =>
    held | (event.shiftKey ? 1 : 0) | (event.ctrlKey || event.metaKey ? 2 : 0) | (event.altKey ? 4 : 0)
  const on = (name, f) =>
    canvas.addEventListener(name, event => {
      const box = canvas.getBoundingClientRect()
      viewer.on_pointer_move(event.clientX - box.left, box.bottom - event.clientY)
      f(event)
      for (const message of viewer.drain_outbound_bytes()) send(message)
      const zoom = viewer.zoom_rectangle()
      rectangle.hidden = !zoom
      if (zoom) ['left', 'bottom', 'width', 'height'].forEach((side, i) => (rectangle.style[side] = `${zoom[i]}px`))
      draw()
    })
  on('pointermove', () => {})
  on('pointerdown', event => {
    // A drag goes on outside the canvas.
    canvas.setPointerCapture(event.pointerId)
    viewer.on_pointer_down(button(event), modifiers(event))
  })
  on('pointerup', event => viewer.on_pointer_up(button(event)))
  // One step of the viewer is a notch of a mouse wheel, or 40 pixels of a touchpad. Browsers send a
  // pinch on a touchpad as a scroll with Ctrl held, in small amounts, so it zooms 5 times as fast,
  // as in d3-zoom. On a Mac, a scroll with Cmd held has its usual speed.
  // TODO: tune the speed of a pinch by feel; on Windows and Linux, it also applies to Ctrl + wheel.
  on('wheel', event => {
    event.preventDefault()
    const speed = event.ctrlKey && !event.metaKey ? 5 : 1
    viewer.on_wheel(event.deltaX / 40, (-event.deltaY / 40) * speed, modifiers(event))
  })
  // The right button pans.
  canvas.addEventListener('contextmenu', event => event.preventDefault())

  // The first message has the size at which Julia made the figure, so the size of the page comes after it.
  for (const message of first) viewer.apply_message_bytes(message)
  fit()
  viewer.render_frame()
  element.replaceChildren(figure)
  draw()
  const stop = onPixels(element, draw)

  return {
    receive,
    close() {
      stop()
      listening.abort()
      frames = 0
      figure.remove()
      // WebKit keeps the drawing buffers of a canvas until its garbage collector collects the
      // canvas, which can take hundreds of figures; a canvas without pixels has no buffers.
      canvas.width = canvas.height = 0
      viewer.free()
    },
  }
}
