# Compile the core of the viewer to WebAssembly, into web/core.wasm:
#
#     julia --project=gen/web -e 'using Pkg; Pkg.instantiate()'
#     julia --project=gen/web gen/web/build.jl
#
# This takes about two minutes, most of it spent on compiling the compiler itself. It fails if the core makes a call whose method is
# only known while it runs, and then says where.
using WasmCodegen

const ROOT = dirname(dirname(@__DIR__))
include(joinpath(ROOT, "src", "viewer", "ViewerCore.jl"))
Core.include(ViewerCore, joinpath(ROOT, "src", "viewer", "web.jl"))

entries = [
    WasmCodegen.Entry(ViewerCore.read, (Int32, Int32, Int32)),
    WasmCodegen.Entry(ViewerCore.ready, ()),
    WasmCodegen.Entry(ViewerCore.draw, (Int32, Int32, Float32, Int32, Int32, Float32)),
]
program = WasmCodegen.compile(entries; config = WasmCodegen.Config(import_libraries = ["gpu"]))
path = joinpath(ROOT, "web", "core.wasm")
write(path, program.bytes)
println(path, ": ", length(program.bytes) ÷ 1000, " kB")
