# # The host in a Julia session
#
# These types hold a part of the host that lies outside of the memory that Julia manages: the graphics card, a screen, and what a
# figure has on the card. Julia gives each one back when nothing uses it any more. A fault of wgpu is an error here.

"""
    Device()

The graphics card. Every figure draws with the same one: see [`device`](@ref).
"""
mutable struct Device
    const card::At{Card}
end
function Device()
    device = Device(open_card())
    check_faults(device)
    return device
end

const DEVICE = Ref{Union{Nothing, Device}}(nothing)
# Whoever uses the device, a viewer core or its host holds this lock. The viewer's thread takes it too, so hold it only for a
# moment, and never while waiting for that thread.
const DEVICE_LOCK = ReentrantLock()

"The device that every figure of this Julia process draws with."
device() = @lock DEVICE_LOCK begin
    isnothing(DEVICE[]) && (DEVICE[] = Device())
    DEVICE[]
end

# Throw what wgpu reported since the last call.
function check_faults(device::Device)
    has_fault(device.card) || return
    faults = device.card.faults
    text = String([faults[i] for i in 1:length(faults)])
    empty!(faults)
    error("wgpu: ", text)
end

"The name of the graphics card and of the system's interface to it, such as Metal."
function Base.show(io::IO, device::Device)
    info = Ref(zeroed(C.WGPUAdapterInfo))
    C.wgpuAdapterGetInfo(device.card.adapter, info)
    name = info[].device.data == C_NULL ? "" : unsafe_string(Ptr{UInt8}(info[].device.data), info[].device.length)
    print(io, "Device(", name, ", ", replace(string(info[].backendType), "WGPUBackendType_" => ""), ")")
    C.wgpuAdapterInfoFreeMembers(info[])
    return
end

# ## Screens

"""
    Picture(device, width, height, format = RGBA)

A picture in the memory of the graphics card. [`pixels`](@ref) gives its colors. A host that draws in a window needs a
picture with the `format` of the window.
"""
mutable struct Picture
    const device::Device
    screen::At{Screen}
end

"""
    Surface(device, native, width, height)

A part of the screen that a host draws on, of `width` × `height` pixels. `native` says what the system calls it. It can belong
to a window of the viewer, for which [`native_window`](@ref) gives it, or to a window of another program part.
`resize!(surface, width, height)` gives it a new size.
"""
mutable struct Surface
    const device::Device
    screen::At{Screen}
end

function Picture(device::Device, width, height, format = RGBA)
    picture = finalizer(close, Picture(device, open_picture(device.card, Int(width), Int(height), format)))
    check_faults(device)
    return picture
end

# What each system calls a window, as wgpu takes it.
mutable struct NativeWindow{T}
    source::T
end
function Surface(device::Device, native::NativeWindow, width, height)
    surface = GC.@preserve native Surface(device, open_surface(device.card, Ptr{C.WGPUChainedStruct}(pointer_from_objref(native)), Int(width), Int(height)))
    check_faults(device)
    return surface
end

function Base.getproperty(shown::Union{Picture, Surface}, name::Symbol)
    name in (:width, :height, :format) && return getproperty(getfield(shown, :screen), name)
    return getfield(shown, name)
end
Base.isopen(shown::Union{Picture, Surface}) = address(shown.screen) != 0
function Base.close(shown::Union{Picture, Surface})
    isopen(shown) && close_screen!(shown.screen)
    shown.screen = At{Screen}(0)
    return
end
format(shown::Union{Picture, Surface}) = shown.format

function Base.resize!(surface::Surface, width::Integer, height::Integer)
    ## wgpu refuses new settings while another thread gives work to the graphics card.
    @lock DEVICE_LOCK begin
        resize_screen!(surface.screen, Int(width), Int(height))
        check_faults(surface.device)
    end
    return surface
end
"Whether the window has a texture for the next frame. macOS gives none while other windows cover this one."
is_ready!(surface::Surface) = has_texture!(surface.screen)

"The colors of a picture, 8 bits for each of red, green, blue and opacity, by column and row from the upper left corner."
function pixels(picture::Picture)
    colors = read_pixels(NTuple{4, UInt8}, picture.device, picture.screen.texture, (0, 0, picture.width, picture.height))
    picture.format == BGRA && map!(((b, g, r, a),) -> (r, g, b, a), colors, colors)
    return colors
end

# The pixels of a texture in the rectangle `area`: its left and top edge, its width and its height. `T` is a pixel.
function read_pixels(::Type{T}, device::Device, texture::C.WGPUTexture, area) where {T}
    left, top, width, height = Int.(area)
    values = Matrix{T}(undef, width, height)
    GC.@preserve values read_pixels!(device.card, texture, sizeof(T), left, top, width, height, Address(pointer(values)))
    check_faults(device)
    return values
end

"What the system calls a window of GLFW."
function native_window end
@static if Sys.isapple()
    function native_window(window)
        layer = metal_layer(GLFW.GetCocoaWindow(window))
        return NativeWindow(C.WGPUSurfaceSourceMetalLayer(C.WGPUChainedStruct(C_NULL, C.WGPUSType_SurfaceSourceMetalLayer), layer))
    end
elseif Sys.iswindows()
    function native_window(window)
        instance = ccall((:GetModuleHandleW, "kernel32"), stdcall, Ptr{Cvoid}, (Ptr{Cvoid},), C_NULL)
        return NativeWindow(C.WGPUSurfaceSourceWindowsHWND(C.WGPUChainedStruct(C_NULL, C.WGPUSType_SurfaceSourceWindowsHWND), instance, GLFW.GetWin32Window(window)))
    end
else
    function native_window(window)
        if GLFW.GetPlatform() == GLFW.PLATFORM_WAYLAND
            display = GLFW.GetWaylandDisplay()
            surface = GLFW.GetWaylandWindow(window)
            return NativeWindow(C.WGPUSurfaceSourceWaylandSurface(C.WGPUChainedStruct(C_NULL, C.WGPUSType_SurfaceSourceWaylandSurface), display, surface))
        end
        display = GLFW.GetX11Display()
        id = GLFW.GetX11Window(window)
        return NativeWindow(C.WGPUSurfaceSourceXlibWindow(C.WGPUChainedStruct(C_NULL, C.WGPUSType_SurfaceSourceXlibWindow), display, id))
    end
end

# ## Hosts

"""
    Host(device, screen)

What one figure has on the graphics card. [`run!`](@ref) runs the commands of the viewer core, and what they draw on the screen goes to `host.screen`: a [`Picture`](@ref), or a [`Surface`](@ref) of a window. It can change
from one picture to the next, as long as both have the same format.
"""
mutable struct Host
    const device::Device
    screen::Union{Picture, Surface}
    runner::At{Runner}
end
Host(device::Device, screen) = finalizer(close, Host(device, screen, open_runner(device.card, screen.screen)))

# Let go of everything on the graphics card.
function Base.close(host::Host)
    address(host.runner) == 0 || close_runner!(host.runner)
    host.runner = At{Runner}(0)
    return
end

"""
    run!(host, commands, arrays = Dict())

Run `commands` in their order. They fill buffers from `arrays`, which has each array by its number. A fault in the commands
throws an error, and the picture that they were drawing is lost.
"""
function run!(host::Host, commands::ViewerCore.Commands, arrays = NO_ARRAYS)
    words, runner, screen = commands.words, host.runner, host.screen
    address(runner) == 0 && error("The host is closed.")
    runner.screen = screen.screen
    owners = collect(Any, values(arrays))
    GC.@preserve arrays owners words screen host begin
        given = [given_array(number, array, pointer(owners, i)) for (i, (number, array)) in enumerate(arrays)]
        GC.@preserve given begin
            runner.arrays, runner.array_count = Address(pointer(given)), length(given)
            run!(runner, Address(pointer(words)), length(words))
        end
    end
    check_faults(host.device)
    return
end
const NO_ARRAYS = Dict{UInt32, Vector{UInt8}}()

# An array for `run!` has these functions. `from` and `count` are whole values, counted in bytes.
"The number of bytes of an array."
count_bytes(bytes::Vector{UInt8}) = length(bytes)
"Copy `count` bytes of an array to `to`, from the byte `from` on, counted from 0."
copy_part!(to::Ptr{UInt8}, bytes::Vector{UInt8}, from, count) = (unsafe_copyto!(to, pointer(bytes, from + 1), count); nothing)
"Where Julia keeps the bytes of an array, or null if `copy_part!` has to compute them."
memory(array) = Ptr{UInt8}(C_NULL)

# `owner` is where Julia has the reference to the array.
give_part(to, owner, from, count)::Cvoid = copy_part!(to, unsafe_load(owner), from, count)
given_array(number, array, owner) = GivenArray(number, count_bytes(array), Address(memory(array)),
    @cfunction(give_part, Cvoid, (Ptr{UInt8}, Ptr{Any}, Int, Int)), Ptr{Cvoid}(owner))

read_pixels(::Type{T}, host::Host, id::Integer, area) where {T} = read_pixels(T, host.device, texture(host.runner, UInt32(id)).handle, area)
