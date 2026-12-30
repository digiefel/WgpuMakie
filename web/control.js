// Decide what a drag, a scroll or a key does in a saved figure. In a live figure, Makie decides this in Julia. Most of that code is attached to `Observable`s (see `add_mouse_controls!` of
// Makie), so it can't be compiled for a browser as it is. This file repeats it in JavaScript, and what the keys do (`on_pulse` of Makie), so it has to change when Makie does. The camera
// then moves with Makie's own code, compiled: see `rotate`, `translate` and `zoom` in `figures.js`.
//
//                                    3D scene           flat scene with `cam2d!`
//     left button of a mouse         turns              zooms to a rectangle, as in an `Axis`
//     right button                   moves              moves
//     scroll                         zooms              zooms
//     double click                   shows all data      shows it as at the start
//     click with Ctrl held           shows all data
//
// These are the defaults. `scene.controls` has the settings of Makie's camera by their names. Buttons and keys have the numbers of Makie, for example 0, 1 and 2 for the left, right and middle
// button. `save` writes `Keyboard.left_shift & Mouse.left` as `['and', 340, 0]`.
import { BUTTON, KEY, LEFT, MOVE, PINCH, SCROLL, listen } from './gestures.js'

/** Let the user move the scenes of `figure`, which `canvas` shows. `later` has to draw it. */
export function controlScenes({ size, scene: whole }, canvas, signal, later) {
  const all = scene => [scene, ...scene.children.flatMap(all)]
  const scenes = all(whole).filter(({ limits, eyeposition }) => limits || eyeposition), starts = new Map(scenes.map(scene => [scene, scene.limits]))
  // Places in a figure count from its lower left corner. A scene inside another one comes after it.
  const sharpness = () => Math.min(canvas.width / size[0], canvas.height / size[1])
  const inFigure = ([x, y]) => [(x - canvas.width / 2) / sharpness() + size[0] / 2, (canvas.height / 2 - y) / sharpness() + size[1] / 2]
  const sceneAt = ([x, y]) => scenes.findLast(({ area }) => x >= area[0] && x <= area[0] + area[2] && y >= area[1] && y <= area[1] + area[3])

  // The keys and buttons that are down, by their numbers.
  const down = new Set()
  const isOn = setting => {
    if (!Array.isArray(setting)) return setting === true || down.has(setting)
    const [how, ...parts] = setting
    if (how === 'not') return !isOn(parts[0])
    return how === 'or' ? parts.some(isOn) : parts.every(isOn) && (how === 'and' || down.size === parts.length)
  }
  const axes = ({ controls }) => ['x', 'y', 'z'].map(axis => isOn(controls[`fix_${axis}_key`]))

  // Where the mouse is, the scene that the user has clicked last, what a drag does there, and where it began.
  let mouse = [0, 0], scene, action, corner, clicked = 0
  const showAll = () => { scene.limits ? scene.change({ limits: starts.get(scene) }) : scene.center(); later() }
  const shift = (scene, right, up) => {
    const { unit, controls: { mouse_translationspeed: speed = 1 } } = scene
    scene.translate(-right * speed * unit[0], -up * speed * unit[1], 0, axes(scene))
    later()
  }
  const zoom = step => {
    const scene = sceneAt(mouse), { scroll_mod, zoombutton, cad, zoom_shift_lookat } = scene?.controls ?? {}
    if (!isOn(scroll_mod ?? zoombutton)) return false
    scene.zoom(step(scene), scene.limits || cad || zoom_shift_lookat ? mouse : undefined)
    later()
    return true
  }

  // `add_rectangle!` in `html.jl` has put the rectangle into the last child of each flat scene. Its points are the corners of the scene and those of the
  // rectangle, each time around from the lower left one.
  const rectangle = () => scene.children.at(-1).plots[0]
  const around = (left, low, right, high) => [left, low, right, low, right, high, left, high]
  // The left and right side of the rectangle, and its lower and upper side, in pixels from the corner of the scene. It ends at the edges of the scene.
  const sides = () => [0, 1].map(i => [corner, mouse].map(at => Math.min(Math.max(at[i] - scene.area[i], 0), scene.area[2 + i])).sort((a, b) => a - b))
  function select() {
    const [[left, right], [low, high]] = sides(), [, , width, height] = scene.area
    rectangle().change({ visible: true, positions: new Float32Array([...around(0, 0, width, height), ...around(left, low, right, high)]) })
    later()
  }
  // Show what is in the rectangle, and hide it. A click leaves the scene as it is.
  function choose() {
    const { limits, unit } = scene, chosen = sides()
    if (chosen.every(([low, high]) => high - low > 4)) scene.change({ limits: chosen.flatMap((side, i) => side.map(at => limits[2 * i] + at * unit[i])) })
    rectangle().change({ visible: false })
    later()
  }

  // The keys move the last 3D scene that the user has clicked, for as long as they are down.
  let flies = 0
  function fly() {
    if (!scene?.eyeposition) return void (flies = 0)
    const { controls, eyeposition, lookat, unit, area } = scene, now = performance.now(), seconds = (now - flies) / 1000
    const between = (more, less) => (isOn(controls[more + '_key']) - isOn(controls[less + '_key'])) * seconds
    const move = [between('right', 'left'), between('up', 'down'), between('backward', 'forward')]
    const turn = [between('tilt_up', 'tilt_down'), between('pan_left', 'pan_right'), between('roll_counterclockwise', 'roll_clockwise')]
    const wider = between('zoom_out', 'zoom_in'), opens = between('increase_fov', 'decrease_fov'), step = 1 + controls.keyboard_zoomspeed * seconds, isMoving = list => list.some(by => by)
    const shown = controls.keyboard_translationspeed * unit[1] * area[3], far = controls.keyboard_translationspeed * Math.hypot(...eyeposition.map((x, i) => x - lookat[i]))
    if (isMoving(move)) scene.translate(shown * move[0], shown * move[1], far * move[2], axes(scene))
    if (isMoving(turn)) scene.rotate(...turn.map(by => by * controls.keyboard_rotationspeed), axes(scene))
    if (wider) scene.zoom(step ** Math.sign(wider))
    if (opens) scene.change({ fov: Math.min(Math.max(scene.fov * step ** Math.sign(opens), 0.1), 179) })
    if (isMoving([...move, ...turn, wider, opens])) later()
    flies = down.size && now
    if (flies) requestAnimationFrame(fly)
  }

  const does = {
    [MOVE](_, x, y) {
      const [left, low] = mouse
      mouse = inFigure([x, y])
      const right = mouse[0] - left, up = mouse[1] - low, under = action ? scene : sceneAt(mouse)
      canvas.style.cursor = !under ? '' : under.limits && (!action || action === 'select') ? 'crosshair' : action ? 'grabbing' : 'grab'
      if (action === 'select') select()
      if (action === 'move') shift(scene, right, up)
      if (action === 'turn') {
        const angle = 0.008 * scene.controls.mouse_rotationspeed
        scene.rotate(angle * up, -angle * right, 0, axes(scene), mouse)
        later()
      }
    },
    [BUTTON](button, isDown) {
      if (!isDown) {
        down.delete(button)
        if (action === 'select') choose()
        action = undefined
        if (!scene || String(corner) !== String(mouse)) return
        const now = performance.now()
        if (now - clicked < 350) showAll()
        clicked = now
        return
      }
      down.add(button)
      scene = sceneAt(mouse)
      corner = mouse
      if (!scene) return
      const { rotation_button, translation_button, panbutton, reset: shows } = scene.controls
      if (isOn(shows)) showAll()
      else action = isOn(translation_button ?? panbutton) ? 'move' : isOn(rotation_button) ? 'turn' : scene.limits && button === LEFT && 'select'
    },
    [KEY](key, isDown) {
      isDown ? down.add(key) : down.delete(key)
      if (!isDown || !scene) return false
      if (isOn(scene.controls.reset)) showAll()
      if (scene.eyeposition && !flies) { flies = performance.now(); requestAnimationFrame(fly) }
      return Object.values(scene.controls).flat(9).includes(key)
    },
    // `gestures.js` counts 40 pixels as one step, and Makie's cameras 100.
    [SCROLL]: (_, x, y) => zoom(({ limits, controls }) => limits ? (1 - controls.zoomspeed) ** (y / 2.5) : (1 + 0.1 * controls.mouse_zoomspeed) ** (-y / 2.5)),
    [PINCH]: (_, more) => zoom(() => 1 / (1 + more)),
  }
  // A finger on the figure always moves the figure, in all directions, and scrolls the webpage beside it. If nothing here can move, it scrolls the webpage here too.
  if (!scenes.length) return
  canvas.style.touchAction = 'none'
  listen(canvas, signal, {
    tell: (kind, code, x, y) => does[kind]?.(code, x, y),
    movable: place => { const scene = sceneAt(inFigure(place)); return scene?.limits && scene },
    shift: (scene, [right, down]) => shift(scene, right / sharpness(), -down / sharpness()),
    zoom(scene, step, at) { scene.zoom(step, inFigure(at)); later() },
    coastTime: () => 0,
  })
}
