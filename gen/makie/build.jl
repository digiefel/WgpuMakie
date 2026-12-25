# Compile functions of Makie to `web/makie.wasm`, for web pages that `save` writes. It is a file of its own beside the core of the viewer, which
# knows nothing about Makie.
#
#     julia --project=gen/makie -e 'using Pkg; Pkg.instantiate()'
#     julia --project=gen/makie gen/makie/build.jl
using StaticCompiler, StaticTools
using StaticCompiler: @override, StaticTarget, LLDToolchain
using LLVM: LLVM, run!, ConstantMergePass, MergeFunctionsPass, GlobalDCEPass
# StaticCompiler links with the compiler of Clang_jll and the linker of LLD_jll if they are loaded.
import Clang_jll, LLD_jll
include("camera.jl")

end_program() = Base.llvmcall(("""
    declare void @llvm.trap()
    define void @entry() #0 {
      call void @llvm.trap()
      unreachable
    }
    attributes #0 = { alwaysinline noreturn }""", "entry"), Union{}, Tuple{})
# An error of Julia ends the function with an error of the page. So its message is never made.
@override @noinline Base.error(parts::Vararg{Any, N}) where {N} = end_program()
@override Base.string(parts::Vararg{Union{String, Float64}, N}) where {N} = ""
@override @noinline Core.DomainError(value, message) = end_program()
# The tangent of an angle beyond a million needs numbers of 128 bits, which a page lacks. A field of view is smaller.
@override @noinline Base.Math.paynehanek(x::Float64) = end_program()
@override Base.println(message::StaticString) = nothing
@override StaticTools.exit(code::Int32) = end_program()

function finish!(program)
    foreach(pass -> run!(pass, program), (ConstantMergePass(), MergeFunctionsPass(), GlobalDCEPass()))
    missing_functions = filter(!startswith("llvm."), [LLVM.name(f) for f in LLVM.functions(program) if LLVM.isdeclaration(f)])
    isempty(missing_functions) || error("A page does not have these functions, which Makie calls: ", join(missing_functions, ", "))
    return
end
# StaticCompiler takes the first function for the start of a program, which has no arguments.
functions = [(camera_numbers, ()); (camera_flat, (Address,)); [(f, (Address,)) for f in CAMERAS]]
exports = ["--export=$(nameof(f))" for (f, _) in functions]
target = StaticTarget("wasm32-unknown-unknown"; toolchain = LLDToolchain(:wasm; flags = `$exports --strip-all`), retarget = true)
path = compile_executable(functions, mktempdir(), "makie"; target, llvm_finalize = finish!)
file = cp(path, joinpath(dirname(dirname(@__DIR__)), "web", "makie.wasm"); force = true)
println(file, ": ", round(filesize(file) / 1000; digits = 1), " kB")
