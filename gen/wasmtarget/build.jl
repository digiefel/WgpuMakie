# Compile the core of the viewer into web/core.wasm with WasmTarget.jl, to compare it with WasmCodegen.jl, which
# gen/web/build.jl uses:
#
#     julia --project=gen/wasmtarget -e 'using Pkg; Pkg.instantiate()'
#     julia --project=gen/wasmtarget gen/wasmtarget/build.jl
using WasmTarget

const ROOT = dirname(dirname(@__DIR__))
include(joinpath(ROOT, "src", "viewer", "ViewerCore.jl"))
Core.include(ViewerCore, joinpath(@__DIR__, "web.jl"))

entries = [
    WasmTarget.Entry(ViewerCore.read, (Int32, Int32)),
    WasmTarget.Entry(ViewerCore.ready, ()),
    WasmTarget.Entry(ViewerCore.draw, (Int32, Int32, Float32)),
]
program = WasmTarget.compile(entries; config = WasmTarget.Config(host_modules = ["gpu"], opt_level = :O3))
path = joinpath(ROOT, "web", "core.wasm")
write(path, program)
println(path, ": ", length(program) ÷ 1000, " kB")
