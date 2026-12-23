// Draw figures in a web page with the core of the viewer, `core.wasm`, which `gen/core/build.jl` makes from Julia code.
// `library.jl` explains the functions of the core.
import { Host, device } from './host.js'

let program
/** Load the core from `source`, a URL or the bytes of `core.wasm`. The page does this once for all figures. */
export function load(source = new URL('./core.wasm', import.meta.url)) {
  return (program ??= (async () => WebAssembly.compile(source instanceof URL || typeof source === 'string' ? await (await fetch(source)).arrayBuffer() : source))())
}

/**
 * Open a figure on `canvas`. `read` takes the bytes of a figure description, as `WgpuMakie.describe` gives them, and later
 * what changed. `draw` draws the figure at the size of the canvas, with `px` pixels for each unit of the figure. The
 * figure draws itself again when a shader is ready.
 *
 * To turn a figure into another one, `read` both, each with a number for its `state`. `move(1, 2, 0.5)` then shows the
 * middle between the states 1 and 2 from the next `draw` on.
 */
export async function openFigure(canvas, { fail = console.error } = {}) {
  const [module, card] = await Promise.all([load(), device(fail)])
  let px = 1, shown = [1, 1, 0], waiting = 0, messages = []
  const core = (await WebAssembly.instantiate(module, {})).exports, id = core.viewer_open()
  const redraw = () => { core.viewer_ready(id); waiting ||= requestAnimationFrame(() => { waiting = 0; figure.draw(px) }) }
  const host = new Host(card, canvas, number => messages[number - 1], redraw, fail)
  const figure = {
    read(message, state = 1) {
      const place = Number(core.viewer_room(id, message.length))
      new Uint8Array(core.memory.buffer, place, message.length).set(message)
      core.viewer_read(id, message.length, messages.push(message), state)
    },
    move(first, second, moment) { shown = [first, second, moment] },
    draw(ratio = px) {
      px = ratio
      const list = Number(core.viewer_draw(id, ...shown, canvas.width, canvas.height, px))
      // The host reads the commands in the memory of the core.
      const [start, count] = new BigUint64Array(core.memory.buffer, list, 2)
      host.run(new Uint32Array(core.memory.buffer, Number(start), Number(count)))
      // The arrays are on the graphics card now.
      messages = []
    },
    /** Resolves when all shaders are compiled that the last picture needs. */
    compiled: () => host.compiled(),
  }
  return figure
}
