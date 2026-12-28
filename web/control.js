// Let the user turn, move and zoom the scenes of a saved figure, with the mouse, with fingers and with keys. In Julia, Makie's cameras do this.
//
//                      3D scene            flat scene with `cam2d!`
//     left button      turns               zooms to a rectangle, as in an `Axis`
//     right button     moves               moves
//     scroll, pinch    zooms               zooms
//     two clicks       show it as at the start
//
// These are the defaults of Makie's cameras, and `controls` of a scene has the settings. Fingers do what `gestures.js` says with any settings, unless these switch it off. A 3D scene also
// moves with keys, by default these, once the user has clicked on it:
//
//     W, A, S, D, R, F     move                    X, Y, Z            while one of them is down, movements go only along this axis, or turn around it
//     I, J, K, L, Q, E     turn                    Ctrl and a click   show all data
//     U, O, B, N           zoom                    Alt and a click    look at the point under the mouse
import { BUTTON, KEY, LEFT, MOVE, PINCH, RIGHT, SCROLL, listen, listenToKeys } from './gestures.js'

const SHIFT_KEY = 340, CTRL = 341, ALT = 342
// The settings for the keys that hold an axis and that move the camera, in the order of `gen/core/makie.jl`.
const AXES = ['fix_x_key', 'fix_y_key', 'fix_z_key']
const MOVEMENTS = ['right_key', 'left_key', 'up_key', 'down_key', 'backward_key', 'forward_key', 'tilt_up_key', 'tilt_down_key', 'pan_left_key', 'pan_right_key',
  'roll_counterclockwise_key', 'roll_clockwise_key', 'zoom_out_key', 'zoom_in_key', 'increase_fov_key', 'decrease_fov_key']

export function controlScenes({ size, state, cameras }, element, canvas, signal, later, core) {
  const { style } = element, scenes = [...cameras.keys()]
  const starts = new Map(scenes.map(scene => {
    const { limits, eyeposition, lookat, upvector } = scene
    return [scene, { lens: cameras.get(scene).camera.lens, place: limits ? { limits } : { eyeposition, lookat, upvector } }]
  }))

  // ## Which keys and buttons are down
  const down = new Set()
  // Whether a setting is on, for example `["and", 340, ["or", 0, 1]]`: see `presses` in `html.jl`. A flat scene lacks most of them.
  const isOn = (setting = false) => {
    if (typeof setting === 'boolean') return setting
    if (typeof setting === 'number') return down.has(setting)
    const [how, ...parts] = setting
    if (how === 'not') return !isOn(parts[0])
    if (how === 'or') return parts.some(isOn)
    return parts.every(isOn) && (how === 'and' || down.size === parts.length)
  }
  const bits = ({ controls }, names) => names.reduce((sum, name, i) => sum + isOn(controls[name]) * 2 ** i, 0)
  // Fingers don't ask for keys, only whether a movement is switched off.
  const allows = (setting = false) => isFinger ? setting !== false : isOn(setting)
  const turns = ({ controls }) => allows(controls.rotation_button), shifts = ({ controls }) => allows(controls.translation_button ?? controls.panbutton)
  const zooms = ({ controls }) => allows(controls.scroll_mod ?? controls.zoombutton)

  // ## The mouse, or a finger in its place
  // Places are in units of the figure from its lower left corner. `action` is what the button that is down does to the scene `grabbed`, and `corner` is where it went down. `isClick` says
  // whether the mouse has stayed there.
  let mouse = [0, 0], isFinger = false, button, action, grabbed, corner, isClick, clicked = 0
  // The figure is in the middle of the canvas, as large as it fits.
  const sharpness = () => Math.min(canvas.width / size[0], canvas.height / size[1])
  const inFigure = ([x, y]) => { const px = sharpness(); return [(x - canvas.width / 2) / px + size[0] / 2, (canvas.height / 2 - y) / px + size[1] / 2] }
  // A scene inside another one comes after it.
  const sceneAt = ([x, y]) => scenes.findLast(({ area: [left, low, width, height] }) => x >= left && x <= left + width && y >= low && y <= low + height)
  const inScene = ({ area }, [x, y]) => [x - area[0], y - area[1]]
  // Move a camera while the keys hold some axes.
  const move = (scene, f) => {
    const { camera } = cameras.get(scene)
    Object.assign(camera, { axes: bits(scene, AXES), mouse: inScene(scene, mouse) })
    f(camera)
    camera.axes = 0
    later()
  }
  const shift = (scene, [right, up]) => {
    const { unit, controls: { mouse_translationspeed: speed = 1 } } = scene
    move(scene, () => scene.translate(-right * speed * unit[0], -up * speed * unit[1]))
  }
  const zoom = (scene, step, at) => {
    const { limits, controls: { cad, zoom_shift_lookat } } = scene
    move(scene, () => limits || cad || zoom_shift_lookat ? scene.zoom(step, at) : scene.zoom(step))
  }
  const showAll = scene => {
    const { camera, move } = cameras.get(scene)
    move('show_all', camera.is_perspective, camera.is_static, camera.is_adaptive, ...camera.limits)
    later()
  }
  // Makie finds the point in the data of the plot, and here it comes from the graphics card.
  const lookAt = async (scene, at) => {
    const { camera, move, project } = cameras.get(scene), px = sharpness()
    const x = (at[0] - size[0] / 2) * px + canvas.width / 2, y = canvas.height / 2 - (at[1] - size[1] / 2) * px
    const depth = await core.depth(state, camera.number, Math.floor(x), Math.floor(y))
    if (depth === 1 || signal.aborted) return
    project()
    move('look_at', ...inScene(scene, at), depth)
    later()
  }
  const actionOf = (scene, button) => {
    if (!isFinger && isOn(scene.controls.reset)) return 'show all'
    if (isFinger ? button === RIGHT && shifts(scene) : shifts(scene)) return 'shift'
    if (!(isFinger && button === RIGHT) && turns(scene)) return 'turn'
    return scene.limits && button === LEFT ? 'select' : undefined
  }

  // ### The rectangle
  // `add_rectangle!` in `html.jl` has put it into the last child of each flat scene. Its points are the corners of the scene and those of the rectangle, each time around from the lower left one.
  const rectangle = () => grabbed.children.at(-1).plots[0]
  const around = (left, low, right, high) => [left, low, right, low, right, high, left, high]
  // The left and right side of a rectangle, and its lower and upper side, from the corner of the scene. It ends at the edges of the scene.
  const sides = (...corners) => [0, 1].map(i => corners.map(corner => Math.min(Math.max(corner[i] - grabbed.area[i], 0), grabbed.area[2 + i])).sort((a, b) => a - b))
  const select = (...corners) => {
    const [[left, right], [low, high]] = sides(...corners)
    rectangle().change({ visible: true, positions: new Float32Array([...around(0, 0, grabbed.area[2], grabbed.area[3]), ...around(left, low, right, high)]) })
    later()
  }
  // Show what is in the rectangle, and hide it. A click leaves the scene as it is.
  const choose = () => {
    const { limits, unit } = grabbed, chosen = sides(corner, mouse)
    rectangle().change({ visible: false })
    if (chosen.every(([low, high]) => high - low > 4)) grabbed.change({ limits: chosen.flatMap((side, i) => side.map(at => limits[2 * i] + at * unit[i])) })
    later()
  }

  // ### Keys that move the camera of the scene that the user clicked last
  let frame = 0, moved
  const fly = () => {
    const movements = !signal.aborted && grabbed ? bits(grabbed, MOVEMENTS) : 0, now = performance.now() / 1000
    frame = 0
    if (!movements) return
    const { move: moveCamera } = cameras.get(grabbed), { keyboard_translationspeed, keyboard_rotationspeed, keyboard_zoomspeed } = grabbed.controls
    move(grabbed, camera => moveCamera('fly', now - moved, movements, camera.axes, camera.is_perspective, camera.has_fixed_axis, camera.is_around_lookat, keyboard_translationspeed, keyboard_rotationspeed, keyboard_zoomspeed))
    moved = now
    frame = requestAnimationFrame(fly)
  }

  // ### What happened
  const does = {
    [MOVE](_, x, y, event) {
      const before = mouse
      mouse = inFigure([x, y])
      const right = mouse[0] - before[0], up = mouse[1] - before[1]
      isFinger = !event
      // The browser says so also while something else on the webpage has the keyboard, but not which of two such keys is down.
      if (event) for (const [key, isDown] of [[CTRL, event.ctrlKey], [SHIFT_KEY, event.shiftKey], [ALT, event.altKey]]) {
        if (!isDown) { down.delete(key); down.delete(key + 4) }
        else if (!down.has(key + 4)) down.add(key)
      }
      if (right || up) {
        isClick = false
        // Makie turns a scene by this angle for each unit of the figure.
        if (action === 'turn') { const angle = 0.008 * grabbed.controls.mouse_rotationspeed; move(grabbed, () => grabbed.rotate(angle * up, -angle * right)) }
        if (action === 'shift') shift(grabbed, [right, up])
        if (action === 'select') select(corner, mouse)
      }
      const scene = button === undefined ? sceneAt(mouse) : grabbed, can = scene && (button === undefined ? actionOf(scene, LEFT) : action)
      style.cursor = !can ? '' : can === 'select' ? 'crosshair' : button === undefined ? 'grab' : 'grabbing'
    },
    [KEY](key, isDown) {
      isFinger = false
      isDown ? down.add(key) : down.delete(key)
      if (!grabbed) return false
      const shows = isDown === 1 && isOn(grabbed.controls.reset)
      if (shows) showAll(grabbed)
      if (!frame && bits(grabbed, MOVEMENTS)) { moved = performance.now() / 1000; frame = requestAnimationFrame(fly) }
      return shows || frame > 0
    },
    [BUTTON](which, isDown) {
      if (isDown) {
        if (button !== undefined) return
        grabbed = sceneAt(mouse)
        if (!grabbed) return
        if (!isFinger) down.add(which)
        button = which
        corner = mouse
        isClick = true
        action = actionOf(grabbed, which)
        if (action === 'show all') showAll(grabbed)
        return
      }
      if (button !== which) return
      const looks = !isFinger && isOn(grabbed.controls.reposition_button)
      down.delete(which)
      if (action === 'select') choose()
      if (looks) lookAt(grabbed, mouse)
      isClick &&= action !== 'show all' && !looks
      button = action = undefined
      if (!isClick) return
      const now = performance.now(), isSecond = now - clicked < 350
      clicked = isSecond ? 0 : now
      if (!isSecond) return
      const { lens, place } = starts.get(grabbed)
      cameras.get(grabbed).camera.lens = lens
      grabbed.change(place)
      later()
    },
    [SCROLL](_, x, y) {
      const scene = button === undefined ? sceneAt(mouse) : grabbed
      if (!scene || !zooms(scene)) return false
      const { limits, controls: { zoomspeed, mouse_zoomspeed } } = scene
      // Browsers turn a scroll with Shift to the side. A wheel scrolls a webpage by about 100 pixels at a time, which come as 2.5 steps, and Makie counts one.
      const steps = (y || (down.has(SHIFT_KEY) || down.has(SHIFT_KEY + 4)) * x) / 2.5
      zoom(scene, limits ? (1 - zoomspeed) ** steps : (1 + 0.1 * mouse_zoomspeed) ** -steps, mouse)
      return true
    },
    [PINCH](_, more) {
      const scene = button === undefined ? sceneAt(mouse) : grabbed
      if (!scene || !zooms(scene)) return false
      zoom(scene, 1 / (1 + more), mouse)
      return true
    },
  }
  const tell = (kind, code, x, y, event) => does[kind](code, x, y, event)

  style.touchAction = 'pan-y'
  element.addEventListener('touchmove', event => { if (event.touches.length > 1 || action === 'select') event.preventDefault() }, { passive: false, signal })
  listen(element, canvas, signal, {
    tell,
    isSaved: true,
    movable: place => { const scene = sceneAt(inFigure(place)); return scene?.limits && scene },
    coastTime: () => 0,
    shift(scene, [right, down]) { isFinger = true; if (shifts(scene)) shift(scene, [right / sharpness(), -down / sharpness()]) },
    zoom(scene, [step], at) { if (zooms(scene)) zoom(scene, step, inFigure(at)) },
    tap: click => click(),
    isPinch: event => event.ctrlKey,
    // A square around the finger says that a rectangle begins.
    rests() { isClick = false; if (action === 'select') select(mouse.map(x => x - 30), mouse.map(x => x + 30)) },
  })
  // The figure has the keyboard after a click on it, as an input field has.
  if (element.tabIndex < 0) element.tabIndex = 0
  style.outline = 'none'
  const { press, release } = listenToKeys(signal, tell)
  element.addEventListener('keydown', event => { if (!event.metaKey && press(event)) event.preventDefault() }, { signal })
  element.addEventListener('blur', release, { signal })
}
