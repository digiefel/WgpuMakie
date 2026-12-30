// Draw figures in a browser with the core of the viewer, `core.wasm`, which `gen/core/build.jl` makes from Julia code.
// `library.jl` explains the functions of the core.
import { Host, device, hint } from './host.js'

// The buffer with the numbers that `limits.wgsl` finds: see `limits.jl`.
const LIMITS_FOUND = 5
// The most points of a line that the core takes at once: see `large.jl`.
const POINTS_AT_ONCE = 65536
// The decimal number with this place in the `order` of `limits.wgsl`.
const numberOf = order => new Float32Array(Uint32Array.of(order >>> 31 ? order & 0x7fffffff : ~order).buffer)[0]

// After how many milliseconds without a frame a figure gives back the memory that only frames need.
const PAUSE = 3000

let program
// How many figures the webpage has opened.
let opened = 0
/** Load the core from `source`, a URL or the bytes of `core.wasm`. Do this once for all figures. */
export function load(source = new URL('./core.wasm', import.meta.url)) {
  return (program ??= (async () => WebAssembly.compile(source instanceof URL || typeof source === 'string' ? await (await fetch(source)).arrayBuffer() : source))())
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
 * Open a core for `canvas`. It draws in one of two ways:
 *
 *     draw(px)                              a figure that Makie keeps up to date, with `px` pixels for each unit of the figure
 *     drawSaved(first, second, moment)      saved figures, each as large as the canvas allows
 *
 * Both draw at the size of the canvas, and return true if the next frame is another one, because a transition or an animation runs. The time in the
 * figure is `now`, in seconds from any start.
 *
 * Some frames need shaders that the browser has yet to compile. Until they are ready, the canvas keeps the frame before, and then the figure draws
 * itself. Only a still figure of Makie shows each of its plots as soon as it can.
 *
 * JavaScript can ask for a frame at each refresh of the screen, even if the graphics card needs longer than that for a frame. The frames would then wait in line,
 * and show the reader what they did several frames ago. So while two frames are unfinished, the canvas also keeps the frame before, and `draw`
 * returns true. As soon as the graphics card has finished one, the figure draws itself.
 *
 * The graphics card needs more memory for drawing a frame than for showing it. So when no frame has come for a while, the figure gives that memory back, and the next
 * frame makes it again. If the canvas is also out of sight, only the data of the figure stays on the graphics card, and the canvas gets its frame back before it comes into sight.
 *
 * `parts` has a bit for each part of the code that the core has: see `parts.jl` of the core.
 */
export async function openFigure(canvas, { fail = console.error, parts = 0xffffffff } = {}) {
  const [module, card] = await Promise.all([program ?? load(), device(fail)])
  const core = (await WebAssembly.instantiate(module, { env: Math })).exports
  // `ask` asks the core for the last frame again. `waits` says that this frame still has to reach the canvas.
  let id, host, ask, waits, frame = 0
  // The pipelines of this frame. Shaders for other frames can compile meanwhile, and don't stop it.
  let used = []
  // How many frames the graphics card has yet to finish, the size of the last one, and the time of another one that waits for the card.
  let unfinished = 0, size, late
  // What the last frame showed, unless a message has come since, and whether the next one is another by itself.
  let shown, moves = false
  // The time in the figure stands still while the browser compiles shaders.
  let time, before
  // The timer for the pause, and whether the canvas is on the screen or near it.
  let pause, isNear = true
  const start = () => {
    const own = id = core.viewer_open(Math.min(card.limits.maxStorageBufferBindingSize, card.limits.maxBufferSize, 2 ** 32 - 1), card.features.has('float32-filterable'), !opened++, parts)
    ask = before = late = shown = undefined, waits = moves = false, used = [], time = 0
    host = new Host(card, canvas, () => {
      // A shader can be ready after the figure is closed.
      if (own !== id) return
      core.viewer_ready(id)
      if (ask && !(waits && host.isCompiling(used))) frame ||= requestAnimationFrame(() => { frame = 0; show(before) })
    }, fail)
  }
  const stop = () => { cancelAnimationFrame(frame); frame = 0; late = undefined; host.close(); core.viewer_close(id); id = undefined; clearTimeout(pause) }
  // Run the commands of an answer of the core: see `library.jl`. `isHidden` gets the third number of the answer.
  const run = (answer, isHidden) => { startPause(); return execute(answer, isHidden) }
  const execute = (answer, isHidden = () => false) => {
    // The address of the commands, of 32 bits, and two numbers of 64 bits. WebAssembly returns `answer` as a number with a sign.
    const [start, , count, , next] = new Uint32Array(core.memory.buffer, answer >>> 0, 6).slice()
    // The host reads the commands in the memory of the core.
    return { next, wasHidden: host.run(new Uint32Array(core.memory.buffer, start, count), pipelines => isHidden(next, pipelines)) }
  }
  const startPause = () => { clearTimeout(pause); pause = setTimeout(rest, PAUSE) }
  const rest = () => {
    if (card.isLost) return
    execute(core.viewer_drop_frame(id, !isNear))
    // JavaScript can still copy the frame of a canvas that is not in the webpage.
    if (!isNear && canvas.isConnected) shrink()
    hint(0, 2 ** 24)
  }
  // Show the core the points that only the graphics card has, a few megabytes at a time, while the figure goes on: see `find_unread!` in `large.jl`.
  let isReading = false
  const unread = () => {
    const [, , from, , number, state] = new Uint32Array(core.memory.buffer, core.viewer_find_unread(id) >>> 0, 6)
    return state && { state, number, from }
  }
  const readPoints = async () => {
    if (isReading) return
    isReading = true
    const own = id
    try {
      for (let next; own === id && (next = unread());) {
        const { state, number, from } = next, width = core.viewer_wants_points(id, state, number)
        const [buffer, bytes] = new Uint32Array(core.memory.buffer, core.viewer_array(id, state, number) >>> 0, 6).slice(4)
        const count = Math.min(16 * POINTS_AT_ONCE, bytes / width - from), points = await host.read(buffer, count * width / 4, from * width / 4)
        for (let at = 0; own === id && at < count; at += POINTS_AT_ONCE) {
          const part = points.subarray(at * width / 4, (at + POINTS_AT_ONCE) * width / 4), place = core.viewer_reserve_memory(id, part.byteLength) >>> 0
          new Uint32Array(core.memory.buffer, place, part.length).set(part)
          core.viewer_read_unread(id, state, number, part.byteLength / width)
        }
      }
    } catch (error) { if (own === id && !card.isLost) fail(error.message) } finally { isReading = false }
  }
  // A canvas has three images of its size, which the browser shows in turn. Safari gives them back only once the canvas has drawn a frame of another size. So out of sight, a canvas
  // has a single pixel. If the webpage would look different then, because its style doesn't give the canvas a size, it keeps its own.
  let full
  const shrink = () => {
    if (full) return
    const { width, height, offsetWidth, offsetHeight } = canvas
    canvas.width = canvas.height = 1
    if (canvas.offsetWidth !== offsetWidth || canvas.offsetHeight !== offsetHeight) Object.assign(canvas, { width, height })
    else { full = { width, height }; host.clear() }
    size = shown = undefined
  }
  // JavaScript can have given the canvas another size in the meantime.
  const unshrink = () => { if (full && canvas.width === 1 && canvas.height === 1) Object.assign(canvas, full); full = undefined }
  const observer = new IntersectionObserver(entries => {
    isNear = entries.at(-1).isIntersecting
    if (!isNear) startPause()
    else if (ask && !size) show(before)
    else unshrink()
  }, { rootMargin: '50%' })
  const show = (now = performance.now() / 1000) => {
    // Safari would show its last three frames in turn.
    if (card.isLost) return false
    unshrink()
    // A canvas that the webpage doesn't display can have no pixels.
    if (!canvas.width || !canvas.height) return false
    // The canvas may be transparent: see `shrink`.
    if (!size) host.configure()
    // A new size has cleared the canvas, so it needs a frame at once.
    late = unfinished > 1 && size === `${canvas.width} ${canvas.height}` ? now : undefined
    // The frame that waits is drawn below. If it only shows the same moment again, nobody needs to ask for another one.
    if (late !== undefined) return moves || shown !== ask.moment
    const isCompiling = host.isCompiling(used)
    // A webpage can go over to a time of its own, which begins earlier. The time in the figure never goes back.
    if (!isCompiling) time += Math.max(now - (before ?? now), 0)
    before = now
    if (waits && isCompiling) return true
    const { next, wasHidden } = run(ask.answer(), (next, pipelines) => { used = pipelines; return host.isCompiling(used) && (ask.isSaved || next > 0) })
    waits = wasHidden
    if (!wasHidden) {
      size = `${canvas.width} ${canvas.height}`
      unfinished++
      shown = ask.moment, moves = next > 0
      readPoints()
      card.queue.onSubmittedWorkDone().finally(() => { unfinished--; if (late !== undefined) show(late) })
    }
    return waits || next > 0
  }
  // Draw what was asked for last, in place of a frame that still waits.
  const drawNow = (question, now) => {
    cancelAnimationFrame(frame)
    frame = 0
    ask = question
    return show(now)
  }
  const saved = (first, second, moment) => core.viewer_draw(id, time, first, second, moment, canvas.width, canvas.height)
  start()
  observer.observe(canvas)
  return {
    /** Read a figure description, as `WgpuMakie.describe` gives it. With several saved figures, `state` is the number of this one, from 1 on. */
    read(file, state = 1) {
      const { messages, arrays } = unpackFigure(file)
      this.take(messages, arrays, state)
    },
    /** Read messages whose arrays are in a map, each by its number. */
    take(messages, arrays, state = 1) {
      // The place first: the memory gets another buffer when it grows.
      const place = core.viewer_reserve_memory(id, messages.length) >>> 0
      new Uint8Array(core.memory.buffer, place, messages.length).set(messages)
      host.arrays = arrays
      run(core.viewer_read(id, messages.length, state))
      for (const [number, bytes] of arrays) {
        const most = POINTS_AT_ONCE * core.viewer_wants_points(id, state, number)
        for (let from = 0; most && from < bytes.length; from += most) {
          // The place first, as above.
          const part = bytes.subarray(from, from + most), width = most / POINTS_AT_ONCE, place = core.viewer_reserve_memory(id, part.length) >>> 0
          new Uint8Array(core.memory.buffer, place, part.length).set(part)
          core.viewer_read_points(id, state, number, from / width, part.length / width)
        }
      }
      shown = undefined
      // The arrays are on the graphics card now.
      host.arrays = undefined
    },
    draw(px, now) {
      return drawNow({ answer: () => core.viewer_draw_now(id, time, canvas.width, canvas.height, px), moment: 'live' }, now)
    },
    /** The number of the scene that the user can move at a place of the canvas, or 0. The place is in pixels from the upper left corner, here and below. */
    movable: ([x, y]) => core.viewer_movable(id, x, y),
    /** Move what a scene shows by `x` pixels to the right and `y` down, before Makie does. `step` is the number of this step: see `move.jl`. */
    shift: (step, scene, [x, y]) => core.viewer_shift(id, step, scene, x, y),
    /** How long the contents of a scene move on after a finger lifts, in seconds, or 0 if they don't scroll. */
    coastTime: scene => core.viewer_coast_time(id, scene),
    /** Show `width` times the width and `height` times the height of what a scene shows, before Makie does. The place `at` stays where it is. */
    zoom: (step, scene, [width, height], at) => core.viewer_zoom(id, step, scene, width, height, ...at),
    drawSaved(first, second, moment, now) {
      return drawNow({ answer: () => saved(first, second, moment), moment: `${first} ${second} ${moment}`, isSaved: true }, now)
    },
    /** Compile the shaders for moments, each `[first, second, moment]`, so that `drawSaved` shows them at once. The canvas keeps its frame. */
    async compile(moments) {
      unshrink()
      for (const moment of moments) run(saved(...moment), () => true)
      await host.compiled()
    },
    /**
     * The lowest and the highest y of a plot between two values of x, in the units of its positions, or `undefined` if nothing is there. `plot` is its number in
     * the description of the saved figure `state`. A hidden plot has no limits.
     */
    async limits(state, plot, left, right) {
      const find = () => {
        unshrink()
        run(core.viewer_limits(id, state, plot, left, right, canvas.width, canvas.height))
        return host.read(LIMITS_FOUND, 7)
      }
      let words = find()
      // The shader for this kind of plot may be new.
      if (host.isCompiling()) { await Promise.all([words, host.compiled()]); words = find() }
      const [, , , low, , high] = await words
      if (high) return [-numberOf(low), numberOf(high)]
    },
    /**
     * Before `take` reads the saved figure `state`, let its array `number` use the place on the graphics card of the array `other` of the figure `from`, which has
     * the same values. Returns whether it does, so that `take` needs no values for it. It does not if they have changed since.
     */
    share: (state, number, [from, other]) => Boolean(core.viewer_share(id, state, number, from, other)),
    /** The bytes of the array `number` of the saved figure `state`, from the graphics card. */
    async array(state, number) {
      const answer = core.viewer_array(id, state, number), [buffer, bytes] = new Uint32Array(core.memory.buffer, answer >>> 0, 6).slice(4)
      run(answer)
      return (await host.read(buffer, Math.ceil(bytes / 4))).buffer.slice(0, bytes)
    },
    /** Whether the browser lost the graphics card, for example after a reset of the card. The figure then draws nothing more. */
    isLost: () => !!card.isLost,
    /** Resolves when all shaders are compiled that the last frame needs. */
    compiled: () => host.compiled(),
    /** Forget the figure, so that `read` can take another one. */
    restart() { stop(); start() },
    /** Give the memory of the figure back, also that on the graphics card. */
    close() { observer.disconnect(); stop() },
  }
}
