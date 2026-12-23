// Draw figures in a web page with the core of the viewer, `core.wasm`, which `gen/web/build.jl` makes from Julia code.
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
 */
export async function openFigure(canvas, { fail = console.error } = {}) {
  const [module, card] = await Promise.all([load(), device(fail)])
  let core, memory, px = 1, waiting = 0, messages = []
  const redraw = () => { core.ready(); waiting ||= requestAnimationFrame(() => { waiting = 0; figure.draw(px) }) }
  const host = new Host(card, canvas, number => messages[number - 1], redraw, fail)
  const gpu = { byte: (number, i) => messages[number - 1][i - 1], run: (start, count) => host.run(memory.buffer, start, count) }
  // Only a program compiled by WasmTarget.jl asks for `dart`, to note where an error happened.
  core = (await WebAssembly.instantiate(module, { gpu, dart: { stackTraceGetCurrent: () => new Error().stack } })).exports
  memory = core.memory
  const figure = {
    read(message) { core.read(messages.push(message), message.length) },
    draw(ratio = px) {
      px = ratio
      core.draw(canvas.width, canvas.height, px)
      // The arrays are on the graphics card now.
      messages = []
    },
    /** Resolves when all shaders are compiled that the last picture needs. */
    compiled: () => host.compiled(),
  }
  return figure
}
