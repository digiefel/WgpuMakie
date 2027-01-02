// Figures that `save` wrote, in a webpage of your own:
//
//     import { open } from './figures/viewer.js'
//     const viewer = await open(canvas)
//     const before = await viewer.load('before.html'), after = await viewer.load('after.html')
//     viewer.draw(before)
//     viewer.draw(before, after, 0.3)                            a moment between the two
//     await viewer.compile(before, after)                        so that all frames of the two show at once
//     const [ax, space] = after.content                          an Axis and an LScene, for example, as in Makie
//     ax.scene.plots[0].change({ markersize: 12 })
//     const [low, high] = await ax.scene.plots[0].dataLimits(0, 10)   the lowest and the highest y between two values of x
//     space.scene.change({ eyeposition: [4, 0, 2] })
//     space.scene.rotate(0, 0.1)                                 turn, move and zoom as Makie does
//
// The viewer draws only when your JavaScript calls `draw`. If the shaders for this frame are not ready, or the graphics card is still busy with the last two
// frames, the canvas keeps the frame before, and the viewer draws the new one by itself as soon as it can. So scrolling, sliders and motion are
// up to your JavaScript. `web_viewer.jl` puts this file, `core.js`, `host.js` and `core.wasm` into one, `viewer.js`.
import { load, openFigure, unpackFigure } from './core.js'
import { controlScenes } from './control.js'

/**
 * Open a viewer on `canvas`. It can load many figures, and draws one of them or a moment between two.
 *
 * @param {HTMLCanvasElement} canvas
 */
export async function open(canvas) {
  // `web_viewer.jl` writes the constants: the core of the viewer and its parts.
  load(await unpack(CORE))
  const core = await openFigure(canvas, { parts: PART_BITS }), camera = cameraOf(core.functions)
  // For each file with an array, the figures that came with it, and the number of the array in each. A later figure with the same file uses the same
  // place on the graphics card, if one of them still has these values.
  const places = new Map(), ended = new AbortController()
  let count = 0
  return {
    /**
     * Load a figure from the HTML file that `save` wrote: its address, or `document` for the figure in this file.
     *
     * @param {string | URL | Document} source
     * @returns {Promise<Figure>}
     */
    async load(source) {
      const { files, messages, arrays, parts, ...figure } = await readWebpage(source), state = ++count
      needs(parts)
      const isThere = ([number, address]) => places.get(address)?.some(place => core.share(state, number, place))
      const missing = files.filter(file => !isThere(file))
      const loaded = await Promise.all(missing.map(([, address, width]) => read(address, width)))
      // Another figure with the same file can have come in the meantime.
      missing.forEach((file, i) => isThere(file) || arrays.set(file[0], loaded[i]))
      for (const [number, address] of files) places.set(address, [...places.get(address) ?? [], [state, number]])
      core.take(messages, arrays, state)
      return new Figure(figure, state, core, camera)
    },
    /**
     * Draw a figure, or the moment between two: `first` at 0, `second` at 1. Set `width` and `height` of the canvas yourself, the number of its pixels.
     * The figure is as large as they allow, in the middle of the canvas, and its background fills the rest.
     *
     * The first frame of a figure needs new shaders. While they compile, the canvas keeps the frame before. Then the viewer draws the new one by itself.
     *
     * If the graphics card hasn't finished the last two frames, the viewer also draws the new one later, so that the reader never sees what they did
     * several frames ago.
     *
     * A few seconds after the last frame, the viewer gives back the memory that only frames need. The next one makes it again.
     * A canvas that is out of sight for that long has only one pixel, until it comes back or `draw` is called. So call `draw` before you copy the canvas with
     * `toDataURL` or print the webpage.
     *
     * Returns whether the next frame is another one, because an animation runs or this one was not drawn yet. Then call `draw` again in the next frame.
     *
     * `time` is the time for the animations, in seconds from any start, and by default that of the webpage. An animation pauses while it stays the same.
     *
     * @param {Figure} first
     * @param {Figure} [second]
     * @param {number} [moment]
     * @param {number} [time]
     * @returns {boolean}
     */
    draw(first, second = first, moment = 0, time) {
      if (first !== second) needs(['moments'])
      return core.drawSaved(first.state, second.state, moment, time)
    },
    /**
     * Compile all shaders for these figures, and for the moments between each and the next, so that `draw` shows them at once. The canvas keeps its
     * frame. Wait for this before the reader sees the canvas, or before a transition begins.
     *
     * @param {...Figure} figures
     */
    compile(...figures) {
      if (figures.length > 1) needs(['moments'])
      return core.compile(figures.flatMap(({ state }, i) => i ? [[figures[i - 1].state, state, 0.5], [state, state, 0]] : [[state, state, 0]]))
    },
    /**
     * Let the user turn, move and zoom the scenes of a figure that have a camera of Makie, with the mouse, fingers and keys. `control.js` has a table of what does what. `later` has to draw
     * the figure. The viewer calls it after each change, which can be often before the next frame.
     *
     * One finger on the figure moves the scene in all directions, and beside the figure it scrolls the webpage. So on a phone, leave some space beside a figure.
     *
     * The movements call `rotate`, `translate` and `zoom` of the scene, so a function of your own in their place changes what they do. With this one, the scene never zooms out:
     *
     *     const zoom = scene.zoom.bind(scene)
     *     scene.zoom = (step, at) => { if (step < 1) zoom(step, at) }
     *
     * @param {Figure} figure
     * @param {() => void} later
     */
    control(figure, later) {
      if (PARTS.includes('camera_numbers')) controlScenes(figure, canvas, ended.signal, later)
    },
    /** Give all memory back. */
    close() { ended.abort(); core.close() },
  }
}

/**
 * A figure in a viewer, with the structure that it has in Makie. `size` is its width and height, `content` has its blocks, such as an `Axis`, and
 * `scene` is the scene of the whole figure.
 */
class Figure {
  constructor({ size, scene, content, free_array }, state, core, camera) {
    // `freeArray` is the number for the next new array.
    const viewer = { core, state, camera, freeArray: free_array }, scenes = []
    Object.assign(this, { state, size, scene: new Scene(scene, viewer, scenes) })
    this.content = content.map(block => new Block(block, scenes))
  }
}

/** What the figure consists of, such as an `Axis` or a `Legend`: its `type`, its `scene` with what the user plots, and its `blockscene` with all else, such as ticks. */
class Block {
  constructor({ type, scene, blockscene }, scenes) {
    this.type = type
    this.scene = scenes[scene]
    this.blockscene = scenes[blockscene]
  }
}

/**
 * A part of the figure with a camera of its own. It has `plots`, and `children`, the scenes inside it. `area` is its place in the figure: left, bottom, width and height.
 * `controls` has the buttons, keys and speeds of the camera, with their names in Makie, such as `rotation_button`.
 */
class Scene {
  #viewer
  #camera
  #known
  constructor({ camera, plots, children, ...values }, viewer, scenes) {
    this.#viewer = viewer
    this.#camera = camera
    this.#known = ['limits', 'eyeposition', 'lookat', 'upvector', 'fov', 'near', 'far'].filter(name => name in values)
    // A block finds its scene by its place in this list.
    scenes.push(this)
    Object.assign(this, values, { plots: plots.map(plot => new Plot(plot, viewer)), children: children.map(child => new Scene(child, viewer, scenes)) })
  }
  /**
   * Move the camera. The next frame shows it. A 3D scene has `eyeposition`, `lookat`, `upvector`, `fov`, `near` and `far`. A flat scene with Makie's `cam2d!` has
   * `limits`: left, right, low and high, as for `limits!` in Makie. The scene of an `Axis` can't move, because Makie computes its ticks in Julia.
   *
   * @param {Record<string, number | number[]>} values
   */
  change(values) {
    if (!this.#camera) fail(NOT_MOVABLE)
    check('This scene', values, this.#known)
    Object.assign(this, values)
    const { number, is_perspective, clipping } = this.#camera, { numbers } = this.limits ? this.#compute('camera_flat') : this.#compute('camera', is_perspective, clipping)
    const matrices = { projection: [...numbers.subarray(18, 34)], projectionview: [...numbers.subarray(34)] }
    this.#viewer.core.take(messages([{ op: 'put_scene', number, ...matrices }]), new Map(), this.#viewer.state)
  }

  // The next three do what Makie's functions `rotate_cam!`, `translate_cam!` and `zoom!` do in Julia, with the same numbers. A drag, a scroll or
  // inertia is a series of such small steps: see `control.js`.
  /**
   * Turn a 3D scene, as `rotate_cam!(scene, Vec3d(x, y, z))` does. The angles are in radians: `x` is up and down, `y` is to the sides, and `z` is
   * around the direction of view.
   *
   * @param {number} x
   * @param {number} y
   * @param {number} [z]
   * @param {boolean[]} [axes] Turn only around these of the axes x, y and z, as Makie does while the user holds one of those keys.
   * @param {[number, number]} [at] The place of the pointer, for a camera with `circular_rotation`. It counts from the lower left corner of the figure.
   */
  rotate(x, y, z = 0, axes = NO_AXES, at) {
    if (this.limits) fail('A flat scene does not turn.')
    const { has_fixed_axis, is_around_lookat, circles } = this.#camera ?? {}, [left, bottom] = this.area, [mouseX, mouseY] = at ?? [left, bottom]
    this.#move('rotate', x, y, z, mouseX - left, mouseY - bottom, has_fixed_axis, is_around_lookat, ...at ? circles : NO_AXES, ...axes)
  }
  /**
   * Move the camera to the right, up, and in a 3D scene also backwards, as `translate_cam!(scene, camera, Vec3d(x, y, z))` does. The numbers are lengths in the
   * data, and `unit` has the length that one unit of the figure shows. So this moves the scene with a pointer that went `right` and `up`:
   *
   *     scene.translate(-right * scene.unit[0], -up * scene.unit[1])
   *
   * @param {number} x
   * @param {number} y
   * @param {number} [z]
   * @param {boolean[]} [axes] Move only along these of the axes x, y and z.
   */
  translate(x, y, z = 0, axes = NO_AXES) {
    this.limits ? this.#move('translate_flat', x, y) : this.#move('translate', x, y, z, ...axes)
  }
  /**
   * Show `step` times as much, as `zoom!(scene, step)` does: 0.9 zooms in, and 1.1 zooms out. In a flat scene, `step` can also be two numbers, for
   * x and y, so that `[0.9, 1]` stretches x alone. The point `at` of the figure stays where it is, for
   * example the place of the pointer. It counts from the lower left corner of the figure, as `area` does. Without it, that is the middle of the scene.
   *
   * @param {number | [number, number]} step
   * @param {[number, number]} [at]
   */
  zoom(step, at) {
    const [left, bottom, width, height] = this.area, [x, y] = at ?? [left + width / 2, bottom + height / 2]
    if (this.limits) return this.#move('zoom_flat', ...Array.isArray(step) ? step : [step, step], x - left, y - bottom)
    if (Array.isArray(step)) fail('A 3D scene zooms by one number.')
    this.#move('zoom', step, x - left, y - bottom, this.#camera?.is_perspective, !!at && this.controls?.cad)
  }
  /** Show all data of a 3D scene from the same side, as `center!(scene)` does. */
  center() {
    if (this.limits) fail('A flat scene has no center.')
    this.#move('center', this.#camera?.is_perspective, this.#camera?.clipping, ...this.#camera?.box ?? [])
  }
  /** The width and the height in the data that one unit of the figure shows. In a 3D scene, this is so at the point that the camera looks at. */
  get unit() {
    const [, , width, height] = this.area, { limits } = this
    if (limits) return [(limits[1] - limits[0]) / width, (limits[3] - limits[2]) / height]
    const { result } = this.#compute('unit', this.#camera?.is_perspective)
    return [result, result]
  }

  #move(name, ...given) {
    const { numbers } = this.#compute(name, ...given), moved = {}
    let at = 0
    for (const name of this.#known) moved[name] = this[name].length ? [...numbers.subarray(at, at += this[name].length)] : numbers[at++]
    this.#camera.lens = [...numbers.subarray(at, at + this.#camera.lens.length)]
    this.change(moved)
  }

  // Call a function of `gen/core/cameras.jl`, which finds the camera at the start of `numbers` and changes them.
  #compute(name, ...given) {
    if (!this.#camera) fail(NOT_MOVABLE)
    return this.#viewer.camera(name, [...this.#known.flatMap(name => this[name]), ...this.#camera.lens, this.area[2], this.area[3]], given)
  }
}

/**
 * A plot: its `type`, such as `Scatter`, the present values of what can change, and `plots`, the simpler ones that it consists of.
 *
 * Values of all points, such as `positions`, are only on the graphics card. `await plot.positions` gives a copy of them, a typed array.
 */
class Plot {
  #viewer
  #own
  #known
  constructor({ type, visible, plots, ...own }, viewer) {
    this.#viewer = viewer
    this.#own = own
    Object.assign(this, { type, visible })
    for (const [name, attribute] of Object.entries(own.attributes ?? {})) this.#show(name, attribute.value)
    if (own.shader) own.shader.words = Uint32Array.from(own.shader.words)
    for (const [name, parameter] of Object.entries(own.shader?.parameters ?? {})) {
      const numbers = wordsOf(parameter, own.shader.words).map(([words, at]) => words[at])
      this[name] = numbers.length > 1 ? numbers : numbers[0]
    }
    this.#known = Object.keys(this).filter(name => name !== 'type')
    this.plots = plots.map(plot => new Plot(plot, viewer))
  }

  /**
   * Change the plot. The next frame shows it.
   *
   * It has `positions`, `color`, `linewidth`, `markersize` and `visible`, as far as Makie has them for its type, and by their own names the parameters of its
   * animation, or of the transition to its figure. `markersize` is one number. Points, colors and widths are either one value for all, such as
   * `[1, 0, 0, 1]`, or a typed array with the numbers of all points one after the other. Positions are those after the scale of the axis: on a
   * `log10` axis, x = 100 has the position 2. A `Float32Array` of colors has a number for each point, which the colormap of the plot turns into
   * a color. A `Uint8Array` has red, green, blue and alpha for each, up to 255.
   *
   * @param {Record<string, number | boolean | number[] | Float32Array | Uint8Array>} values
   */
  change(values) {
    const number = this.#number(), { attributes, shader } = this.#own, sent = [], arrays = new Map(), changed = {}, plot = {}
    check(`This ${this.type}`, values, this.#known)
    for (const [name, value] of Object.entries(values)) {
      const parameter = shader?.parameters[name], attribute = attributes[name]
      if (parameter) {
        const given = [value].flat(), places = wordsOf(parameter, shader.words)
        if (given.length !== places.length) fail(`"${name}" of this ${this.type} has ${places.length} numbers, and not ${given.length}.`)
        places.forEach(([words, at], i) => { words[at] = given[i] })
        plot.parameters = shader.words
      } else if (name === 'visible') {
        plot.visible = value
      } else if (attribute?.each) {
        for (const [part, numbers] of Object.entries(attribute.each)) changed[part] = numbers.map(number => number * value)
      } else if (ArrayBuffer.isView(value)) {
        const { array, ...shape } = this.#newArray(name, attribute, value)
        sent.push({ op: 'put_array', number: array, ...shape })
        arrays.set(array, new Uint8Array(value.buffer, value.byteOffset, value.byteLength))
        changed[attribute.name] = { array }
      } else if (attribute) {
        changed[attribute.name] = value
      }
      this.#show(name, ArrayBuffer.isView(value) ? undefined : value)
    }
    // Something shows through a color with an alpha below 1, so the viewer has to draw what is behind it.
    if (values.color && isClear(values.color)) plot.opaque = false
    if (Object.keys(changed).length) plot.attributes = changed
    sent.push({ op: 'change_plot', number, ...plot })
    // The functions of an animation for elements are a part of their own.
    if (plot.parameters && shader.number) sent.push({ op: 'put_parameters', number: shader.number, parameters: shader.words })
    this.#viewer.core.take(messages(sent), arrays, this.#viewer.state)
  }

  /**
   * The lowest and the highest y between two values of x, as `WgpuMakie.data_limits(plot, left..right)` finds them in Julia, or `undefined` if nothing is
   * there. The values are those after the scale of the axis: see `change`. The graphics card finds them, so they come a frame or two later. A
   * hidden plot has no limits.
   *
   * @param {number} left
   * @param {number} right
   * @returns {Promise<[number, number] | undefined>}
   */
  async dataLimits(left, right) {
    return this.#viewer.core.limits(this.#viewer.state, this.#number(), left, right)
  }

  // The number of the plot in the core. A plot that consists of others has none.
  #number() {
    return this.#own.number ?? fail(`This ${this.type} consists of other plots. Use those, which are in its \`plots\`.`)
  }

  // Show a value. Without one, it is an array, which only the graphics card has.
  #show(name, value) {
    const { core, state } = this.#viewer, attribute = this.#own.attributes?.[name]
    const read = async () => new TYPES[attribute.type](await core.array(state, attribute.array))
    Object.defineProperty(this, name, { enumerable: true, configurable: true, ...value === undefined ? { get: read } : { value } })
  }

  // The number and the shape of the array that gives an attribute the numbers of `value`.
  #newArray(name, attribute, value) {
    const dtype = Object.keys(TYPES).find(type => value instanceof TYPES[type]), width = attribute.takes[dtype], count = value.length / width
    if (!width) fail(`"${name}" of this ${this.type} can't be a ${value.constructor.name}.`)
    if (value.length % width) fail(`"${name}" of this ${this.type} has ${width} numbers for each point, so ${value.length} are not a whole number of points.`)
    // A picture keeps its rows and columns if it still has as many values.
    const size = attribute.size?.reduce((a, b) => a * b) === count ? attribute.size : [count]
    // An animation writes into the array that it computes, so the new values need another.
    if (!attribute.array || attribute.is_computed) Object.assign(attribute, { array: this.#viewer.freeArray++, is_computed: false })
    Object.assign(attribute, { type: dtype, size })
    return { array: attribute.array, width, size, dtype }
  }
}

const TYPES = { f32: Float32Array, u8: Uint8Array }
const NO_AXES = [false, false, false]
const NOT_MOVABLE = 'JavaScript can move only a 3D scene, or a flat one with `cam2d!`.'
const fail = message => { throw new Error(message) }
function check(what, values, known) {
  for (const name in values) if (!known.includes(name)) fail(`${what} has no "${name}" that can change, but ${known.map(name => `"${name}"`).join(', ')}.`)
}
// `save` leaves out of the viewer what none of its figures needs.
function needs(parts) {
  const missing = parts.filter(part => !PARTS.includes(part))
  if (missing.length) fail(`This viewer was saved for other figures and lacks: ${missing.join(', ')}. Save all figures that it draws into its folder.`)
}
const isClear = color => color instanceof Uint8Array ? color.some((value, i) => i % 4 === 3 && value < 255) : Array.isArray(color) && color[3] < 1

// Where each number of a parameter is among the words of all parameters, which the shader has: an array and a place in it. `types` has a letter
// for each number: a decimal, a whole or a natural one.
const WORDS = { f: Float32Array, i: Int32Array, u: Uint32Array }
const wordsOf = ({ place, types }, { buffer }) => [...types].map((type, i) => [new WORDS[type](buffer), place + i])

// The functions for a camera. They read and write the numbers in their memory: see `gen/core/cameras.jl`.
function cameraOf(core) {
  // The core also asks for new memory when it needs some, so this page of 65536 bytes stays free for the camera.
  const place = core.memory.grow(1) * 65536
  return (name, camera, given) => {
    const numbers = new Float64Array(core.memory.buffer, place, core.camera_numbers())
    numbers.set(camera)
    return { result: core[name](place, ...given), numbers }
  }
}

// ## Reading

const get = async (url, settings) => { const answer = await fetch(url, settings); return answer.ok ? answer : fail(`${url} could not be loaded: ${answer.status} ${answer.statusText}`) }

// An HTML file of `save` has two elements with the figure: `structure` is JSON, and `description` has the bytes of `describe!`. Its large arrays can be
// in files of their own, and `files` has the number and the address of each, and how many bytes an entry has.
async function readWebpage(source) {
  const isDocument = source instanceof Document, url = isDocument ? source.baseURI : new URL(source, document.baseURI)
  const webpage = isDocument ? source : new DOMParser().parseFromString(await (await get(url)).text(), 'text/html')
  const structure = webpage.getElementById('structure'), description = webpage.getElementById('description')
  if (!structure || !description) fail(`${url} is not a figure that WgpuMakie saved.`)
  const figure = JSON.parse(structure.textContent), { messages, arrays } = unpackFigure(await unpack(description.textContent))
  return { ...figure, messages, arrays, files: Object.entries(figure.files).map(([number, { file, width }]) => [Number(number), new URL(file, url).href, width]) }
}

// The name of a file with an array comes from its bytes, so the browser can always take it from its cache.
const read = async (address, width) => joinRows(await inflate((await get(address, { cache: 'force-cache' })).body), width)

// The bytes of a text in Base64, which are compressed with gzip. Some websites forbid `fetch` of a `data:` address, so this decodes the text itself.
const unpack = async text => inflate(new Blob([Uint8Array.from(atob(text.trim()), letter => letter.charCodeAt(0))]).stream())
const inflate = async stream => new Uint8Array(await new Response(stream.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer())
// A file has the first bytes of all entries of an array, then the second ones, and so on: see `save_arrays` in `html.jl`.
function joinRows(rows, width) {
  const bytes = new Uint8Array(rows.length)
  for (let row = 0, from = 0; row < width; row++) for (let to = row; to < bytes.length; to += width) bytes[to] = rows[from++]
  return bytes
}

// ## Writing messages

// The viewer reads messages in MessagePack: see `figure.jl`. All kinds of values that they need are here.
export function messages(list) {
  const bytes = pack({ op: 'batch', messages: list }), file = new Uint8Array(4 + bytes.length)
  new DataView(file.buffer).setUint32(0, bytes.length, true)
  file.set(bytes, 4)
  return file
}
function pack(value) {
  if (typeof value === 'boolean') return [value ? 0xc3 : 0xc2]
  if (typeof value === 'string') return [0xa0 + value.length, ...new TextEncoder().encode(value)]
  if (typeof value === 'number') {
    const isWhole = Number.isInteger(value) && value >= 0 && value < 2 ** 32, view = new DataView(new ArrayBuffer(isWhole ? 4 : 8))
    isWhole ? view.setUint32(0, value) : view.setFloat64(0, value)
    return [isWhole ? 0xce : 0xcb, ...new Uint8Array(view.buffer)]
  }
  if (Array.isArray(value) || ArrayBuffer.isView(value)) return [0xdc, value.length >> 8, value.length & 255, ...Array.from(value).flatMap(pack)]
  const entries = Object.entries(value)
  return [0x80 + entries.length, ...entries.flatMap(([key, entry]) => [...pack(key), ...pack(entry)])]
}
