# Compile the viewer to a file that needs no Julia. StaticCompiler does it, which leaves out Julia's runtime: the garbage
# collector, the compiler and the errors. So the build fails if the viewer needs one of them, and then says where.
#
#     julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'
#     julia --project=gen/core gen/core/build.jl web               for browsers: web/core.wasm, the core for figures that a running Julia keeps up to
#                                                                  date, web/saved.wasm, the core for the webpages of `save`, and web/makie.wasm,
#                                                                  functions of Makie for those webpages. The last two have a list of their parts: see
#                                                                  `parts.jl`
#     julia --project=gen/core gen/core/build.jl library           the library in `native`, with which WgpuMakie draws on the desktop:
#                                                                  the core and the host. It uses the library of wgpu
#     julia --project=gen/core gen/core/build.jl library <folder>  the same library in another folder
using StaticCompiler
using StaticCompiler: @override, StaticTarget, LLDToolchain, StaticCompilerParams
using StaticTools: StaticTools, StaticString
using StaticCompiler.GPUCompiler: GPUCompiler, CompilerJob
using StaticCompiler.GPUCompiler.CC: OptimizationParams
using Base.BinaryPlatforms: HostPlatform
using LLVM: LLVM, run!, ConstantMergePass, MergeFunctionsPass, GlobalDCEPass
# StaticCompiler links with the compiler of Clang_jll and the linker of LLD_jll if they are loaded.
import Clang_jll, LLD_jll, wgpu_native_jll
import Binaryen_jll

const ROOT = dirname(dirname(@__DIR__))
# How many bits an address has: see `memory.jl`.
const ADDRESS = ARGS[1] == "web" ? UInt32 : UInt64
include(joinpath(ROOT, "src", "viewer", "ViewerCore.jl"))
using .ViewerCore: Address

end_program() = Base.llvmcall(("""
    declare void @llvm.trap()
    define void @entry() #0 {
      call void @llvm.trap()
      unreachable
    }
    attributes #0 = { alwaysinline noreturn }""", "entry"), Union{}, Tuple{})

# StaticCompiler lets a failed division print a message and leave the program. Here it ends as `fault` does.
@override Base.println(message::StaticString) = nothing
@override StaticTools.exit(code::Int32) = ViewerCore.fault()

# Julia checks the names of keyword arguments with a vector, and only when the function runs. The names are right: the tests
# in a Julia session would fail otherwise. So no name is given that the function doesn't know.
@override Base.diff_names(given::Tuple{Vararg{Symbol}}, known::Tuple{Vararg{Symbol}}) = ()

# StaticCompiler compiles each function of the library with all that it calls, and puts them together. Keep one copy of the
# tables, and then one of each function: once no two copies of the smallest functions are left, those that call them are equal.
function merge_copies!(program::LLVM.Module)
    run!(ConstantMergePass(), program)
    for _ in 1:20
        run!(MergeFunctionsPass(), program)
        run!(GlobalDCEPass(), program)
    end
    return
end

install(path, folder) = (file = cp(path, joinpath(folder, basename(path)); force = true); println(file, ": ", round(filesize(file) / 1000; digits = 1), " kB"))

if ARGS[1] == "web"
    include("parts.jl")
    # Julia copies small functions into each place that calls them, which saves the time of a call. Each reader of a webpage downloads these copies, so
    # here only functions with a cost of up to 30 are copied, by Julia's estimate of the time that they take. That makes the compressed core 9 % smaller than
    # with Julia's limit of 100, and a frame takes a few microseconds longer. With a limit of 20, the core grows again.
    # Some functions in the core for an entry of a matrix have `@inline`: only as a part of their caller do they need no check of the entry's number,
    # whose error WebAssembly lacks.
    GPUCompiler.optimization_params(::CompilerJob{<:Any, StaticCompilerParams}) = OptimizationParams(; compilesig_invokes = false, inline_cost_threshold = 30)
    # The steps of a range are never 0 here, so this needs no error, which WebAssembly lacks.
    @override function Base.steprange_last(start::Int, step::Int, stop::Int)
        stop == start && return stop
        (step > 0) == (stop > start) || return start - step
        return stop - rem(stop - start, step)
    end

    # Let LLVM optimize the whole program once more, now for a small size (`Oz`) instead of speed. So it no longer writes a loop as several steps in a row, for example.
    function shorten!(program)
        for f in LLVM.functions(program), attribute in ("optsize", "minsize")
            LLVM.isdeclaration(f) || push!(LLVM.function_attributes(f), LLVM.EnumAttribute(attribute, 0))
        end
        ## Without the layout of the memory in WebAssembly, LLVM would take a struct of a 32-bit and a 64-bit number for 12 bytes instead of 16, and lose the last ones.
        LLVM.datalayout!(program, LLVM.DataLayout(LLVM.TargetMachine(LLVM.Target(triple = LLVM.triple(program)), LLVM.triple(program))))
        run!("default<Oz>", program)
        merge_copies!(program)
    end

    # Compile functions to a file in `web`. A browser has no functions of the system or of Julia, so the build fails if they call one that is not in `MATH`.
    ## `parts` says what `save` can leave out of the file: see `write_parts`.
    function compile_for_web(functions, name; link! = Returns(nothing), parts = [])
        function finish!(program)
            link!(program)
            merge_copies!(program)
            shorten!(program)
            missing_functions = filter(name -> !startswith(name, "llvm.") && Symbol(name) ∉ MATH, [LLVM.name(f) for f in LLVM.functions(program) if LLVM.isdeclaration(f)])
            isempty(missing_functions) || error("A browser does not have these functions, which $name.wasm calls: ", join(missing_functions, ", "))
        end
        exports = ["--export=$(nameof(f))" for (f, _) in functions]
        target = StaticTarget("wasm32-unknown-unknown"; toolchain = LLDToolchain(:wasm; flags = `$exports`), retarget = true)
        ## StaticCompiler takes the first function for the start of a program, which has no arguments.
        path = compile_executable([(start, ()); functions], mktempdir(), name; target, llvm_finalize = finish!)
        ## Binaryen shortens the code that LLVM made. It repeats its steps until the code no longer gets shorter (`converge`), and first finds out what
        ## each function can change (`generate-global-effects`), so that it can move and join more calls. The linker puts nothing into the first
        ## 1024 bytes of the memory, and with `low-memory-unused` Binaryen can count on it. `memory-packing` would leave out the zeros between the tables, but gzip stores them in less space than the gaps.
        ## The functions of parts stay functions of their own.
        separate = ["--no-inline=$(compiled_name(f))_*" for part in parts for f in part.functions]
        options = `$separate --generate-global-effects -O3 --converge --low-memory-unused --skip-pass=memory-packing --strip-producers`
        named, small = joinpath(mktempdir(), "named.wasm"), joinpath(mktempdir(), "$name.wasm")
        run(`$(Binaryen_jll.wasmopt()) $options $path -g -o $named`)
        ## Only a debugger needs the names of the functions.
        run(`$(Binaryen_jll.wasmopt()) --strip-debug --strip-target-features $named -o $small`)
        install(small, joinpath(ROOT, "web"))
        isempty(parts) || install(write_parts(joinpath(dirname(small), "$name.json"), read(`$(Binaryen_jll.wasmdis()) $named`, String), read(small), parts), joinpath(ROOT, "web"))
    end
    start() = UInt32(0)
    # Each browser has these functions in `Math` of JavaScript, so nobody has to download Julia's code for them.
    const MATH = (:sin, :cos, :tan, :exp, :pow, :hypot)
    for name in (:sin, :cos, :tan, :exp)
        @eval @override Base.$name(x::Float64) = ccall($("extern $name"), llvmcall, Float64, (Float64,), x)
    end
    @override Base.sincos(x::Float64) = (sin(x), cos(x))
    @override Base.tand(x::Float64) = tan(deg2rad(x))
    @override Base.:^(x::Float64, n::Int) = ccall("extern pow", llvmcall, Float64, (Float64, Float64), x, Float64(n))
    # WebAssembly has no errors of Julia, so the core ends.
    @override @noinline ViewerCore.fault() = end_program()
    # In a browser, the memory of the core grows by pages of 2^16 bytes, and never shrinks. The instruction that does it is unknown to
    # Julia, so the function `grow_memory` comes from a program in LLVM's language, which joins the core at the end.
    @override function ViewerCore.take(bytes::Int)
        page = ccall("extern grow_memory", llvmcall, UInt32, (UInt32,), ((bytes + 0xffff) >> 16) % UInt32)
        return page == typemax(UInt32) ? Address(0) : (page % Address) << 16
    end
    @override ViewerCore.let_go(block::Address) = nothing
    link_memory!(program) = LLVM.link!(program, parse(LLVM.Module, """
        target triple = "wasm32-unknown-unknown"
        declare i32 @llvm.wasm.memory.grow.i32(i32, i32)
        define i32 @grow_memory(i32 %pages) {
          %page = call i32 @llvm.wasm.memory.grow.i32(i32 0, i32 %pages)
          ret i32 %page
        }"""))
    compile_for_web([ViewerCore.SAVED_LIBRARY; ViewerCore.LIVE_LIBRARY], "core"; link! = link_memory!)
    ## A new method in place of an `@override`, which would not reach the functions that are already compiled.
    @eval ViewerCore is_live() = false
    compile_for_web(ViewerCore.SAVED_LIBRARY, "saved"; link! = link_memory!, parts = ViewerCore.CODE_OF_PARTS)
    ## The core knows nothing about Makie, so these functions have a file of their own.
    include("makie.jl")
    ## A webpage needs only the functions for the cameras that its figures have.
    compile_for_web(MAKIE_FUNCTIONS, "makie"; parts = [(name = nameof(f), functions = [f], shaders = []) for (f, _) in MAKIE_FUNCTIONS])
else
    @override ViewerCore.take(bytes::Int) = Address(StaticTools.malloc(bytes))
    @override ViewerCore.let_go(block::Address) = (StaticTools.free(Ptr{Cvoid}(block)); nothing)
    include("link.jl")
    function finish!(program)
        LLVM.link!(program, parse(LLVM.Module, VARIABLES))
        merge_copies!(program)
    end
    ## The library also runs on other computers than this one: a release has it, and GitHub's machines have several processors. So it is made for every
    ## x86 processor with AVX2, or every Mac with Apple's processors, and not for the processor of this machine.
    target = StaticTarget(HostPlatform(), Sys.ARCH == :x86_64 ? "x86-64-v3" : Sys.isapple() ? "apple-m1" : "generic")
    path = compile_shlib([ViewerCore.LIBRARY; ViewerHost.LIBRARY], mktempdir(), "wgpu_makie_desktop"; target, llvm_finalize = finish!, cflags = link_wgpu())
    install(path, mkpath(get(ARGS, 2, joinpath(ROOT, "native"))))
end
