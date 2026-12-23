# How the library calls the functions of others, and they call its own.

# ## Calls of C
#
# In a running Julia, `@ccall` looks for a function in a library that is already loaded. Here the functions are in libraries that the linker
# knows: that of wgpu, and those of the system. So the files of the host are read with each `@ccall` turned into a call of the
# address that the linker gives the function. A call of an address that the code has itself stays as it is.
function link_calls(code)
    code isa Expr || return code
    code.head == :using && any(==(:wgpu_native_jll), code.args[1].args) && return nothing
    code.head == :export && return nothing
    if code.head == :macrocall && code.args[1] == Symbol("@ccall") && code.args[end].args[1].args[1].head == :.
        call, result = code.args[end].args
        name, arguments = call.args[1].args[2].value, call.args[2:end]
        types = Expr(:tuple, (argument.args[2] for argument in arguments)...)
        return :(ccall($(address_of(name)), $result, $types, $((argument.args[1] for argument in arguments)...)))
    end
    return Expr(code.head, map(link_calls, code.args)...)
end
# Code that gives the address of the function `name`, in LLVM's language.
address_of(name) = :(Base.llvmcall(($("""
    @$name = external global i8
    define ptr @entry() #0 { ret ptr @$name }
    attributes #0 = { alwaysinline }"""), "entry"), Ptr{Cvoid}, Tuple{}))

"The address of the function or of the variable `name` of the library, for C code to call it."
macro exported(name)
    return address_of(name)
end

include(joinpath(ROOT, "src", "host", "ViewerHost.jl"))

# The variables of the library: see `the_app` and `escape_fault`.
const VARIABLES = "@viewer_app_address = hidden global i64 0\n@viewer_drawing_address = hidden global i64 0"

@override @noinline ViewerCore.fault() = (ViewerHost.escape_fault(); end_program())

# `make` takes the fields of a struct as keyword arguments. Julia gives them a type for all their values, which nothing uses, and which
# it finds only when the function runs.
@override Base.nteltype(::Type{NamedTuple{names, T}} where names) where {T} = Any

# ## Linking
#
# wgpu stays a library of its own, the one of `wgpu_native_jll`, for which `C.jl` is made. The viewer's library only names it, and a program
# loads both:
#
#     WgpuMakie ──▶ the viewer's library: core and host ──▶ libwgpu_native ──▶ Vulkan, Metal or Direct3D
#
# The other arguments leave out what no function of the viewer needs.
function link_wgpu()
    wgpu = wgpu_native_jll.libwgpu_native_path
    Sys.isapple() && return `$wgpu -Wl,-dead_strip -Wl,-x`
    left_out = `-Wl,--gc-sections -Wl,-s`
    Sys.iswindows() && return `$wgpu $left_out -static-libgcc -lole32`
    return `$wgpu $left_out -Wl,-z,defs -lpthread -ldl -lc`
end
