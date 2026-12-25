// Figures that `save` wrote, in a web page of your own:
//
//     import { open } from './figures/viewer.js'
//     const viewer = await open(canvas)
//     const before = await viewer.load('before.html'), after = await viewer.load('after.html')
//     viewer.draw(before)
//     viewer.draw(before, after, 0.3)                            a moment between the two
//     after.change('lscene 1/scene 1', { eyeposition: [4, 0, 2] })
//     const [low, high] = await after.dataLimits('axis 1/plots/1', 0, 10)
//                                                                the lowest and the highest y of a plot between two values of x
//     after.parts                                                the names of all parts, and what can change in each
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
      return new Figure(file, state, (messages, arrays, needsShaders) => core.take(messages, arrays, state, needsShaders), camera, (...asked) => core.limits(...asked, state))
    },
    /**
     * Draw a figure, or the moment between two: `first` at 0, `second` at 1. The picture is as large as the canvas, whose `width` and `height` the
     * page sets. `px` is the number of pixels for each unit of the figure. Without it, the figure is as wide as the canvas. `draw(figure, px)` works
     * too.
     *
     * Returns whether a shader moves something in the picture, so that the next one is different.
     *
     * @param {Figure} first
     * @param {Figure | number} [second]
     * @param {number} [moment]
     * @param {number} [px]
     */
    draw(first, second = first, moment = 0, px = canvas.width / (moment < 1 ? first : second).size?.[0]) {
      if (typeof second === 'number') return this.draw(first, first, 0, second)
      core.move(first.state, second.state, moment)
      core.draw(px)
      return (moment < 1 && first.moves) || (moment > 0 && second.moves)
    },
    /** Resolves when all shaders are ready that the last picture needs. Until then, the canvas keeps the picture before. */
    compiled: () => core.compiled(),
    /** Give all memory back. */
    close: () => core.close(),
  }
}

/** A figure in a viewer. `size` has its width and height, and `parts` all its parts by their names, each with the present values of what can change. */
class Figure {
  #write
  #camera
  #limits
  #lastArray
  constructor({ size, scenes, plots, arrays }, state, write, camera, limits) {
    Object.assign(this, { state, size, moves: Object.values(plots).some(({ animation }) => animation), parts: {} })
    this.#write = write
    this.#camera = camera
    this.#limits = limits
    this.#lastArray = Math.max(...arrays.keys())
    for (const [name, { camera, ...part }] of Object.entries(scenes)) this.#add(name, part, { camera })
    for (const [name, { visible, ...own }] of Object.entries(plots)) {
      const part = { visible }
      for (const [key, { value, array, type, width }] of Object.entries(own.attributes)) part[key] = array ? { values: numbersOf(arrays.get(array), type), width } : value
      for (const [key, { value }] of Object.entries(own.animation?.parameters ?? {})) part[key] = value
      this.#add(name, part, own)
    }
  }
  // `own` is what only this class needs. A page that prints the part doesn't see it.
  #add(name, part, own) { this.parts[name] = Object.defineProperty(part, 'own', { value: own }) }

  /**
   * Change a part. The next picture shows it.
   *
   * A 3D scene has a camera: `eyeposition`, `lookat` and `upvector`. A plot has `positions`, `color`, `linewidth` and `visible`, as far as Makie has
   * them for its kind, and the parameters of its shader by their own names. Points, colors and widths are either one value for all, such as
   * `[1, 0, 0, 1]`, or a typed array with the numbers of all points one after the other. Positions are those after the scale of the axis: on a
   * `log10` axis, x = 100 has the position 2. A `Float32Array` of colors has a number for each point, which the colormap of the plot turns into
   * a color. A `Uint8Array` has red, green, blue and alpha for each, up to 255.
   *
   * @param {string} name
   * @param {Record<string, number | boolean | number[] | Float32Array | Uint8Array>} values
   */
  change(name, values) {
    const part = this.parts[name] ?? fail(`The figure has no part "${name}", but ${list(this.parts)}.`)
    const known = part.own.camera ? CAMERA : part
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
    const { own } = this.parts[name] ?? fail(`The figure has no part "${name}", but ${list(this.parts)}.`)
    if (own.camera) fail(`"${name}" is no plot.`)
    return this.#limits(own.number, left, right)
  }

  #look(part, values) {
    Object.assign(part, values)
    const { number, settings, lens } = part.own.camera
    const matrices = this.#camera(settings, [...part.eyeposition, ...part.lookat, ...part.upvector, ...lens, part.area[2], part.area[3]])
    this.#write(messages([{ op: 'put_scene', number, ...matrices }]), new Map(), false)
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
    this.#write(messages(sent), arrays, Object.keys(changed).length > 0)
  }
}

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
