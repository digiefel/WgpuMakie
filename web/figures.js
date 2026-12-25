// Figures that `save` wrote, in a web page of your own:
//
//     import { open } from './figures/viewer.js'
//     const viewer = await open(canvas)
//     const before = await viewer.load('before.html'), after = await viewer.load('after.html')
//     viewer.draw(before)
//     viewer.draw(before, after, 0.3)                            a moment between the two
//     await viewer.compile(before, after)                        so that all pictures of the two show at once
//     const [ax, space] = after.content                          an Axis and an LScene, for example, as in Makie
//     ax.scene.plots[0].change({ markersize: 12 })
//     const [low, high] = await ax.scene.plots[0].dataLimits(0, 10)   the lowest and the highest y between two values of x
//     space.scene.change({ eyeposition: [4, 0, 2] })
//
// The viewer draws only when the page calls `draw`, and once more when the shaders for this picture are ready. Until then, the canvas keeps the
// picture before. So scrolling, sliders and motion are up to the page. `html.jl` puts this file, `core.js`, `host.js` and the two WebAssembly files into one, `viewer.js`.
import { load, openFigure, unpackFigure } from './core.js'

/**
 * Open a viewer on `canvas`. It can load many figures, and draws one of them or a moment between two.
 *
 * @param {HTMLCanvasElement} canvas
 */
export async function open(canvas) {
  // `html.jl` writes the two constants: the core of the viewer and the functions of Makie.
  load(await unpack(CORE))
  const camera = cameraOf((await WebAssembly.instantiate(await unpack(MAKIE))).instance.exports), core = await openFigure(canvas)
  let count = 0
  return {
    /**
     * Load a figure from the page that `save` wrote: its address, or `document` if it is this page.
     *
     * @param {string | URL | Document} source
     * @returns {Promise<Figure>}
     */
    async load(source) {
      const file = await readPage(source), state = ++count
      core.take(file.messages, file.arrays, state)
      return new Figure(file, state, (messages, arrays) => core.take(messages, arrays, state), camera, (...asked) => core.limits(...asked, state))
    },
    /**
     * Draw a figure, or the moment between two: `first` at 0, `second` at 1. The page sets `width` and `height` of the canvas, the number of its pixels.
     * The figure is as large as they allow, in the middle of the canvas, and its background fills the rest.
     *
     * The first picture of a figure needs new shaders. While they compile, the canvas keeps the picture before. Then the viewer draws the new one by itself.
     *
     * Returns whether the next picture is another one, because an animation runs or the shaders are not ready. The page then draws again in the next frame.
     *
     * @param {Figure} first
     * @param {Figure} [second]
     * @param {number} [moment]
     * @returns {boolean}
     */
    draw: (first, second = first, moment = 0) => core.drawSaved(first.state, second.state, moment),
    /**
     * Compile all shaders for these figures, and for the moments between each and the next, so that `draw` shows them at once. The canvas keeps its
     * picture. Wait for this before the reader sees the canvas, or before a transition begins.
     *
     * @param {...Figure} figures
     */
    compile: (...figures) => core.compile(figures.flatMap(({ state }, i) => i ? [[figures[i - 1].state, state, 0.5], [state, state, 0]] : [[state, state, 0]])),
    /** Give all memory back. */
    close: () => core.close(),
  }
}

/**
 * A figure in a viewer, with the structure that it has in Makie. `size` is its width and height, `content` has its blocks, such as an `Axis`, and
 * `scene` is the scene of the whole figure.
 */
class Figure {
  constructor({ size, scene, content, arrays }, state, write, camera, limits) {
    // `lastArray` is the highest number of an array, so that a new one gets another.
    const viewer = { write, camera, limits, arrays, lastArray: Math.max(...arrays.keys()) }, scenes = []
    Object.assign(this, { state, size, scene: new Scene(scene, viewer, scenes) })
    this.content = content.map(block => new Block(block, scenes))
  }
}

/** What the figure consists of, such as an `Axis` or a `Legend`: its `type`, its `scene` with what the user plots, and its `blockscene` with all else, such as ticks. */
class Block {
  constructor({ type, scene, blockscene }, scenes) {
    this.type = type
    if (scene !== undefined) this.scene = scenes[scene]
    if (blockscene !== undefined) this.blockscene = scenes[blockscene]
  }
}

/** A part of the figure with a camera of its own. It has `plots`, and `children`, the scenes inside it. `area` is its place in the figure: left, bottom, width and height. */
class Scene {
  #viewer
  #camera
  #known
  constructor({ camera, plots, children, ...values }, viewer, scenes) {
    this.#viewer = viewer
    this.#camera = camera
    this.#known = ['limits', 'eyeposition', 'lookat', 'upvector'].filter(name => name in values)
    // A block finds its scene by its place in this list.
    scenes.push(this)
    Object.assign(this, values, { plots: plots.map(plot => new Plot(plot, viewer)), children: children.map(child => new Scene(child, viewer, scenes)) })
  }
  /**
   * Move the camera. The next picture shows it. A 3D scene has `eyeposition`, `lookat` and `upvector`. A flat scene with Makie's `cam2d!` has
   * `limits`: left, right, low and high, as for `limits!` in Makie. The scene of an `Axis` can't move, because Makie computes its ticks in Julia.
   *
   * @param {Record<string, number[]>} values
   */
  change(values) {
    if (!this.#camera) fail('A page can move only a 3D scene, or a flat one with `cam2d!`.')
    check('This scene', values, this.#known)
    Object.assign(this, values)
    const { number, settings, lens } = this.#camera, { limits, eyeposition, lookat, upvector, area } = this
    const matrices = this.#viewer.camera(settings, [...limits ?? [...eyeposition, ...lookat, ...upvector], ...lens, area[2], area[3]])
    this.#viewer.write(messages([{ op: 'put_scene', number, ...matrices }]), new Map())
  }
}

/** A plot: its `type`, such as `Scatter`, the present values of what can change, and `plots`, the simpler ones that it consists of. */
class Plot {
  #viewer
  #own
  #known
  constructor({ type, visible, plots, ...own }, viewer) {
    this.#viewer = viewer
    this.#own = own
    Object.assign(this, { type, visible })
    for (const [name, { value, array, type, width }] of Object.entries(own.attributes ?? {})) this[name] = array ? { values: numbersOf(viewer.arrays.get(array), type), width } : value
    for (const [name, { value }] of Object.entries(own.animation?.parameters ?? {})) this[name] = value
    this.#known = Object.keys(this).filter(name => name !== 'type')
    this.plots = plots.map(plot => new Plot(plot, viewer))
  }

  /**
   * Change the plot. The next picture shows it.
   *
   * It has `positions`, `color`, `linewidth`, `markersize` and `visible`, as far as Makie has them for its type, and the parameters of its
   * animation by their own names. `markersize` is one number. Points, colors and widths are either one value for all, such as
   * `[1, 0, 0, 1]`, or a typed array with the numbers of all points one after the other. Positions are those after the scale of the axis: on a
   * `log10` axis, x = 100 has the position 2. A `Float32Array` of colors has a number for each point, which the colormap of the plot turns into
   * a color. A `Uint8Array` has red, green, blue and alpha for each, up to 255.
   *
   * @param {Record<string, number | boolean | number[] | Float32Array | Uint8Array>} values
   */
  change(values) {
    const { number, attributes, animation } = this.#own, sent = [], arrays = new Map(), changed = {}, plot = {}
    this.#checkSingle()
    check(`This ${this.type}`, values, this.#known)
    for (const [name, value] of Object.entries(values)) {
      const parameter = animation?.parameters[name], attribute = attributes[name]
      let present = value
      if (parameter) {
        const { place, types } = parameter, given = [value].flat()
        if (given.length !== types.length) fail(`"${name}" of this ${this.type} has ${types.length} numbers, and not ${given.length}.`)
        // The words of all parameters, as the shader has them. `types` has a letter for each: a decimal, a whole or a natural number.
        animation.words = Uint32Array.from(animation.words)
        given.forEach((number, i) => { new { f: Float32Array, i: Int32Array, u: Uint32Array }[types[i]](animation.words.buffer)[place + i] = number })
      } else if (name === 'visible') {
        plot.visible = value
      } else if (attribute.each) {
        for (const [part, numbers] of Object.entries(attribute.each)) changed[part] = numbers.map(number => number * value)
      } else if (ArrayBuffer.isView(value)) {
        const type = Object.keys(TYPES).find(type => value instanceof TYPES[type]), width = attribute.takes[type]
        if (!width) fail(`"${name}" of this ${this.type} can't be a ${value.constructor.name}.`)
        if (value.length % width) fail(`"${name}" of this ${this.type} has ${width} numbers for each point, so ${value.length} are not a whole number of points.`)
        const count = value.length / width, size = attribute.size?.reduce((a, b) => a * b) === count ? attribute.size : [count]
        attribute.array ??= ++this.#viewer.lastArray
        sent.push({ op: 'put_array', number: attribute.array, width, size, dtype: type })
        arrays.set(attribute.array, new Uint8Array(value.buffer, value.byteOffset, value.byteLength))
        changed[attribute.name] = { array: attribute.array }
        present = { values: value, width }
      } else {
        changed[attribute.name] = value
      }
      this[name] = present
    }
    // Something shows through a color with an alpha below 1, so the viewer has to draw what is behind it.
    if (values.color && isClear(values.color)) plot.opaque = false
    sent.push({ op: 'change_plot', number, ...plot, attributes: changed })
    if (animation) sent.push({ op: 'put_parameters', number: animation.number, parameters: animation.words })
    this.#viewer.write(messages(sent), arrays)
  }

  /**
   * The lowest and the highest y between two values of x, as `data_limits(plot, left..right)` finds them in Julia, or `undefined` if nothing is
   * there. The values are those after the scale of the axis: see `change`. The graphics card finds them, so they come a picture or two later. A
   * hidden plot has no limits.
   *
   * @param {number} left
   * @param {number} right
   * @returns {Promise<[number, number] | undefined>}
   */
  async dataLimits(left, right) {
    this.#checkSingle()
    return this.#viewer.limits(this.#own.number, left, right)
  }

  #checkSingle() {
    if (!this.#own.number) fail(`This ${this.type} consists of other plots. Use those, which are in its \`plots\`.`)
  }
}

const TYPES = { f32: Float32Array, u8: Uint8Array }
const fail = message => { throw new Error(message) }
function check(what, values, known) {
  for (const name in values) if (!known.includes(name)) fail(`${what} has no "${name}" that can change, but ${known.map(name => `"${name}"`).join(', ')}.`)
}
const isClear = color => color instanceof Uint8Array ? color.some((value, i) => i % 4 === 3 && value < 255) : Array.isArray(color) && color[3] < 1

// An array of the file as numbers. It can begin at any byte, but numbers of 4 bytes need a multiple of 4.
function numbersOf(bytes, type) {
  const { buffer, byteOffset, byteLength } = bytes.byteOffset % 4 ? bytes.slice() : bytes
  return new TYPES[type](buffer, byteOffset, byteLength / TYPES[type].BYTES_PER_ELEMENT)
}

// Makie's function for the matrices of a camera with these settings. It reads and writes the numbers in its memory: see `gen/makie/camera.jl`.
function cameraOf(makie) {
  const place = makie.memory.grow(1) * 65536
  return (settings, given) => {
    const numbers = new Float64Array(makie.memory.buffer, place, makie.camera_numbers())
    numbers.set(given)
    makie[settings](BigInt(place))
    return { projection: [...numbers.subarray(18, 34)], projectionview: [...numbers.subarray(34)] }
  }
}

// ## Reading

// The arrays in files of their own. Figures that have the same array share its file, so the page loads it once.
const files = new Map()
const get = async url => { const answer = await fetch(url); return answer.ok ? answer : fail(`${url} could not be loaded: ${answer.status} ${answer.statusText}`) }

// A page of `save` has two elements with the figure: `structure` is JSON, and `description` has the bytes of `describe!`.
async function readPage(source) {
  const isPage = source instanceof Document, url = isPage ? source.baseURI : new URL(source, document.baseURI)
  const page = isPage ? source : new DOMParser().parseFromString(await (await get(url)).text(), 'text/html')
  const structure = page.getElementById('structure'), description = page.getElementById('description')
  if (!structure || !description) fail(`${url} is not a page that WgpuMakie saved.`)
  const figure = JSON.parse(structure.textContent), { messages, arrays } = unpackFigure(await unpack(description.textContent))
  await Promise.all(Object.entries(figure.files).map(async ([number, name]) => {
    const file = new URL(name, url).href
    if (!files.has(file)) files.set(file, get(file).then(async answer => new Uint8Array(await answer.arrayBuffer())))
    arrays.set(Number(number), await files.get(file))
  }))
  return { ...figure, messages, arrays }
}

// The bytes of a text in Base64, which are compressed with gzip.
async function unpack(text) {
  const bytes = Uint8Array.fromBase64?.(text) ?? Uint8Array.from(atob(text), letter => letter.charCodeAt(0))
  return new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer())
}

// ## Writing messages

// The viewer reads messages in MessagePack: see `figure.jl`. All kinds of values that they need are here.
function messages(list) {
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
