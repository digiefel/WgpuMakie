# How the library calls the functions of others, and they call its own.

# ## Calls of C
#
# In a running Julia, `@ccall` looks for a function in a library that is already loaded. Here the functions of wgpu are in the same file, and
# those of the system in libraries that the linker knows. So the files of the host are read with each `@ccall` turned into a call of the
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

# ## Linking wgpu
#
# The project wgpu-native publishes its library as an archive that a linker can take functions from. The version is that of
# `wgpu_native_jll`, for which `C.jl` is made.
const WGPU_VERSION = "v29.0.1.1"
const WGPU_ARCHIVES = Dict(
    "linux-x86_64" => "95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a",
    "linux-aarch64" => "015fcdf1dbae82e614a783cc38017e5399ae0927a889fe9b69c9b664bc61b47a",
    "macos-x86_64" => "8e2f7378548ddd0e2cf21e7d864dda46e953f0af724855a33778b85ead206d41",
    "macos-aarch64" => "a5797a37b1adf720bcd5dcffb291edbbd5b7b14be0a3874c28e6393a655a7a3e",
    "windows-x86_64-gnu" => "d471e3614733c1d4ddd61bfd19868356477d0d37bf531bf8c6cb64a7f579bd2a",
)

# Get the archive, and return the arguments for the linker: the archive, and the libraries of the system that wgpu needs. The linker leaves
# out what no function of the viewer needs, and hides the functions of wgpu, so that a program can have another version of it as well.
function link_wgpu()
    name = Sys.isapple() ? "macos-$(Sys.ARCH)" : Sys.iswindows() ? "windows-$(Sys.ARCH)-gnu" : "linux-$(Sys.ARCH)"
    folder = mktempdir()
    file = download("https://github.com/gfx-rs/wgpu-native/releases/download/$WGPU_VERSION/wgpu-$name-release.zip", joinpath(folder, "wgpu.zip"))
    bytes2hex(open(sha256, file)) == WGPU_ARCHIVES[name] || error("The file of wgpu-native for $name is not the one that is known")
    run(pipeline(`$(p7zip_jll.p7zip()) x $file -o$folder -y`; stdout = devnull))
    archive = joinpath(folder, "lib", "libwgpu_native.a")
    Sys.isapple() && return `-Wl,-load_hidden,$archive -Wl,-dead_strip $(split("-framework Metal -framework QuartzCore -framework Foundation -framework CoreFoundation -lobjc -liconv"))`
    left_out = `-Wl,--gc-sections -Wl,--exclude-libs,ALL -Wl,-s`
    Sys.iswindows() && return `$archive $left_out -static-libgcc $(split("-ld3dcompiler -lws2_32 -luserenv -lbcrypt -lntdll -lopengl32 -lgdi32 -lole32 -loleaut32 -lruntimeobject -lpropsys"))`
    return `$archive $left_out -Wl,-z,defs -lm -lpthread -ldl -lc`
end
