# Where a host draws: into a picture, or on the surface of a window. Each of them has these functions:
#
#     format(screen)    how a pixel is saved
#     view!(screen)     the texture for the next frame
#     show!(screen)     the frame is ready
#     close(screen)

struct Texture
    handle::C.WGPUTexture
    views::Vector{C.WGPUTextureView}    # one of each level
end

# ## Pictures

"""
    Picture(device, width, height, format = RGBA)

A picture in the memory of the graphics card. [`pixels`](@ref) gives its colors. A host that draws in a window needs a
picture with the `format` of the window.
"""
mutable struct Picture
    const device::Device
    const width::Int
    const height::Int
    const format::C.WGPUTextureFormat
    const texture::Texture
    open::Bool
end
function Picture(device::Device, width, height, format = RGBA)
    texture = Texture(device, width, height, format; usage = ViewerCore.ATTACHMENT | ViewerCore.COPIED)
    return finalizer(close, Picture(device, width, height, format, texture, true))
end
const RGBA, BGRA = C.WGPUTextureFormat_RGBA8Unorm, C.WGPUTextureFormat_BGRA8Unorm
format(picture::Picture) = picture.format
view!(picture::Picture) = first(picture.texture.views)
show!(::Picture) = nothing
function Base.close(picture::Picture)
    picture.open && free(picture.texture)
    picture.open = false
    return
end

note_mapped(status, message, mapped::Ptr{Cvoid}, _)::Cvoid = (unsafe_store!(Ptr{Cuint}(mapped), status); nothing)

"The colors of a picture, 8 bits for each of red, green, blue and opacity, by column and row from the upper left corner."
function pixels(picture::Picture)
    colors = read_pixels(NTuple{4, UInt8}, picture.device, picture.texture, (0, 0, picture.width, picture.height))
    picture.format == BGRA && map!(((b, g, r, a),) -> (r, g, b, a), colors, colors)
    return colors
end

# The pixels of a texture in the rectangle `area`: its left and top edge, its width and its height. `T` is a pixel.
function read_pixels(::Type{T}, device::Device, texture::Texture, area) where {T}
    left, top, width, height = area
    ## wgpu copies rows of a multiple of 256 bytes.
    row = 256cld(sizeof(T) * width, 256)
    size = row * height
    buffer = C.wgpuDeviceCreateBuffer(device.handle, Ref(make(C.WGPUBufferDescriptor; usage = COPY_TARGET | MAP_READ, size)))
    encoder = C.wgpuDeviceCreateCommandEncoder(device.handle, C_NULL)
    from = make(C.WGPUTexelCopyTextureInfo; texture = texture.handle, origin = C.WGPUOrigin3D(left, top, 0), aspect = C.WGPUTextureAspect_All)
    to = C.WGPUTexelCopyBufferInfo(C.WGPUTexelCopyBufferLayout(0, row, height), buffer)
    C.wgpuCommandEncoderCopyTextureToBuffer(encoder, Ref(from), Ref(to), Ref(C.WGPUExtent3D(width, height, 1)))
    commands = Ref(C.wgpuCommandEncoderFinish(encoder, C_NULL))
    check_faults()
    C.wgpuQueueSubmit(device.queue, 1, commands)
    mapped = Ref{Cuint}(0)
    values = Matrix{T}(undef, width, height)
    GC.@preserve mapped values begin
        info = make(C.WGPUBufferMapCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, userdata1 = Base.unsafe_convert(Ptr{Cuint}, mapped),
            callback = @cfunction(note_mapped, Cvoid, (Cuint, C.WGPUStringView, Ptr{Cvoid}, Ptr{Cvoid})))
        C.wgpuBufferMapAsync(buffer, MAP_READ, 0, size, info)
        C.wgpuDevicePoll(device.handle, true, C_NULL)
        check_faults()
        mapped[] == UInt32(C.WGPUMapAsyncStatus_Success) || error("wgpu could not read the picture")
        bytes = Ptr{UInt8}(C.wgpuBufferGetConstMappedRange(buffer, 0, size))
        for y in 1:height
            unsafe_copyto!(Ptr{UInt8}(pointer(values, 1 + width * (y - 1))), bytes + row * (y - 1), sizeof(T) * width)
        end
    end
    C.wgpuBufferUnmap(buffer)
    C.wgpuCommandBufferRelease(commands[])
    C.wgpuCommandEncoderRelease(encoder)
    free(buffer)
    return values
end

# ## The surface of a window

# What each system calls a window, as wgpu takes it.
mutable struct NativeWindow{T}
    source::T
end

"""
    Surface(device, native, width, height)

A part of the screen that a host draws on, of `width` × `height` pixels. `native` says what the system calls it. It can belong
to a window of the viewer, for which [`native_window`](@ref) gives it, or to a window of another program part.
`resize!(surface, width, height)` gives it a new size.
"""
mutable struct Surface
    const device::Device
    const handle::C.WGPUSurface
    const format::C.WGPUTextureFormat
    width::Int
    height::Int
    texture::C.WGPUTexture
    view::C.WGPUTextureView
end

function Surface(device::Device, native::NativeWindow, width, height)
    handle = GC.@preserve native C.wgpuInstanceCreateSurface(device.instance,
        Ref(make(C.WGPUSurfaceDescriptor; nextInChain = Ptr{C.WGPUChainedStruct}(pointer_from_objref(native)))))
    check_faults()
    can = Ref(zeroed(C.WGPUSurfaceCapabilities))
    C.wgpuSurfaceGetCapabilities(handle, device.adapter, can)
    formats = unsafe_wrap(Array, can[].formats, can[].formatCount)
    ## The colors of a figure are those of the screen, so wgpu must not convert them as the formats named sRGB do.
    plain = filter(in((BGRA, RGBA)), formats)
    isempty(plain) && error("The window has no format for colors of 8 bits, only ", formats)
    format = first(plain)
    C.wgpuSurfaceCapabilitiesFreeMembers(can[])
    surface = Surface(device, handle, format, 0, 0, C_NULL, C_NULL)
    return resize!(surface, width, height)
end

function Base.resize!(surface::Surface, width::Integer, height::Integer)
    (surface.width, surface.height) == (width, height) && return surface
    surface.width, surface.height = width, height
    configure!(surface)
    return surface
end
function configure!(surface)
    min(surface.width, surface.height) > 0 || return
    settings = make(C.WGPUSurfaceConfiguration; device = surface.device.handle, surface.format, usage = DRAW_ON,
        surface.width, surface.height, alphaMode = C.WGPUCompositeAlphaMode_Auto, presentMode = C.WGPUPresentMode_Fifo)
    ## wgpu refuses new settings while another thread gives work to the graphics card.
    @lock DEVICE_LOCK begin
        C.wgpuSurfaceConfigure(surface.handle, Ref(settings))
        check_faults()
    end
    return
end

format(surface::Surface) = surface.format
view!(surface::Surface) = is_ready!(surface) ? surface.view : error("The window gives no texture to draw on")

"Whether the window has a texture for the next frame. macOS gives none while other windows cover this one."
function is_ready!(surface::Surface)
    surface.view == C_NULL || return true
    for _ in 1:2
        next = Ref(zeroed(C.WGPUSurfaceTexture))
        ## This waits until the screen has shown an earlier frame, and Julia's garbage collector may run meanwhile.
        @ccall gc_safe = true libwgpu_native.wgpuSurfaceGetCurrentTexture(surface.handle::C.WGPUSurface, next::Ptr{C.WGPUSurfaceTexture})::Cvoid
        if next[].status in (C.WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal, C.WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal)
            surface.texture = next[].texture
            surface.view = view_level(surface.texture, 0)
            return true
        end
        next[].texture == C_NULL || C.wgpuTextureRelease(next[].texture)
        UInt32(next[].status) in (UInt32(C.WGPUSurfaceGetCurrentTextureStatus_Timeout), UInt32(C.WGPUSurfaceGetCurrentTextureStatus_Occluded)) && return false
        ## The window changed since the last frame.
        configure!(surface)
    end
    return false
end
function show!(surface::Surface)
    surface.view == C_NULL && return
    C.wgpuSurfacePresent(surface.handle)
    C.wgpuTextureViewRelease(surface.view)
    C.wgpuTextureRelease(surface.texture)
    surface.view, surface.texture = C_NULL, C_NULL
    return
end
Base.close(surface::Surface) = C.wgpuSurfaceRelease(surface.handle)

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
