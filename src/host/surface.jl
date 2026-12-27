# # Where a host draws

# A texture on the graphics card, and how a shader or a drawing sees each of its levels.
struct Texture <: Record
    handle::C.WGPUTexture
    format::C.WGPUTextureFormat
    views::Items{C.WGPUTextureView}
end

function open_texture!(region::At{Region}, card::At{Card}, width, height, format; depth = 0, samples = 1, usage = ViewerCore.ATTACHMENT, levels = 1)
    ## A texture with a depth is a box.
    description = make(C.WGPUTextureDescriptor; usage, dimension = depth == 0 ? C.WGPUTextureDimension_2D : C.WGPUTextureDimension_3D, size = C.WGPUExtent3D(width % UInt32, height % UInt32, max(depth, 1) % UInt32),
        format, mipLevelCount = levels, sampleCount = samples)
    given = given!(region, description)
    texture = new!(region, Texture(C.wgpuDeviceCreateTexture(card.device, given), format, Items{C.WGPUTextureView}(region)))
    give_back!(region, given)
    for level in 0:(levels - 1)
        push!(texture.views, view_level(region, texture.handle, level, depth == 0 ? C.WGPUTextureViewDimension_2D : C.WGPUTextureViewDimension_3D))
    end
    ## A shader can read only the depths of a texture that has counters too.
    format == C.WGPUTextureFormat_Depth24PlusStencil8 && push!(texture.views, view_level(region, texture.handle, 0, C.WGPUTextureViewDimension_2D, true))
    return texture
end
give_back!(region::At{Region}, given::Ptr{T}) where {T} = give_back!(region, Address(given), sizeof(T))

function view_level(region::At{Region}, texture, level, dimension = C.WGPUTextureViewDimension_2D, depth_only = false)
    description = make(C.WGPUTextureViewDescriptor; dimension, baseMipLevel = level, mipLevelCount = 1, arrayLayerCount = 1,
        aspect = depth_only ? C.WGPUTextureAspect_DepthOnly : C.WGPUTextureAspect_All)
    given = given!(region, description)
    view = C.wgpuTextureCreateView(texture, given)
    give_back!(region, given)
    return view
end
function free!(region::At{Region}, texture::At{Texture})
    for view in texture.views
        C.wgpuTextureViewRelease(view)
    end
    C.wgpuTextureDestroy(texture.handle)
    C.wgpuTextureRelease(texture.handle)
    give_back!(texture.views)
    give_back!(region, texture)
    return nothing
end

"""
Where a host draws: a picture in the memory of the graphics card, or a *surface*, a part of the screen that a window has. A
surface gives another texture for each frame.
"""
struct Screen <: Record
    card::At{Card}
    region::Region
    # 0 for a picture.
    surface::C.WGPUSurface
    format::C.WGPUTextureFormat
    width::Int
    height::Int
    # What the next frame is drawn on. Its handle is 0 while a surface has given none.
    texture::C.WGPUTexture
    view::C.WGPUTextureView
end

const RGBA, BGRA = C.WGPUTextureFormat_RGBA8Unorm, C.WGPUTextureFormat_BGRA8Unorm

function new_screen(card::At{Card}, surface, format, width::Int, height::Int)
    screen = At{Screen}(take(sizeof(Screen)))
    address(screen) == 0 && fault()
    store!(address(screen), Screen(card, Region(), surface, format, width, height, C_NULL, C_NULL))
    return screen
end

"A picture of `width` x `height` pixels. A host that draws in a window needs a picture with the `format` of the window."
function open_picture(card::At{Card}, width::Int, height::Int, format = RGBA)
    screen = new_screen(card, C_NULL, format, width, height)
    description = make(C.WGPUTextureDescriptor; usage = ViewerCore.ATTACHMENT | ViewerCore.COPIED, dimension = C.WGPUTextureDimension_2D,
        size = C.WGPUExtent3D(width % UInt32, height % UInt32, 0x00000001), format, mipLevelCount = 1, sampleCount = 1)
    screen.texture = C.wgpuDeviceCreateTexture(card.device, given!(screen.region, description))
    screen.view = view_level(screen.region, screen.texture, 0)
    return screen
end

"The surface of a window, which `source` describes: one of the structs that wgpu calls `WGPUSurfaceSource…`."
function open_surface(card::At{Card}, source::Ptr{C.WGPUChainedStruct}, width::Int, height::Int)
    screen = new_screen(card, C_NULL, RGBA, 0, 0)
    screen.surface = C.wgpuInstanceCreateSurface(card.instance, given!(screen.region, make(C.WGPUSurfaceDescriptor; nextInChain = source)))
    (screen.surface == C_NULL || has_fault(card)) && return screen
    can = given!(screen.region, zeroed(C.WGPUSurfaceCapabilities))
    C.wgpuSurfaceGetCapabilities(screen.surface, card.adapter, can)
    formats = unsafe_load(can)
    screen.format = plain_format(formats.formats, formats.formatCount % Int)
    screen.format == C.WGPUTextureFormat_Undefined && fault!(card, t"The window has no format for colors of 8 bits")
    C.wgpuSurfaceCapabilitiesFreeMembers(formats)
    has_fault(card) || resize_screen!(screen, width, height)
    return screen
end

# The first of the `count` formats of a window with 8 bits for each color. The colors of a figure are those of the screen, so wgpu
# must not convert them as the formats named sRGB do.
function plain_format(formats::Ptr{C.WGPUTextureFormat}, count::Int)
    for i in 1:count
        format = unsafe_load(formats, i)
        (format == BGRA || format == RGBA) && return format
    end
    return C.WGPUTextureFormat_Undefined
end

"Give a surface a new size in pixels."
function resize_screen!(screen::At{Screen}, width::Int, height::Int)
    screen.width == width && screen.height == height && return nothing
    screen.width, screen.height = width, height
    configure!(screen)
    return nothing
end
function configure!(screen::At{Screen})
    min(screen.width, screen.height) > 0 || return nothing
    ## A figure that failed left its frame unfinished, and wgpu ends the program if a surface changes while someone has its texture.
    screen.view == C_NULL || forget_texture!(screen)
    settings = make(C.WGPUSurfaceConfiguration; device = screen.card.device, format = screen.format, usage = DRAW_ON,
        width = screen.width, height = screen.height, alphaMode = C.WGPUCompositeAlphaMode_Auto, presentMode = C.WGPUPresentMode_Fifo)
    given = given!(screen.region, settings)
    C.wgpuSurfaceConfigure(screen.surface, given)
    give_back!(screen.region, given)
    return nothing
end

"""
Whether the screen has a texture for the next frame. macOS gives none while other windows cover this one. This waits until the screen has
shown an earlier frame, so the thread of the windows calls it without the lock of the card. Then `takes_lock` is true, because wgpu
refuses new settings of a surface while another thread draws.
"""
function has_texture!(screen::At{Screen}, takes_lock::Bool = false)
    screen.view == C_NULL || return true
    next = given!(screen.region, zeroed(C.WGPUSurfaceTexture))
    for _ in 1:2
        C.wgpuSurfaceGetCurrentTexture(screen.surface, next)
        given = unsafe_load(next)
        status = given.status
        if status == C.WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal || status == C.WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal
            screen.texture = given.texture
            screen.view = view_level(screen.region, screen.texture, 0)
            break
        end
        given.texture == C_NULL || C.wgpuTextureRelease(given.texture)
        number = reinterpret(UInt32, status)
        (number == UInt32(C.WGPUSurfaceGetCurrentTextureStatus_Timeout) || number == UInt32(C.WGPUSurfaceGetCurrentTextureStatus_Occluded)) && break
        ## The window changed since the last frame.
        takes_lock && lock!(screen.card.lock)
        configure!(screen)
        takes_lock && unlock!(screen.card.lock)
    end
    give_back!(screen.region, next)
    return screen.view != C_NULL
end

# The frame is ready.
function show!(screen::At{Screen})
    (screen.surface == C_NULL || screen.view == C_NULL) && return nothing
    C.wgpuSurfacePresent(screen.surface)
    forget_texture!(screen)
    return nothing
end
function forget_texture!(screen::At{Screen})
    C.wgpuTextureViewRelease(screen.view)
    C.wgpuTextureRelease(screen.texture)
    screen.view, screen.texture = C_NULL, C_NULL
    return nothing
end

function close_screen!(screen::At{Screen})
    screen.view == C_NULL || forget_texture!(screen)
    screen.surface == C_NULL || C.wgpuSurfaceRelease(screen.surface)
    let_go!(screen.region)
    let_go(address(screen))
    return nothing
end

# ## Reading pixels

"""
Copy the pixels of a texture in a rectangle to the address `to`, row by row from the top. A pixel has `bytes` bytes. Returns
whether it worked: `faults` of the card says why not.
"""
function read_pixels!(card::At{Card}, texture::C.WGPUTexture, bytes::Int, left::Int, top::Int, width::Int, height::Int, to::Address)
    region = card.region
    ## wgpu copies rows of a multiple of 256 bytes.
    row = 256cld(bytes * width, 256)
    size = row * height
    given = (given!(region, make(C.WGPUBufferDescriptor; usage = COPY_TARGET | MAP_READ, size)),
        given!(region, make(C.WGPUTexelCopyTextureInfo; texture, origin = C.WGPUOrigin3D(left % UInt32, top % UInt32, 0x00000000), aspect = C.WGPUTextureAspect_All)),
        given!(region, C.WGPUExtent3D(width % UInt32, height % UInt32, 0x00000001)))
    buffer = C.wgpuDeviceCreateBuffer(card.device, given[1])
    target = given!(region, C.WGPUTexelCopyBufferInfo(C.WGPUTexelCopyBufferLayout(UInt64(0), row % UInt32, height % UInt32), buffer))
    encoder = C.wgpuDeviceCreateCommandEncoder(card.device, C_NULL)
    C.wgpuCommandEncoderCopyTextureToBuffer(encoder, given[2], target, given[3])
    read_copy!(card, encoder, buffer, row, bytes * width, height, to)
    foreach(piece -> give_back!(region, piece), given)
    give_back!(region, target)
    return !has_fault(card)
end
"Copy the first `bytes` bytes of a buffer on the graphics card to the address `to`. Returns whether that worked."
function read_buffer!(card::At{Card}, from::C.WGPUBuffer, bytes::Int, to::Address)
    description = given!(card.region, make(C.WGPUBufferDescriptor; usage = COPY_TARGET | MAP_READ, size = bytes))
    buffer = C.wgpuDeviceCreateBuffer(card.device, description)
    encoder = C.wgpuDeviceCreateCommandEncoder(card.device, C_NULL)
    C.wgpuCommandEncoderCopyBufferToBuffer(encoder, from, UInt64(0), buffer, UInt64(0), bytes % UInt64)
    read_copy!(card, encoder, buffer, bytes, bytes, 1, to)
    give_back!(card.region, description)
    return !has_fault(card)
end

# Run the commands in `encoder`, which fill `buffer`, wait for them, and copy `height` rows of `bytes` bytes to the address `to`. In the buffer, a row
# begins every `row` bytes. This gives back the encoder and the buffer.
function read_copy!(card::At{Card}, encoder::C.WGPUCommandEncoder, buffer::C.WGPUBuffer, row::Int, bytes::Int, height::Int, to::Address)
    region, size = card.region, row * height
    mapped = given!(region, zeroed(Cuint))
    commands = given!(region, C.wgpuCommandEncoderFinish(encoder, C_NULL))
    ## wgpu ends the whole process if it gets faulty commands here.
    if !has_fault(card)
        C.wgpuQueueSubmit(card.queue, 1 % Csize_t, commands)
        info = make(C.WGPUBufferMapCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, userdata1 = Ptr{Cvoid}(mapped), callback = @exported(viewer_on_mapped))
        C.wgpuBufferMapAsync(buffer, MAP_READ % UInt64, Csize_t(0), size % Csize_t, info)
        C.wgpuDevicePoll(card.device, 0x00000001, C_NULL)
        if unsafe_load(mapped) == UInt32(C.WGPUMapAsyncStatus_Success)
            from = Address(C.wgpuBufferGetConstMappedRange(buffer, Csize_t(0), size % Csize_t))
            for y in 0:(height - 1)
                copy_bytes!(after(to, y * bytes), after(from, y * row), bytes)
            end
            C.wgpuBufferUnmap(buffer)
        else
            has_fault(card) || fault!(card, t"wgpu could not read what the graphics card made")
        end
    end
    C.wgpuCommandBufferRelease(unsafe_load(commands))
    C.wgpuCommandEncoderRelease(encoder)
    free(buffer)
    give_back!(region, mapped)
    give_back!(region, commands)
    return nothing
end
free(buffer::C.WGPUBuffer) = (C.wgpuBufferDestroy(buffer); C.wgpuBufferRelease(buffer))
