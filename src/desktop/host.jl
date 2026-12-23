# The host runs the commands of the viewer core.

struct Texture
    handle::C.WGPUTexture
    views::Vector{C.WGPUTextureView}    # one of each level
end
struct Pipeline
    handle::Ptr{Cvoid}
    layout::C.WGPUBindGroupLayout
end

"""
    Host(device, screen)

What one figure has on the graphics card. `run!(host, commands)` runs the commands of the viewer core, and what
they draw on the screen goes to `screen`: a [`Picture`](@ref), or a [`Surface`](@ref) of a window.
"""
mutable struct Host{S}
    const device::Device
    const screen::S
    const buffers::Dict{UInt32, C.WGPUBuffer}
    const textures::Dict{UInt32, Texture}
    const pipelines::Dict{UInt32, Pipeline}
    const groups::Dict{UInt32, C.WGPUBindGroup}
    # The arrays that `FILL` commands read, by their numbers.
    const arrays::Dict{UInt32, Vector{UInt8}}
    # The commands of wgpu so far, and the pass that is open: a sequence of computations, or of drawings.
    encoder::C.WGPUCommandEncoder
    computing::C.WGPUComputePassEncoder
    drawing::C.WGPURenderPassEncoder
    open::Bool
end
function Host(device::Device, screen)
    host = Host(device, screen, Dict{UInt32, C.WGPUBuffer}(), Dict{UInt32, Texture}(), Dict{UInt32, Pipeline}(), Dict{UInt32, C.WGPUBindGroup}(),
        Dict{UInt32, Vector{UInt8}}(), C.WGPUCommandEncoder(0), C.WGPUComputePassEncoder(0), C.WGPURenderPassEncoder(0), true)
    return finalizer(close, host)
end

# Let go of everything on the graphics card.
function Base.close(host::Host)
    host.open || return
    host.open = false
    foreach(free, values(host.groups))
    foreach(free, values(host.buffers))
    foreach(free, values(host.textures))
    foreach(empty!, (host.groups, host.buffers, host.textures, host.pipelines, host.arrays))
    close(host.screen)
    return
end
free(buffer::C.WGPUBuffer) = (C.wgpuBufferDestroy(buffer); C.wgpuBufferRelease(buffer))
free(texture::Texture) = (foreach(C.wgpuTextureViewRelease, texture.views); C.wgpuTextureDestroy(texture.handle); C.wgpuTextureRelease(texture.handle))
free(group::C.WGPUBindGroup) = C.wgpuBindGroupRelease(group)

# Put a new thing in place of the one that had its id.
function replace!(things::Dict{UInt32}, id, thing)
    haskey(things, id) && free(things[id])
    things[id] = thing
    return
end
drop!(things::Dict{UInt32}, id) = haskey(things, id) && free(pop!(things, id))

"Run `commands` in their order. A fault in them throws an error, and the picture that they were drawing is lost."
function run!(host::Host, commands::ViewerCore.Commands)
    words = ViewerCore.Words(commands)
    try
        while !isempty(words)
            start = words.at
            operation = ViewerCore.next!(words, ViewerCore.Operation)
            after = start + 8 + 4ViewerCore.next!(words, Int)
            run!(host, words, operation, view(commands.bytes, start:(after - 1)))
            words.at = after
        end
        check_faults()
    catch
        give_up!(host)
        rethrow()
    end
    return
end

function run!(host::Host, words, operation::ViewerCore.Operation, command)
    number() = ViewerCore.next!(words, Int)
    id() = ViewerCore.next!(words, UInt32)
    if operation == ViewerCore.BUFFER
        make_buffer!(host, id(), number(), number())
    elseif operation == ViewerCore.WRITE
        buffer, offset, bytes = id(), number(), ViewerCore.next!(words, Vector{UInt8})
        write_buffer(host, buffer, offset, bytes)
    elseif operation == ViewerCore.FILL
        buffer, offset, source, first, count = id(), number(), id(), number(), number()
        write_buffer(host, buffer, offset, view(host.arrays[source], (first + 1):(first + count)))
    elseif operation == ViewerCore.DROP_BUFFER
        drop!(host.buffers, id())
    elseif operation == ViewerCore.TEXTURE
        make_texture!(host, id(), number(), number(), ViewerCore.next!(words, ViewerCore.Format), number(), number(), number())
    elseif operation == ViewerCore.DROP_TEXTURE
        drop!(host.textures, id())
    elseif operation == ViewerCore.RENDER_PIPELINE
        make_pipeline!(host, id(), make_render_pipeline, words, view(command, 13:length(command)))
    elseif operation == ViewerCore.COMPUTE_PIPELINE
        make_pipeline!(host, id(), make_compute_pipeline, words, view(command, 13:length(command)))
    elseif operation == ViewerCore.GROUP
        make_group!(host, id(), id(), ViewerCore.next!(words, Vector{NTuple{3, UInt32}}))
    elseif operation == ViewerCore.DROP_GROUP
        drop!(host.groups, id())
    elseif operation == ViewerCore.COMPUTE
        end_pass!(host)
        host.computing = C.wgpuCommandEncoderBeginComputePass(encoder!(host), C_NULL)
    elseif operation == ViewerCore.DISPATCH
        C.wgpuComputePassEncoderSetPipeline(host.computing, C.WGPUComputePipeline(host.pipelines[id()].handle))
        C.wgpuComputePassEncoderSetBindGroup(host.computing, 0, host.groups[id()], 0, C_NULL)
        C.wgpuComputePassEncoderDispatchWorkgroups(host.computing, id(), id(), id())
    elseif operation == ViewerCore.RENDER
        depth, clears, far = id(), ViewerCore.next!(words, Bool), ViewerCore.next!(words, Float32)
        attachments = [ViewerCore.Attachment(id(), id(), ViewerCore.next!(words, Bool), ViewerCore.next!(words, NTuple{4, Float32})) for _ in 1:number()]
        start_drawing!(host, attachments, depth, clears, far)
    elseif operation == ViewerCore.VIEWPORT
        C.wgpuRenderPassEncoderSetViewport(host.drawing, ViewerCore.next!(words, NTuple{4, Float32})..., 0.0f0, 1.0f0)
        C.wgpuRenderPassEncoderSetScissorRect(host.drawing, ViewerCore.next!(words, NTuple{4, UInt32})...)
    elseif operation == ViewerCore.DRAW
        set_drawing!(host, id(), id())
        C.wgpuRenderPassEncoderDraw(host.drawing, id(), id(), 0, 0)
    elseif operation == ViewerCore.DRAW_INDEXED
        set_drawing!(host, id(), id())
        C.wgpuRenderPassEncoderSetIndexBuffer(host.drawing, host.buffers[id()], C.WGPUIndexFormat_Uint32, 0, C.WGPU_WHOLE_SIZE)
        C.wgpuRenderPassEncoderDrawIndexed(host.drawing, id(), id(), 0, 0, 0)
    elseif operation == ViewerCore.FINISH
        finish!(host)
    end
    return
end

# ## Buffers and textures

function make_buffer!(host, id, size, usage)
    ## The size of a buffer is a multiple of 4. A shader can read the number of values of an array from it.
    description = make(C.WGPUBufferDescriptor; usage = usage | COPY_TARGET, size = 4cld(size, 4))
    return replace!(host.buffers, id, C.wgpuDeviceCreateBuffer(host.device.handle, Ref(description)))
end

function write_buffer(host, id, offset, bytes)
    count = length(bytes)
    rest = count % 4
    GC.@preserve bytes C.wgpuQueueWriteBuffer(host.device.queue, host.buffers[id], offset, pointer(bytes), count - rest)
    ## wgpu writes whole words.
    rest == 0 && return
    last = Ref(ntuple(k -> k <= rest ? bytes[count - rest + k] : 0x00, Val(4)))
    C.wgpuQueueWriteBuffer(host.device.queue, host.buffers[id], offset + count - rest, last, 4)
    return
end

function format(host::Host, format::ViewerCore.Format)
    format == ViewerCore.SCREEN_FORMAT && return Desktop.format(host.screen)
    format == ViewerCore.RGBA8 && return C.WGPUTextureFormat_RGBA8Unorm
    format == ViewerCore.DEPTH32 && return C.WGPUTextureFormat_Depth32Float
    format == ViewerCore.R32 && return C.WGPUTextureFormat_R32Float
    format == ViewerCore.R32U && return C.WGPUTextureFormat_R32Uint
    format == ViewerCore.RG32U && return C.WGPUTextureFormat_RG32Uint
    format == ViewerCore.RGBA16 && return C.WGPUTextureFormat_RGBA16Float
    return C.WGPUTextureFormat_R8Unorm
end

make_texture!(host, id, width, height, kind, samples, usage, levels) =
    replace!(host.textures, id, Texture(host.device, width, height, format(host, kind); samples, usage, levels))

function Texture(device::Device, width, height, format; samples = 1, usage = ViewerCore.ATTACHMENT, levels = 1)
    description = make(C.WGPUTextureDescriptor; usage, dimension = C.WGPUTextureDimension_2D, size = C.WGPUExtent3D(width, height, 1),
        format, mipLevelCount = levels, sampleCount = samples)
    handle = C.wgpuDeviceCreateTexture(device.handle, Ref(description))
    return Texture(handle, [view_level(handle, level) for level in 0:(levels - 1)])
end
function view_level(texture, level)
    description = make(C.WGPUTextureViewDescriptor; dimension = C.WGPUTextureViewDimension_2D, baseMipLevel = level, mipLevelCount = 1, arrayLayerCount = 1,
        aspect = C.WGPUTextureAspect_All)
    return C.wgpuTextureCreateView(texture, Ref(description))
end

# ## Pipelines and groups

# Make a pipeline, or take the one that another figure made from the same command.
function make_pipeline!(host, id, make, words, command)
    key = hash(command, hash(format(host.screen), hash(make)))
    host.pipelines[id] = get!(() -> make(host, words), host.device.pipelines, key)
    return
end

function with_shader(f, host, code)
    GC.@preserve code begin
        source = Ref(C.WGPUShaderSourceWGSL(C.WGPUChainedStruct(C_NULL, C.WGPUSType_ShaderSourceWGSL), view_of(code)))
        GC.@preserve source begin
            description = make(C.WGPUShaderModuleDescriptor; nextInChain = Ptr{C.WGPUChainedStruct}(Base.unsafe_convert(Ptr{C.WGPUShaderSourceWGSL}, source)))
            shader = C.wgpuDeviceCreateShaderModule(host.device.handle, Ref(description))
        end
    end
    check_faults()
    try
        return f(shader)
    finally
        C.wgpuShaderModuleRelease(shader)
    end
end

function layout_entry(binding::ViewerCore.Binding, place)
    access = binding.access
    buffer(type) = (; buffer = make(C.WGPUBufferBindingLayout; type))
    texture(sampleType, multisampled) = (; texture = make(C.WGPUTextureBindingLayout; sampleType, multisampled, viewDimension = C.WGPUTextureViewDimension_2D))
    reads = access == ViewerCore.READS_UNIFORM ? buffer(C.WGPUBufferBindingType_Uniform) :
        access == ViewerCore.READS_BUFFER ? buffer(C.WGPUBufferBindingType_ReadOnlyStorage) :
        access == ViewerCore.WRITES_BUFFER ? buffer(C.WGPUBufferBindingType_Storage) :
        access == ViewerCore.READS_TEXTURE ? texture(C.WGPUTextureSampleType_UnfilterableFloat, false) :
        access == ViewerCore.READS_SAMPLES ? texture(C.WGPUTextureSampleType_UnfilterableFloat, true) :
        texture(C.WGPUTextureSampleType_Depth, access == ViewerCore.READS_DEPTH_SAMPLES)
    return make(C.WGPUBindGroupLayoutEntry; binding = place - 1, visibility = binding.stages, reads...)
end

# The layout of the group that a pipeline reads, and that of the pipeline, which has this group only.
function make_layouts(host, bindings)
    entries = [layout_entry(binding, place) for (place, binding) in enumerate(bindings)]
    group = GC.@preserve entries C.wgpuDeviceCreateBindGroupLayout(host.device.handle,
        Ref(make(C.WGPUBindGroupLayoutDescriptor; entryCount = length(entries), entries = pointer(entries))))
    groups = [group]
    pipeline = GC.@preserve groups C.wgpuDeviceCreatePipelineLayout(host.device.handle,
        Ref(make(C.WGPUPipelineLayoutDescriptor; bindGroupLayoutCount = 1, bindGroupLayouts = pointer(groups))))
    return group, pipeline
end

function blend_state(blend::ViewerCore.Blend)
    part(source, target) = C.WGPUBlendComponent(C.WGPUBlendOperation_Add, source, target)
    blend == ViewerCore.COVER && return (both = part(C.WGPUBlendFactor_One, C.WGPUBlendFactor_OneMinusSrcAlpha); C.WGPUBlendState(both, both))
    blend == ViewerCore.ADD && return (both = part(C.WGPUBlendFactor_One, C.WGPUBlendFactor_One); C.WGPUBlendState(both, both))
    both = part(C.WGPUBlendFactor_Zero, C.WGPUBlendFactor_OneMinusSrc)
    return C.WGPUBlendState(both, both)
end

function make_render_pipeline(host, words)
    topology, samples = ViewerCore.next!(words, ViewerCore.Topology), ViewerCore.next!(words, Int)
    depth = ViewerCore.Depth(ViewerCore.next!(words, ViewerCore.Format), ViewerCore.next!(words, ViewerCore.DepthTest), ViewerCore.next!(words, Bool))
    targets = ViewerCore.next!(words, Vector{ViewerCore.Target})
    layout, pipeline_layout = make_layouts(host, ViewerCore.next!(words, Vector{ViewerCore.Binding}))
    code = ViewerCore.next!(words, Vector{UInt8})
    blends = [blend_state(target.blend) for target in targets]
    vs, fs = "vs", "fs"
    handle = with_shader(host, code) do shader
        GC.@preserve blends vs fs begin
            colors = [make(C.WGPUColorTargetState; format = format(host, target.format), writeMask = EVERY_COLOR,
                          blend = target.blend == ViewerCore.REPLACE ? Ptr{C.WGPUBlendState}(0) : pointer(blends, k)) for (k, target) in enumerate(targets)]
            GC.@preserve colors begin
                fragment = Ref(make(C.WGPUFragmentState; _module = shader, entryPoint = view_of(fs), targetCount = length(colors), targets = pointer(colors)))
                face = make(C.WGPUStencilFaceState; compare = C.WGPUCompareFunction_Always, failOp = C.WGPUStencilOperation_Keep,
                    depthFailOp = C.WGPUStencilOperation_Keep, passOp = C.WGPUStencilOperation_Keep)
                compare = depth.test == ViewerCore.ALWAYS ? C.WGPUCompareFunction_Always : depth.test == ViewerCore.NEARER ? C.WGPUCompareFunction_Less : C.WGPUCompareFunction_LessEqual
                depths = Ref(make(C.WGPUDepthStencilState; format = format(host, depth.format), depthWriteEnabled = depth.writes ? C.WGPUOptionalBool_True : C.WGPUOptionalBool_False,
                    depthCompare = compare, stencilFront = face, stencilBack = face))
                GC.@preserve fragment depths begin
                    description = make(C.WGPURenderPipelineDescriptor; layout = pipeline_layout,
                        vertex = make(C.WGPUVertexState; _module = shader, entryPoint = view_of(vs)),
                        primitive = make(C.WGPUPrimitiveState; topology = topology == ViewerCore.STRIP ? C.WGPUPrimitiveTopology_TriangleStrip : C.WGPUPrimitiveTopology_TriangleList,
                            frontFace = C.WGPUFrontFace_CCW, cullMode = C.WGPUCullMode_None),
                        depthStencil = depth.format == ViewerCore.SCREEN_FORMAT ? Ptr{C.WGPUDepthStencilState}(0) : Base.unsafe_convert(Ptr{C.WGPUDepthStencilState}, depths),
                        multisample = make(C.WGPUMultisampleState; count = samples, mask = typemax(UInt32)),
                        fragment = isempty(targets) ? Ptr{C.WGPUFragmentState}(0) : Base.unsafe_convert(Ptr{C.WGPUFragmentState}, fragment))
                    C.wgpuDeviceCreateRenderPipeline(host.device.handle, Ref(description))
                end
            end
        end
    end
    C.wgpuPipelineLayoutRelease(pipeline_layout)
    check_faults()
    return Pipeline(handle, layout)
end

function make_compute_pipeline(host, words)
    layout, pipeline_layout = make_layouts(host, ViewerCore.next!(words, Vector{ViewerCore.Binding}))
    code, main = ViewerCore.next!(words, Vector{UInt8}), "main"
    handle = with_shader(host, code) do shader
        GC.@preserve main C.wgpuDeviceCreateComputePipeline(host.device.handle,
            Ref(make(C.WGPUComputePipelineDescriptor; layout = pipeline_layout, compute = make(C.WGPUComputeState; _module = shader, entryPoint = view_of(main)))))
    end
    C.wgpuPipelineLayoutRelease(pipeline_layout)
    check_faults()
    return Pipeline(handle, layout)
end

function make_group!(host, id, pipeline, resources)
    entries = [resource_entry(host, place, resource...) for (place, resource) in enumerate(resources)]
    GC.@preserve entries begin
        description = make(C.WGPUBindGroupDescriptor; layout = host.pipelines[pipeline].layout, entryCount = length(entries), entries = pointer(entries))
        replace!(host.groups, id, C.wgpuDeviceCreateBindGroup(host.device.handle, Ref(description)))
    end
    return
end
resource_entry(host, place, is_texture, id, level) = is_texture == 0 ?
    make(C.WGPUBindGroupEntry; binding = place - 1, buffer = host.buffers[id], size = C.WGPU_WHOLE_SIZE) :
    make(C.WGPUBindGroupEntry; binding = place - 1, textureView = host.textures[id].views[level + 1])

# ## Passes

function encoder!(host)
    host.encoder == C_NULL && (host.encoder = C.wgpuDeviceCreateCommandEncoder(host.device.handle, C_NULL))
    return host.encoder
end

function end_pass!(host)
    if host.computing != C_NULL
        C.wgpuComputePassEncoderEnd(host.computing)
        C.wgpuComputePassEncoderRelease(host.computing)
        host.computing = C_NULL
    end
    if host.drawing != C_NULL
        C.wgpuRenderPassEncoderEnd(host.drawing)
        C.wgpuRenderPassEncoderRelease(host.drawing)
        host.drawing = C_NULL
    end
    return
end

target_view(host::Host, texture) = texture == ViewerCore.NOTHING ? C.WGPUTextureView(0) : texture == ViewerCore.SCREEN ? view!(host.screen) : first(host.textures[texture].views)

function start_drawing!(host, attachments, depth, clears, far)
    end_pass!(host)
    colors = [make(C.WGPURenderPassColorAttachment; view = target_view(host, a.texture), depthSlice = C.WGPU_DEPTH_SLICE_UNDEFINED, resolveTarget = target_view(host, a.resolved),
                  loadOp = a.clears ? C.WGPULoadOp_Clear : C.WGPULoadOp_Load, storeOp = C.WGPUStoreOp_Store, clearValue = C.WGPUColor(a.clear...)) for a in attachments]
    depths = Ref(make(C.WGPURenderPassDepthStencilAttachment; view = target_view(host, depth), depthLoadOp = clears ? C.WGPULoadOp_Clear : C.WGPULoadOp_Load,
        depthStoreOp = C.WGPUStoreOp_Store, depthClearValue = far))
    GC.@preserve colors depths begin
        description = make(C.WGPURenderPassDescriptor; colorAttachmentCount = length(colors), colorAttachments = pointer(colors),
            depthStencilAttachment = depth == ViewerCore.NOTHING ? Ptr{C.WGPURenderPassDepthStencilAttachment}(0) : Base.unsafe_convert(Ptr{C.WGPURenderPassDepthStencilAttachment}, depths))
        host.drawing = C.wgpuCommandEncoderBeginRenderPass(encoder!(host), Ref(description))
    end
    return
end

# Drop the picture that was being drawn when a command failed.
function give_up!(host)
    end_pass!(host)
    host.encoder == C_NULL || C.wgpuCommandEncoderRelease(host.encoder)
    host.encoder = C_NULL
    @lock FAULTS_LOCK empty!(FAULTS)
    return
end

function set_drawing!(host, pipeline, group)
    C.wgpuRenderPassEncoderSetPipeline(host.drawing, C.WGPURenderPipeline(host.pipelines[pipeline].handle))
    C.wgpuRenderPassEncoderSetBindGroup(host.drawing, 0, host.groups[group], 0, C_NULL)
    return
end

function finish!(host)
    end_pass!(host)
    commands = Ref(C.wgpuCommandEncoderFinish(encoder!(host), C_NULL))
    C.wgpuCommandEncoderRelease(host.encoder)
    host.encoder = C_NULL
    try
        ## wgpu ends the whole process if it gets faulty commands here.
        check_faults()
        C.wgpuQueueSubmit(host.device.queue, 1, commands)
    finally
        C.wgpuCommandBufferRelease(commands[])
    end
    show!(host.screen)
    return
end
