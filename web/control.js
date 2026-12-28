// Let the user turn, move and zoom the scenes of a saved figure: see `control` in `figures.js`. The core decides what the mouse and the fingers mean, and this
// moves the cameras, with the functions of Makie. `web_viewer.jl` leaves this file and `user.js` out if no figure has such a scene.
import { listen, MOVE } from './user.js'
import { messages } from './figures.js'

// What follows from an event, with the numbers of `gestures.jl`.
const SHIFT = 11, ZOOM = 12, TURN = 19, SELECT = 20, HIDE = 21, RESET = 22, CURSOR = 23

export function controlScenes({ state, cameras }, element, later, canvas, core, signal) {
  const { style } = element
  const starts = new Map([...cameras.values()].map(scene => [scene, scene.limits ? { limits: scene.limits } : { eyeposition: scene.eyeposition, lookat: scene.lookat, upvector: scene.upvector }]))
  core.take(messages([...cameras].map(([number, { limits, controls }]) => ({ op: 'put_scene', number, controls, ...limits && { moves: [1, 1, 1, 1] } }))), new Map(), state)
  // The last place from the core, for the answer after it, and whether the user draws a rectangle.
  let at, selects = false
  const follow = {
    [MOVE]: (_, ...place) => { at = place },
    [SHIFT]: (scene, right, up) => scene.translate(-right * scene.unit[0], -up * scene.unit[1]),
    [ZOOM]: (scene, x, y) => scene.zoom(scene.limits ? [x, y] : x, at),
    [TURN]: (scene, x, y) => scene.rotate(x, y),
    // `add_rectangle!` in `html.jl` has put the rectangle into the last child of each flat scene. Its points are the corners of the scene and those of the
    // rectangle, each time around from the lower left one.
    [SELECT]: (scene, right, high) => {
      const around = (left, low, right, high) => [left, low, right, low, right, high, left, high]
      selects = true
      scene.children.at(-1).plots[0].change({ visible: true, positions: new Float32Array([...around(0, 0, scene.area[2], scene.area[3]), ...around(...at, right, high)]) })
    },
    [HIDE]: scene => { selects = false; scene.children.at(-1).plots[0].change({ visible: false }) },
    [RESET]: scene => scene.change(starts.get(scene)),
  }
  const tell = (...event) => {
    const { events } = core.user(state, ...event)
    for (let i = 0; i < events.length; i += 4) {
      const [kind, code, x, y] = events.slice(i, i + 4)
      if (kind === CURSOR) style.cursor = ['', 'crosshair', 'grab', 'grabbing'][code]
      else { follow[kind](cameras.get(code), x, y); later() }
    }
    return events.length > 0
  }
  style.touchAction = 'pan-y'
  element.addEventListener('touchmove', event => { if (event.touches.length > 1 || selects) event.preventDefault() }, { passive: false, signal })
  listen(element, canvas, signal, tell)
}
