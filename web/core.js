// Draw figures in a web page with the core of the viewer, `core.wasm`, which `gen/core/build.jl` makes from Julia code.
// `library.jl` explains the functions of the core.
import { Host, device } from './host.js'

let program
/** Load the core from `source`, a URL or the bytes of `core.wasm`. The page does this once for all figures. */
export function load(source = new URL('./core.wasm', import.meta.url)) {
  return (program ??= (async () => WebAssembly.compile(source instanceof URL || typeof source === 'string' ? await (await fetch(source)).arrayBuffer() : source))())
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
      // The time of an animation stands still until all its shaders are there, and each picture before that computes its first values again.
      if (core.viewer_plays(id) === 2 && host.isCompiling()) return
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
      // The arrays come after the messages, each with its number and its length.
      const numbers = new DataView(file.buffer, file.byteOffset, file.length)
      let at = 4 + numbers.getUint32(0, true)
      const messages = file.subarray(0, at), place = Number(core.viewer_room(id, at))
      new Uint8Array(core.memory.buffer, place, at).set(messages)
      for (host.arrays.clear(); at < file.length; ) {
        const start = at + 8, end = start + numbers.getUint32(at + 4, true)
        host.arrays.set(numbers.getUint32(at, true), file.subarray(start, end))
        at = end
      }
      run(core.viewer_read(id, messages.length, state))
      isNew = true
      // The arrays are on the graphics card now.
      host.arrays.clear()
    },
    move(first, second, moment) { shown = [first, second, moment] },
    draw(ratio = px, now = performance.now() / 1000) {
      px = ratio
      if (shown) { run(core.viewer_draw(id, ...shown, canvas.width, canvas.height, px)); return false }
      // A moment needs other shaders than the figure itself. Until they are compiled, plots would be missing, so the canvas keeps its picture.
      if (waits && !isNew && host.isCompiling()) return true
      if (!waits && !host.isCompiling()) time += now - before
      before = now
      // 1 is a transition, 2 is an animation.
      const list = core.viewer_draw_now(id, time, canvas.width, canvas.height, px), moves = core.viewer_plays(id)
      const isHidden = moves === 1 && isNew
      run(list, isHidden)
      waits = isHidden, isNew = false
      return moves > 0
    },
    /** Change a parameter of the functions for elements in an animation: the one at `place`, as `WgpuMakie.parameter_place` gives it. */
    set(animation, place, value) { core.viewer_set(id, animation, place, value) },
    /**
     * Change a parameter of the functions of a plot: those of the transition to it, and the one for pixels in an animation. `place` is where
     * `WgpuMakie.parameter_place` says that the parameter begins, and `plot` is the number of the plot in the description of the state.
     */
    setStep(plot, place, value, state = 1) { core.viewer_set_step(id, state, plot, place, value) },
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
