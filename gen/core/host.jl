# The host of the desktop, as `build.jl` compiles it together with wgpu.

# ## Calls of wgpu
#
# In a Julia session, the binding looks for wgpu's functions in a library that is already loaded. Here the functions are in the same
# file. So the binding is read with each `@ccall` turned into a call of the address that the linker gives the function.
function link_calls(code)
    code isa Expr || return code
    code.head == :using && any(==(:wgpu_native_jll), code.args[1].args) && return nothing
    code.head == :export && return nothing
    if code.head == :macrocall && code.args[1] == Symbol("@ccall")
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

module Desktop
    using ..Main: link_calls, ROOT, ViewerCore
    const FOLDER = joinpath(ROOT, "src", "desktop")
    include(link_calls, joinpath(FOLDER, "C.jl"))
    using .C
    include(joinpath(FOLDER, "device.jl"))
    include(link_calls, joinpath(FOLDER, "surface.jl"))
    include(joinpath(FOLDER, "host.jl"))
    include(joinpath(FOLDER, "library.jl"))
end

# `make` takes the fields of a struct as keyword arguments. Julia gives them a type for all their values, which nothing uses, and which
# it finds only when the function runs.
@override Base.nteltype(::Type{NamedTuple{names, T}} where names) where {T} = Any

# ## Functions that wgpu calls
#
# A compiled function takes only numbers and addresses. C passes the struct `WGPUStringView`, which has two of them, as two arguments,
# and on Windows as its address.
@static if Sys.iswindows()
    viewer_fault(device::Ptr{Cvoid}, type::Cuint, message::Ptr{Desktop.C.WGPUStringView}, card::Ptr{Cvoid}, other::Ptr{Cvoid}) =
        (Desktop.report_fault(device, type, unsafe_load(message), card, other); nothing)
    viewer_answer(status::Cuint, handle::Ptr{Cvoid}, message::Ptr{Cvoid}, answer::Ptr{Cvoid}, other::Ptr{Cvoid}) =
        (Desktop.receive_answer(status, handle, message, answer, other); nothing)
    viewer_mapped(status::Cuint, message::Ptr{Cvoid}, mapped::Ptr{Cvoid}, other::Ptr{Cvoid}) = (Desktop.note_mapped(status, message, mapped, other); nothing)
    const CALLBACKS = [(viewer_fault, (Ptr{Cvoid}, Cuint, Ptr{Desktop.C.WGPUStringView}, Ptr{Cvoid}, Ptr{Cvoid})),
        (viewer_answer, (Cuint, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid})), (viewer_mapped, (Cuint, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}))]
else
    viewer_fault(device::Ptr{Cvoid}, type::Cuint, text::Ptr{Cchar}, count::Csize_t, card::Ptr{Cvoid}, other::Ptr{Cvoid}) =
        (Desktop.report_fault(device, type, Desktop.C.WGPUStringView(text, count), card, other); nothing)
    viewer_answer(status::Cuint, handle::Ptr{Cvoid}, text::Ptr{Cvoid}, count::Csize_t, answer::Ptr{Cvoid}, other::Ptr{Cvoid}) =
        (Desktop.receive_answer(status, handle, text, answer, other); nothing)
    viewer_mapped(status::Cuint, text::Ptr{Cvoid}, count::Csize_t, mapped::Ptr{Cvoid}, other::Ptr{Cvoid}) = (Desktop.note_mapped(status, text, mapped, other); nothing)
    const CALLBACKS = [(viewer_fault, (Ptr{Cvoid}, Cuint, Ptr{Cchar}, Csize_t, Ptr{Cvoid}, Ptr{Cvoid})),
        (viewer_answer, (Cuint, Ptr{Cvoid}, Ptr{Cvoid}, Csize_t, Ptr{Cvoid}, Ptr{Cvoid})), (viewer_mapped, (Cuint, Ptr{Cvoid}, Csize_t, Ptr{Cvoid}, Ptr{Cvoid}))]
end
@eval @override Desktop.fault_callback() = $(address_of(:viewer_fault))
@eval @override Desktop.answer_callback() = $(address_of(:viewer_answer))
@eval @override Desktop.mapped_callback() = $(address_of(:viewer_mapped))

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
    return `$archive $left_out -lm -lpthread -ldl`
end
