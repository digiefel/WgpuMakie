# The core as a program for web pages. `gen/web/build.jl` compiles this file to WebAssembly, and `host.js` starts it. Each
# figure of a page has a core of its own.
#
#     page ── read(1, …) ──▶ core ── byte(1, i) ──▶ page      the message stays in the page, and the core asks for bytes
#     page ── ready() ─────▶ core                             a shader is compiled, so draw again
#     page ── draw(…) ─────▶ core ── run(commands) ──▶ page   the page passes the commands on to WebGPU
#
# A core can hold several figures, its states. The page gives the number of the state that a message is for, and draws a
# moment between two of them: at 0 the first one, and at 1 the second one.

"The bytes of a message that the page knows by `number`."
struct Page
    number::Int32
end
byte(page::Page, i::Int) = ccall((:byte, "gpu"), Int32, (Int32, Int32), page.number, i % Int32) % UInt8

const FIGURE = Core()

read(source::Int32, count::Int32, state::Int32) = (read!(FIGURE, Page(source), Int(source), 1, Int(count), Int(state)); nothing)
ready() = shader_ready!(FIGURE)
function draw(first::Int32, second::Int32, moment::Float32, width::Int32, height::Int32, px::Float32)
    list = draw_between!(FIGURE, Int(first), Int(second), moment, Int(width), Int(height), px)
    ccall((:run, "gpu"), Cvoid, (Vector{UInt8}, Int32), list.bytes, length(list.bytes) % Int32)
    return nothing
end
