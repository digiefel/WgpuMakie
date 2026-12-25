// Figures that `save` wrote, in a web page of your own:
//
//     import { open } from './figures/viewer.js'
//     const viewer = await open(canvas)
//     const before = await viewer.load('before.html'), after = await viewer.load('after.html')
//     viewer.draw(before)
//     viewer.draw(before, after, 0.3)                            a moment between the two
//     await viewer.compile(before, after)                        so that all pictures of the two show at once
//     after.change('lscene 1/scene 1', { eyeposition: [4, 0, 2] })
//     const [low, high] = await after.dataLimits('axis 1/plots/1', 0, 10)
//                                                                the lowest and the highest y of a plot between two values of x
//     after.change('axis 1/plots/1', { markersize: 12 })
//     after.scenes, after.plots                                  the names of all scenes and plots, and what can change in each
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

/** A figure in a viewer. `size` has its width and height. `scenes` and `plots` have these by their names, each with the present values of what can change. */
class Figure {
  #write
  #camera
  #limits
  #lastArray
  constructor({ size, scenes, plots, arrays }, state, write, camera, limits) {
    Object.assign(this, { state, size, scenes: {}, plots: {} })
    this.#write = write
    this.#camera = camera
    this.#limits = limits
    this.#lastArray = Math.max(...arrays.keys())
    for (const [name, { camera, ...part }] of Object.entries(scenes)) this.scenes[name] = withOwn(part, { camera })
    for (const [name, { visible, ...own }] of Object.entries(plots)) {
      const part = { visible }
      for (const [key, { value, array, type, width }] of Object.entries(own.attributes)) part[key] = array ? { values: numbersOf(arrays.get(array), type), width } : value
      for (const [key, { value }] of Object.entries(own.animation?.parameters ?? {})) part[key] = value
      this.plots[name] = withOwn(part, own)
    }
  }

  /**
   * Change a scene or a plot. The next picture shows it.
   *
   * A 3D scene has a camera: `eyeposition`, `lookat` and `upvector`. A flat scene with Makie's `cam2d!` has `limits`: left, right, low and high, as
   * for `limits!` in Makie. A plot has `positions`, `color`, `linewidth`, `markersize` and `visible`, as far as Makie has
   * them for its kind, and the parameters of its animation by their own names. `markersize` is one number. Points, colors and widths are either one value for all, such as
   * `[1, 0, 0, 1]`, or a typed array with the numbers of all points one after the other. Positions are those after the scale of the axis: on a
   * `log10` axis, x = 100 has the position 2. A `Float32Array` of colors has a number for each point, which the colormap of the plot turns into
   * a color. A `Uint8Array` has red, green, blue and alpha for each, up to 255.
   *
   * @param {string} name
   * @param {Record<string, number | boolean | number[] | Float32Array | Uint8Array>} values
   */
  change(name, values) {
    const part = this.scenes[name] ?? this.plots[name] ?? fail(`The figure has no scene or plot "${name}", but ${list({ ...this.scenes, ...this.plots })}.`)
    const known = !part.own.camera ? part : part.limits ? { limits: 0 } : CAMERA
    for (const key in values) if (!(key in known)) fail(`"${name}" has no "${key}" that can change, but ${list(known)}.`)
    part.own.camera ? this.#look(part, values) : this.#set(name, part, values)
  }

  /**
   * The lowest and the highest y of a plot between two values of x, as `data_limits(plot, left..right)` finds them in Julia, or `undefined` if nothing is there. The values
   * are those after the scale of the axis: see `change`. The graphics card finds them, so they come a picture or two later. A hidden plot has
   * no limits.
   *
   * @param {string} name
   * @param {number} left
   * @param {number} right
   * @returns {Promise<[number, number] | undefined>}
   */
  async dataLimits(name, left, right) {
    const { own } = this.plots[name] ?? fail(`The figure has no plot "${name}", but ${list(this.plots)}.`)
    return this.#limits(own.number, left, right)
  }

  #look(part, values) {
    Object.assign(part, values)
    const { number, settings, lens } = part.own.camera
    const matrices = this.#camera(settings, [...part.limits ?? [...part.eyeposition, ...part.lookat, ...part.upvector], ...lens, part.area[2], part.area[3]])
    this.#write(messages([{ op: 'put_scene', number, ...matrices }]), new Map())
  }

  #set(name, part, values) {
    const { number, attributes, animation } = part.own, sent = [], arrays = new Map(), changed = {}, plot = {}
    for (const [key, value] of Object.entries(values)) {
      const parameter = animation?.parameters[key], attribute = attributes[key]
      if (parameter) {
        const { place, types } = parameter, given = [value].flat()
        if (given.length !== types.length) fail(`"${key}" of "${name}" has ${types.length} numbers, and not ${given.length}.`)
        // The words of all parameters, as the shader has them. `types` has a letter for each: a decimal, a whole or a natural number.
        animation.words = Uint32Array.from(animation.words)
        given.forEach((number, i) => { new { f: Float32Array, i: Int32Array, u: Uint32Array }[types[i]](animation.words.buffer)[place + i] = number })
      } else if (key === 'visible') {
        plot.visible = value
      } else if (attribute.each) {
        for (const [name, numbers] of Object.entries(attribute.each)) changed[name] = numbers.map(number => number * value)
      } else if (ArrayBuffer.isView(value)) {
        const type = Object.keys(TYPES).find(type => value instanceof TYPES[type]), width = attribute.takes[type]
        if (!width) fail(`"${key}" of "${name}" can't be a ${value.constructor.name}.`)
        if (value.length % width) fail(`"${key}" of "${name}" has ${width} numbers for each point, so ${value.length} are not a whole number of points.`)
        const count = value.length / width, size = attribute.size?.reduce((a, b) => a * b) === count ? attribute.size : [count]
        attribute.array ??= ++this.#lastArray
        sent.push({ op: 'put_array', number: attribute.array, width, size, dtype: type })
        arrays.set(attribute.array, new Uint8Array(value.buffer, value.byteOffset, value.byteLength))
        changed[attribute.name] = { array: attribute.array }
        part[key] = { values: value, width }
        continue
      } else {
        changed[attribute.name] = value
      }
      part[key] = value
    }
    // Something shows through a color with an alpha below 1, so the viewer has to draw what is behind it.
    if (values.color && isClear(values.color)) plot.opaque = false
    sent.push({ op: 'change_plot', number, ...plot, attributes: changed })
    if (animation) sent.push({ op: 'put_parameters', number: animation.number, parameters: animation.words })
    this.#write(messages(sent), arrays)
  }
}

// `own` is what only the class needs. A page that prints the scene or the plot doesn't see it.
const withOwn = (part, own) => Object.defineProperty(part, 'own', { value: own })
const CAMERA = { eyeposition: 0, lookat: 0, upvector: 0 }, TYPES = { f32: Float32Array, u8: Uint8Array }
const fail = message => { throw new Error(message) }
const list = names => Object.keys(names).map(name => `"${name}"`).join(', ')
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

// A page of `save` has two elements with the figure: `parts` is JSON, and `description` has the bytes of `describe!`.
async function readPage(source) {
  const isPage = source instanceof Document, url = isPage ? source.baseURI : new URL(source, document.baseURI)
  const page = isPage ? source : new DOMParser().parseFromString(await (await get(url)).text(), 'text/html')
  const parts = page.getElementById('parts'), description = page.getElementById('description')
  if (!parts || !description) fail(`${url} is not a page that WgpuMakie saved.`)
  const figure = JSON.parse(parts.textContent), { messages, arrays } = unpackFigure(await unpack(description.textContent))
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
