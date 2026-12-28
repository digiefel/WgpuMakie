// Let the user turn, move and zoom the scenes of a saved figure: see `control` in `figures.js`. The core decides what the mouse and the fingers mean, and this
// moves the cameras, with the functions of Makie. `web_viewer.jl` leaves this file and `user.js` out if no figure has such a scene.
import { listen, listenToKeys, MOVE, REST } from './user.js'
import { messages } from './figures.js'

// What follows from an event, with the numbers of `gestures.jl`.
const SHIFT = 11, ZOOM = 12, TURN = 19, SELECT = 20, HIDE = 21, RESET = 22, CURSOR = 23, SHOW_ALL = 24, LOOK_AT = 25, FLY = 26

export function controlScenes({ state, cameras }, element, later, canvas, core, signal) {
  const { style } = element
  const starts = new Map([...cameras.values()].map(({ scene, camera: { lens } }) => {
    const { limits, eyeposition, lookat, upvector } = scene
    return [scene, { lens, place: limits ? { limits } : { eyeposition, lookat, upvector } }]
  }))
  core.take(messages([...cameras].map(([number, { scene, camera }]) => ({ op: 'put_scene', number, ...camera.controls, ...scene.limits && { moves: [1, 1, 1, 1] } }))), new Map(), state)
  // The last place from the core and the axes that the keys hold, for the answer after it, and whether the user draws a rectangle.
  let at, axes, selects = false
  const inside = ({ area }) => [at[0] - area[0], at[1] - area[1]]
  const follow = {
    [SHIFT]: ({ scene, move }, right, up) => { const x = -right * scene.unit[0], y = -up * scene.unit[1]; scene.limits ? scene.translate(x, y) : move('translate', x, y, 0, axes) },
    [ZOOM]: ({ scene, camera, move }, x, y) => scene.limits ? scene.zoom([x, y], at) : move('zoom', x, ...inside(scene), camera.is_perspective, camera.is_cad),
    [TURN]: ({ scene, camera, move }, x, y) => move('rotate', x, y, 0, camera.has_fixed_axis, camera.is_around_lookat, axes, camera.circles, ...inside(scene)),
    [FLY]: ({ camera, move }, seconds, keys) => move('fly', seconds, keys, axes, camera.is_perspective, camera.has_fixed_axis, camera.is_around_lookat, ...camera.key_speeds),
    [SHOW_ALL]: ({ camera, move }) => move('show_all', camera.is_perspective, camera.is_static, camera.is_adaptive, ...camera.limits),
    [LOOK_AT]: async ({ scene, camera, move, project }, x, y) => {
      const place = inside(scene), depth = await core.depth(state, camera.number, x, y)
      if (depth === 1 || signal.aborted) return
      project()
      move('look_at', ...place, depth)
      later()
    },
    // `add_rectangle!` in `html.jl` has put the rectangle into the last child of each flat scene. Its points are the corners of the scene and those of the
    // rectangle, each time around from the lower left one.
    [SELECT]: ({ scene }, right, high) => {
      const around = (left, low, right, high) => [left, low, right, low, right, high, left, high]
      selects = true
      scene.children.at(-1).plots[0].change({ visible: true, positions: new Float32Array([...around(0, 0, scene.area[2], scene.area[3]), ...around(...at, right, high)]) })
    },
    [HIDE]: ({ scene }) => { selects = false; scene.children.at(-1).plots[0].change({ visible: false }) },
    [RESET]: ({ scene, camera }) => { const { lens, place } = starts.get(scene); camera.lens = lens; scene.change(place) },
  }
  let frame = 0
  const tell = (...event) => {
    const { events, next } = core.user(state, ...event)
    for (let i = 0; i < events.length; i += 4) {
      const [kind, code, x, y] = events.slice(i, i + 4)
      if (kind === CURSOR) style.cursor = ['', 'crosshair', 'grab', 'grabbing'][code]
      else if (kind === MOVE) { axes = code; at = [x, y] }
      else { follow[kind](cameras.get(code), x, y); later() }
    }
    // While a key moves a camera, time has to pass for the core.
    if (next === 2) frame ||= requestAnimationFrame(() => { frame = 0; signal.aborted || tell(REST) })
    return events.length > 0 || next === 2
  }
  style.touchAction = 'pan-y'
  element.addEventListener('touchmove', event => { if (event.touches.length > 1 || selects) event.preventDefault() }, { passive: false, signal })
  listen(element, canvas, signal, tell)
  // The figure has the keyboard after a click on it, as an input field has.
  if (element.tabIndex < 0) element.tabIndex = 0
  style.outline = 'none'
  const { press, release } = listenToKeys(signal, tell)
  element.addEventListener('keydown', event => { if (!event.metaKey && press(event)) event.preventDefault() }, { signal })
  element.addEventListener('blur', release, { signal })
}
