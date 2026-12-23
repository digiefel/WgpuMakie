# The core as a program for web pages. `gen/web/build.jl` compiles this file to WebAssembly, and `host.js` starts it. Each
# figure of a page has a core of its own.
#
#     page ── read(…) ─────▶ core ── byte(i) ──────▶ page     the message stays in the page, and the core asks for bytes
#                            core ── run(commands) ──▶ page   the page fills buffers with its arrays
#     page ── ready() ─────▶ core                             a shader is compiled, so draw again
#     page ── draw(…) ─────▶ core ── run(commands) ──▶ page   the page passes the commands on to WebGPU
#
# A core can hold several figures, its states. The page gives the number of the state that a message is for, and draws a
# moment between two of them: at 0 the first one, and at 1 the second one.

"The bytes of the message that the page has at hand."
struct Page end
byte(::Page, i::Int) = ccall((:byte, "gpu"), Int32, (Int32,), i % Int32) % UInt8

const FIGURE = Core()

run(list) = ccall((:run, "gpu"), Cvoid, (Vector{UInt8}, Int32), list.bytes, length(list.bytes) % Int32)

read(count::Int32, state::Int32) = run(read!(FIGURE, Page(), Int(state), 1, Int(count)))
ready() = shader_ready!(FIGURE)
function draw(first::Int32, second::Int32, moment::Float32, width::Int32, height::Int32, px::Float32)
    return run(draw_between!(FIGURE, Int(first), Int(second), moment, Int(width), Int(height), px))
end
