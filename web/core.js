// Draw figures in a web page with the core of the viewer, `core.wasm`, which `gen/core/build.jl` makes from Julia code.
// `library.jl` explains the functions of the core.
import { Host, device } from './host.js'

// The buffer with the numbers that `limits.wgsl` finds: see `limits.jl`.
const LIMITS_FOUND = 8
// The decimal number with this place in the `order` of `limits.wgsl`.
const numberOf = order => new Float32Array(Uint32Array.of(order >>> 31 ? order & 0x7fffffff : ~order).buffer)[0]

let program
/** Load the core from `source`, a URL or the bytes of `core.wasm`. Without it, the file is beside this script. The page does this once for all figures. */
export function load(source) {
  return (program ??= (async () => {
    // A script without an address of its own can't have a file beside it.
    source ??= new URL('./core.wasm', import.meta.url)
    return WebAssembly.compile(source instanceof URL || typeof source === 'string' ? await (await fetch(source)).arrayBuffer() : source)
  })())
}

/** The messages and the arrays of a figure description. The arrays come after the messages, each with its number and its length. */
export function unpackFigure(file) {
  const numbers = new DataView(file.buffer, file.byteOffset, file.length), arrays = new Map()
  let at = 4 + numbers.getUint32(0, true)
  const messages = file.subarray(0, at)
  while (at < file.length) {
    const start = at + 8, end = start + numbers.getUint32(at + 4, true)
    arrays.set(numbers.getUint32(at, true), file.subarray(start, end))
    at = end
  }
  return { messages, arrays }
}

/**
 * Open a figure on `canvas`. `read` takes the bytes of a figure description, as `WgpuMakie.describe` gives them. `draw` draws the figure at the size of the canvas, with `px` pixels for each unit of the figure. The
 * figure draws itself again when a shader is ready. After a message `play`, each `draw` shows a moment of the transition, and with an
 * animation each `draw` also computes it up to the present. `draw` returns true as long as the next picture is another one.
 *
 * To turn a figure into another one, `read` both, each with a number for its `state`. `move(1, 2, 0.5)` then shows the
 * middle between the states 1 and 2 from the next `draw` on.
 */
export async function openFigure(canvas, { fail = console.error } = {}) {
  const [module, card] = await Promise.all([load(), device(fail)])
  let px, shown, id, host, waiting = 0
  // The time in the figure stops while the page compiles shaders for a transition or an animation.
  let time, before, isNew, waits
  const core = (await WebAssembly.instantiate(module, {})).exports
  const start = () => {
    const own = id = core.viewer_open()
    core.viewer_allow(id, Math.min(card.limits.maxStorageBufferBindingSize, card.limits.maxBufferSize, 2 ** 32 - 1))
    px = 1, shown = undefined, time = before = 0, isNew = waits = false
    host = new Host(card, canvas, () => {
      // A shader can be ready after the figure is closed.
      if (own !== id) return
      core.viewer_ready(id)
      waiting ||= requestAnimationFrame(() => { waiting = 0; id && figure.draw(px) })
    }, fail)
  }
  const stop = () => { host.close(); core.viewer_close(id); id = undefined }
  // The host reads the commands in the memory of the core.
  const run = (list, isHidden) => {
    const [start, count] = new BigUint64Array(core.memory.buffer, Number(list), 2)
    host.run(new Uint32Array(core.memory.buffer, Number(start), Number(count)), isHidden)
  }
  const figure = {
    read(file, state = 1) {
      const { messages, arrays } = unpackFigure(file)
      figure.take(messages, arrays, state)
    },
    /** Read messages whose arrays are in a map, each by its number. `needsShaders` is false if the next picture needs only shaders that are there. */
    take(messages, arrays, state = 1, needsShaders = true) {
      // The room first: the memory gets another buffer when it grows.
      const place = Number(core.viewer_room(id, messages.length))
      new Uint8Array(core.memory.buffer, place, messages.length).set(messages)
      host.arrays = arrays
      run(core.viewer_read(id, messages.length, state))
      isNew ||= needsShaders
      // The arrays are on the graphics card now.
      host.arrays = undefined
    },
    move(first, second, moment) {
      // The figures alone need other shaders than the moments between them.
      const alone = moment <= 0 ? first : moment >= 1 ? second : undefined
      if (!shown || (shown.alone ?? shown.pair) !== (alone ?? `${first} ${second}`)) isNew = true
      shown = { at: [first, second, moment], alone, pair: `${first} ${second}` }
    },
    draw(ratio = px, now = performance.now() / 1000) {
      px = ratio
      // A moment needs other shaders than the figure itself. Until they are compiled, plots would be missing, so the canvas keeps its picture.
      if (waits && !isNew && host.isCompiling()) return true
      if (!waits && !host.isCompiling()) time += now - before
      before = now
      if (shown) {
        const show = isHidden => run(core.viewer_draw(id, time, ...shown.at, canvas.width, canvas.height, px), isHidden)
        waits = isNew
        isNew = false
        // The hidden picture asks for the shaders. If the page has them all, the real one follows at once.
        if (waits) show(true)
        if (waits && host.isCompiling()) return true
        show(false)
        return waits = false
      }
      // 1 is a transition, 2 is an animation.
      const list = core.viewer_draw_now(id, time, canvas.width, canvas.height, px), moves = core.viewer_plays(id)
      const isHidden = moves === 1 && isNew
      run(list, isHidden)
      waits = isHidden, isNew = false
      return moves > 0
    },
    /** Change a parameter of an animation: the one at `place`, as `WgpuMakie.parameter_place` gives it. */
    set(animation, place, value) { core.viewer_set(id, animation, place, value) },
    /**
     * The lowest and the highest y of a plot between two values of x, in the units of its positions, or `undefined` if nothing is there. `plot` is its number in
     * the description of the state. A hidden plot has no limits.
     */
    async limits(plot, left, right, state = 1) {
      const ask = () => {
        run(core.viewer_limits(id, state, plot, left, right, canvas.width, canvas.height, px))
        return host.read(LIMITS_FOUND, 7)
      }
      let words = ask()
      // The shader for this kind of plot may be new.
      if (host.isCompiling()) { await Promise.all([words, host.compiled()]); words = ask() }
      const [, , , low, , high] = await words
      if (high) return [-numberOf(low), numberOf(high)]
    },
    /** Resolves when all shaders are compiled that the last picture needs. */
    compiled: () => host.compiled(),
    /** Forget the figure, so that `read` can take another one. */
    restart() { stop(); start() },
    /** Give the memory of the figure back, also that on the graphics card. */
    close: stop,
  }
  start()
  return figure
}
