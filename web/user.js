// Tell the core where the mouse and the fingers are. `gestures.jl` decides what that means, for a figure that Julia keeps up to date and for a saved one.
// Everything that depends on the browser is here: how it reports the pointers, the scrolls and the time.

// The kinds of events, with the numbers of `gestures.jl`.
export const MOVE = 2, BUTTON = 3, SCROLL = 9, PINCH = 10, TOUCH = 14, DRAG = 15, LIFT = 16, CANCEL = 17, REST = 18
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
