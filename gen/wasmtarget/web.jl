# The core as a program for web pages, compiled by WasmTarget.jl. It is src/viewer/web.jl, except that `draw` copies the
# commands into the memory that the page reads, because WasmTarget passes only numbers to a function of the page.
import WasmTarget

struct Page
    number::Int32
end
@noinline page_byte(number::Int32, i::Int32) = ccall((:byte, "gpu"), Int32, (Int32, Int32), number, i)
@noinline page_run(start::Int32, count::Int32) = ccall((:run, "gpu"), Cvoid, (Int32, Int32), start, count)
byte(page::Page, i::Int) = page_byte(page.number, i % Int32) % UInt8

const FIGURE = Core()

read(source::Int32, count::Int32) = (read!(FIGURE, Page(source), Int(source), 1, Int(count)); nothing)
ready() = (shader_ready!(FIGURE); nothing)
function draw(width::Int32, height::Int32, px::Float32)
    list = draw!(FIGURE, Int(width), Int(height), px)
    count = length(list.bytes) % Int32
    WasmTarget.linear_mem_ensure!(count)
    WasmTarget.linear_mem_copy_u8!(Int32(0), list.bytes, count)
    page_run(Int32(0), count)
    return nothing
end
