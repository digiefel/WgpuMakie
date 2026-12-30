# # The host
#
# It runs the commands of the viewer core with wgpu.

# A pipeline, and the layout of the group that it reads.
struct Pipeline <: Record
    handle::Ptr{Cvoid}
    layout::C.WGPUBindGroupLayout
end

"""
An array of the figure for the commands that fill a buffer, which call it by its `number`. It has `count` bytes at the address
`place`. If the bytes are nowhere in the memory, `place` is 0, and the C function `copy(to, owner, from, count)` writes `count` of
them to `to`, from the byte `from` on, counted from 0. Both are whole values of the array. `owner` is whatever `copy` needs.
"""
struct GivenArray
    number::UInt64
    count::Int
    place::Address
    copy::Ptr{Cvoid}
    owner::Ptr{Cvoid}
end

"""
What one figure has on the graphics card. `run!` runs the commands of the viewer core, and what they draw on the screen goes to
`screen`. That can change from one frame to the next, as long as both have the same format.
"""
struct Runner <: Record
    card::At{Card}
    # Where to draw, or 0 while the commands only fill buffers, and the format of all screens of this host.
    screen::At{Screen}
    screen_format::C.WGPUTextureFormat
    region::Region
    # What wgpu reads while a command runs, such as the structs of C. The memory is taken back after each command.
    scratch::Region
    # By their ids: the handles of the buffers and groups, and the addresses of the `Texture`s and `Pipeline`s.
    buffers::Index
    textures::Index
    pipelines::Index
    groups::Index
    # Which copy of each buffer that has two the frame reads, 0 or 1, and for each such buffer the copy with its newest values: see "Two copies".
    turn::Int
    newest::Index
    # Where the `GivenArray`s of the caller are, and how many.
    arrays::Address
    array_count::Int
    words::Words
    # The commands of wgpu so far, and the pass that is open: a sequence of computations, or of drawings.
    encoder::C.WGPUCommandEncoder
    computing::C.WGPUComputePassEncoder
    drawing::C.WGPURenderPassEncoder
end

"Make a host that draws on screens with the format of `screen`."
function open_runner(card::At{Card}, screen::At{Screen})
    host = At{Runner}(take(sizeof(Runner)))
    address(host) == 0 && fault()
    store!(address(host.region), Region())
    region = host.region
    store!(address(host), Runner(card, screen, screen.format, Region(), Region(), Index(region), Index(region), Index(region), Index(region), 0, Index(region), 0, 0, Words(0, 0), C_NULL, C_NULL, C_NULL))
    return host
end
"Let go of everything on the graphics card, and give the memory back."
function close_runner!(host::At{Runner})
    foreach_value(id -> free(C.WGPUBindGroup(id)), host.groups)
    foreach_value(id -> free(C.WGPUBuffer(id)), host.buffers)
    foreach_value(id -> free!(host.region, At{Texture}(id % Address)), host.textures)
    let_go!(host.scratch)
    let_go!(host.region)
    let_go(address(host))
    return nothing
end
@inline function foreach_value(f, index::At{Index})
    for entry in index.entries
        entry.value == 0 || f(entry.value)
    end
    return nothing
end
free(group::C.WGPUBindGroup) = C.wgpuBindGroupRelease(group)

# A command that uses what no command has made is a fault of the core.
known(index::At{Index}, id::UInt32) = (value = find(index, id % UInt64); value == 0 && fault(); value)
buffer(host::At{Runner}, id::UInt32) = C.WGPUBuffer(copy_of(host.buffers, id, host.turn))
texture(host::At{Runner}, id::UInt32) = At{Texture}(known(host.textures, id) % Address)
pipeline(host::At{Runner}, id::UInt32) = At{Pipeline}(known(host.pipelines, id) % Address)
group(host::At{Runner}, id::UInt32) = C.WGPUBindGroup(copy_of(host.groups, id, host.turn))
drop_texture!(host::At{Runner}, id::UInt32) = (old = drop!(host.textures, id % UInt64); old == 0 || free!(host.region, At{Texture}(old % Address)); nothing)
function drop_buffer!(host::At{Runner}, id::UInt32)
    drop!(host.newest, id % UInt64)
    drop_copies!(C.WGPUBuffer, host.buffers, id)
    return nothing
end
drop_group!(host::At{Runner}, id::UInt32) = drop_copies!(C.WGPUBindGroup, host.groups, id)

# ### Two copies of what changes with each frame
#
# The graphics card works on a frame while Julia sends the next one. If Julia wrote the new camera into the buffer that the card still reads, the card
# would finish the first frame before it started the next, although it could place the corners of one while it colors the pixels of the other. So
# each buffer that changes often exists twice, and each group that reads one too. The frames take turns:
#
#                  camera moves    camera moves    camera moves    camera rests
#                  frame 1         frame 2         frame 3         frame 4
#     copy 0       written, read                   written, read ─────────┐
#     copy 1                       written, read                   copied from copy 0, read
#
# A line of a million points took 6.7 ms per frame with one copy and 4.6 with two (M1 Pro). A third copy gained nothing.

second(id::UInt32) = id % UInt64 | UInt64(1) << 32
# What has no second copy is the same in each frame.
function copy_of(index::At{Index}, id::UInt32, turn::Int)
    other = turn == 0 ? 0 : find(index, second(id))
    return other == 0 ? known(index, id) : other
end
function drop_copies!(::Type{T}, index::At{Index}, id::UInt32) where {T}
    for key in (id % UInt64, second(id))
        old = drop!(index, key)
        old == 0 || free(T(old))
    end
    return nothing
end

# What `newest` holds for a buffer: 1 or 2 for the copy 0 or 1, or this if both have the newest values.
const BOTH = 3

# Bring the buffers up to date that the frame before wrote and this one didn't, and give the next frame the other copies.
function take_turn!(host::At{Runner})
    encoder = C.WGPUCommandEncoder(0)
    for entry in host.newest.entries
        (entry.value == 0 || entry.value == BOTH || entry.value == host.turn + 1) && continue
        id = entry.key % UInt32
        encoder == C_NULL && (encoder = C.wgpuDeviceCreateCommandEncoder(host.card.device, C_NULL))
        from, to = C.WGPUBuffer(copy_of(host.buffers, id, 1 - host.turn)), buffer(host, id)
        C.wgpuCommandEncoderCopyBufferToBuffer(encoder, from, UInt64(0), to, UInt64(0), C.wgpuBufferGetSize(from))
        put!(host.newest, entry.key, BOTH)
    end
    encoder == C_NULL || submit!(host, encoder)
    host.turn = 1 - host.turn
    return nothing
end

# Text and structs that wgpu reads while the command runs.
given!(host::At{Runner}, value) = ViewerCore.given!(host.scratch, value)
# An empty list of entries for wgpu, and where its first entry is.
entries_of(::Type{T}, host::At{Runner}) where {T} = new_list!(T, host.scratch)
pointer_to(list::List{T}) where {T} = Ptr{T}(place_of(list, 1))

"""
Run the `count` words of commands from the address `words` on, in their order. Returns whether that worked. If not, `faults` of the
card says why, and the frame that the commands were drawing is lost. They fill buffers from the `arrays` of the host: see `fill_buffer!`.
"""
function run!(host::At{Runner}, words::Address, count::Int)
    host.words.at, host.words.stop = words, after(words, 4count)
    while !ViewerCore.is_done(host.words)
        run_next!(host)
        empty!(host.scratch)
        if has_fault(host.card)
            give_up!(host)
            return false
        end
    end
    ## A list that only fills buffers has nothing that submits them.
    host.array_count == 0 || send_pieces(host)
    return true
end

function run_next!(host::At{Runner})
    words = host.words
    start = words.at
    operation = next!(words, ViewerCore.Operation)
    stop = after(words.at, 4 + 4 * (load(UInt32, words.at) % Int))
    words.at += 4
    if operation == ViewerCore.BUFFER
        make_buffer!(host, id!(host), number!(host), number!(host))
    elseif operation == ViewerCore.WRITE
        id, offset = id!(host), number!(host)
        place, count = ViewerCore.next_bytes!(words)
        write_buffer!(host, id, offset, place, count)
    elseif operation == ViewerCore.FILL
        fill_buffer!(host, id!(host), id!(host), number!(host))
    elseif operation == ViewerCore.CLEAR
        end_pass!(host)
        C.wgpuCommandEncoderClearBuffer(encoder!(host), buffer(host, id!(host)), UInt64(0), C.WGPU_WHOLE_SIZE)
    elseif operation == ViewerCore.COPY
        end_pass!(host)
        C.wgpuCommandEncoderCopyBufferToBuffer(encoder!(host), buffer(host, id!(host)), number!(host) % UInt64, buffer(host, id!(host)), UInt64(0), number!(host) % UInt64)
    elseif operation == ViewerCore.DROP_BUFFER
        drop_buffer!(host, id!(host))
    elseif operation == ViewerCore.TEXTURE
        id, width, height, depth, kind = id!(host), number!(host), number!(host), number!(host), next!(words, ViewerCore.Format)
        samples, usage, levels = number!(host), number!(host) & (0xffff | ViewerCore.ONE_PASS), number!(host)
        drop_texture!(host, id)
        put!(host.textures, id % UInt64, address(open_texture!(host.region, host.card, width, height, format(host, kind); depth, samples, usage, levels)) % Int)
    elseif operation == ViewerCore.DROP_TEXTURE
        drop_texture!(host, id!(host))
    elseif operation == ViewerCore.RENDER_PIPELINE || operation == ViewerCore.COMPUTE_PIPELINE
        make_pipeline!(host, id!(host), operation, stop)
    elseif operation == ViewerCore.GROUP
        make_group!(host, id!(host), id!(host))
    elseif operation == ViewerCore.DROP_GROUP
        drop_group!(host, id!(host))
    elseif operation == ViewerCore.COMPUTE
        end_pass!(host)
        host.computing = C.wgpuCommandEncoderBeginComputePass(encoder!(host), C_NULL)
    elseif operation == ViewerCore.DISPATCH || operation == ViewerCore.DISPATCH_INDIRECT
        C.wgpuComputePassEncoderSetPipeline(host.computing, C.WGPUComputePipeline(pipeline(host, id!(host)).handle))
        C.wgpuComputePassEncoderSetBindGroup(host.computing, 0x00000000, group(host, id!(host)), Csize_t(0), C_NULL)
        if operation == ViewerCore.DISPATCH
            C.wgpuComputePassEncoderDispatchWorkgroups(host.computing, id!(host), id!(host), id!(host))
        else
            C.wgpuComputePassEncoderDispatchWorkgroupsIndirect(host.computing, buffer(host, id!(host)), UInt64(0))
        end
    elseif operation == ViewerCore.RENDER
        start_drawing!(host)
    elseif operation == ViewerCore.VIEWPORT
        C.wgpuRenderPassEncoderSetViewport(host.drawing, decimal!(host), decimal!(host), decimal!(host), decimal!(host), 0.0f0, 1.0f0)
        C.wgpuRenderPassEncoderSetScissorRect(host.drawing, id!(host), id!(host), id!(host), id!(host))
    elseif operation == ViewerCore.START_RUN
        C.wgpuRenderPassEncoderSetVertexBuffer(host.drawing, 0x00000000, buffer(host, id!(host)), number!(host) % UInt64, C.WGPU_WHOLE_SIZE)
    elseif operation == ViewerCore.DRAW
        set_drawing!(host, id!(host), id!(host))
        C.wgpuRenderPassEncoderDraw(host.drawing, id!(host), id!(host), 0x00000000, id!(host))
    elseif operation == ViewerCore.DRAW_INDEXED
        set_drawing!(host, id!(host), id!(host))
        C.wgpuRenderPassEncoderSetIndexBuffer(host.drawing, buffer(host, id!(host)), C.WGPUIndexFormat_Uint32, UInt64(0), C.WGPU_WHOLE_SIZE)
        C.wgpuRenderPassEncoderDrawIndexed(host.drawing, id!(host), id!(host), 0x00000000, Int32(0), 0x00000000)
    elseif operation == ViewerCore.DRAW_INDIRECT
        set_drawing!(host, id!(host), id!(host))
        C.wgpuRenderPassEncoderDrawIndirect(host.drawing, buffer(host, id!(host)), number!(host) % UInt64)
    elseif operation == ViewerCore.DRAW_INDEXED_INDIRECT
        set_drawing!(host, id!(host), id!(host))
        C.wgpuRenderPassEncoderSetIndexBuffer(host.drawing, buffer(host, id!(host)), C.WGPUIndexFormat_Uint32, UInt64(0), C.WGPU_WHOLE_SIZE)
        C.wgpuRenderPassEncoderDrawIndexedIndirect(host.drawing, buffer(host, id!(host)), number!(host) % UInt64)
    elseif operation == ViewerCore.FINISH
        finish!(host)
    end
    words.at = stop
    return nothing
end
id!(host::At{Runner}) = next!(host.words, UInt32)
number!(host::At{Runner}) = next!(host.words, Int)
decimal!(host::At{Runner}) = next!(host.words, Float32)

# ## Buffers and textures

function make_buffer!(host::At{Runner}, id::UInt32, size::Int, usage::Int)
    drop_buffer!(host, id)
    ## The size of a buffer is a multiple of 4. A shader can read the number of values of an array from it.
    changes = usage & (ViewerCore.UNIFORM | ViewerCore.TAKES_TURNS) != 0
    description = given!(host, make(C.WGPUBufferDescriptor; usage = usage & 0xffff | COPY_TARGET | (changes ? COPY_SOURCE : 0), size = 4cld(size, 4)))
    put!(host.buffers, id % UInt64, Int(C.wgpuDeviceCreateBuffer(host.card.device, description)))
    if changes
        put!(host.buffers, second(id), Int(C.wgpuDeviceCreateBuffer(host.card.device, description)))
        put!(host.newest, id % UInt64, BOTH)
    end
    return nothing
end

function write_buffer!(host::At{Runner}, id::UInt32, offset::Int, place::Address, count::Int)
    find(host.newest, id % UInt64) == 0 || put!(host.newest, id % UInt64, host.turn + 1)
    rest = count & 3
    whole = count - rest
    C.wgpuQueueWriteBuffer(host.card.queue, buffer(host, id), offset % UInt64, Ptr{Cvoid}(place), whole % Csize_t)
    ## wgpu writes whole words.
    rest == 0 && return nothing
    last = given!(host, 0x00000000)
    copy_bytes!(Address(last), after(place, whole), rest)
    C.wgpuQueueWriteBuffer(host.card.queue, buffer(host, id), (offset + whole) % UInt64, last, Csize_t(4))
    return nothing
end

# ### The arrays of a figure
#
# Makie has an array in the processor's memory, and a shader reads it from a buffer in the memory of the graphics card. The host
# hands the array to wgpu in pieces, so that no second copy of the whole array waits in the processor's memory:
#
#     Makie's array ──▶ a piece in wgpu ──▶ buffer
#
# The array is then there twice, once for Makie and once for the card. TODO: In some computers, such as a Mac, the processor and
# the card share one memory, and the card could draw from Makie's array itself. But wgpu-native has no function that makes a
# buffer of memory that is already there.

# As many bytes as wgpu gets at a time. A value has up to 64, and 12 is not a power of two.
const PIECE = 3 * 2^18

function fill_buffer!(host::At{Runner}, id::UInt32, number::UInt32, count::Int)
    array, card = find_array(host, number), host.card
    ## The figure can't change between its description and this.
    array.count == count || return fault!(card, t"An array of the figure has another size than its description")
    ## A piece that `copy` writes lies here until wgpu has it.
    spare = array.place == 0 ? piece!(card.region, min(PIECE, count)) : Address(0)
    from = 0
    while from < count
        size = min(PIECE, count - from)
        spare == 0 || copy_piece!(spare, array, from, size)
        write_buffer!(host, id, from, spare == 0 ? after(array.place, from) : spare, size)
        ## wgpu keeps each piece until it submits something.
        size == PIECE && send_pieces(host)
        from += size
    end
    spare == 0 || give_back!(card.region, spare, min(PIECE, count))
    return nothing
end
send_pieces(host::At{Runner}) = C.wgpuQueueSubmit(host.card.queue, Csize_t(0), Ptr{C.WGPUCommandBuffer}(0))

function copy_piece!(to::Address, array::GivenArray, from::Int, count::Int)
    array.copy == C_NULL && fault()
    ccall(array.copy, Cvoid, (Address, Ptr{Cvoid}, Int, Int), to, array.owner, from, count)
    return nothing
end

# The array that the caller gave with this number.
function find_array(host::At{Runner}, number::UInt32)
    for i in 0:(host.array_count - 1)
        array = load(GivenArray, after(host.arrays, i * sizeof(GivenArray)))
        array.number == number && return array
    end
    fault()
end

function format(host::At{Runner}, format::ViewerCore.Format)
    format == ViewerCore.SCREEN_FORMAT && return host.screen_format
    format == ViewerCore.RGBA8 && return C.WGPUTextureFormat_RGBA8Unorm
    format == ViewerCore.DEPTH32 && return C.WGPUTextureFormat_Depth32Float
    format == ViewerCore.R32 && return C.WGPUTextureFormat_R32Float
    format == ViewerCore.R32U && return C.WGPUTextureFormat_R32Uint
    format == ViewerCore.RG32U && return C.WGPUTextureFormat_RG32Uint
    format == ViewerCore.STENCIL8 && return C.WGPUTextureFormat_Stencil8
    format == ViewerCore.R8 && return C.WGPUTextureFormat_R8Unorm
    format == ViewerCore.DEPTH24_STENCIL8 && return C.WGPUTextureFormat_Depth24PlusStencil8
    return C.WGPUTextureFormat_RGBA16Float
end

# ## Pipelines and groups

# Make a pipeline, or take the one that another figure made from the same command, or one that covers this one.
function make_pipeline!(host::At{Runner}, id::UInt32, operation, stop::Address)
    key = mixed(reinterpret(UInt32, operation) % UInt64, reinterpret(UInt32, host.screen_format) % UInt64)
    place = host.words.at
    while place < stop
        key = mixed(key, load(UInt32, place) % UInt64)
        place += 4
    end
    card = host.card
    coverage = operation == ViewerCore.RENDER_PIPELINE ? ViewerCore.Coverage(whole!(host), whole!(host), whole!(host)) : ViewerCore.ONE_PLOT
    needed = operation == ViewerCore.RENDER_PIPELINE ? ViewerCore.Coverage(coverage.class, whole!(host), whole!(host)) : ViewerCore.ONE_PLOT
    at = find(card.pipelines, key)
    if at == 0 && coverage.class != 0
        for shared in card.shared
            shared.format == host.screen_format && ViewerCore.covers(shared.coverage, needed) && (at = shared.pipeline)
        end
    end
    if at == 0
        made = operation == ViewerCore.RENDER_PIPELINE ? make_render_pipeline(host) : make_compute_pipeline(host)
        has_fault(card) && return nothing
        at = address(new!(card.region, made)) % Int
        put!(card.pipelines, key, at)
        coverage.class == 0 || push!(card.shared, SharedPipeline(coverage, host.screen_format, at))
    end
    put!(host.pipelines, id % UInt64, at)
    return nothing
end

# A number of 64 bits, whose lower half comes first.
whole!(host::At{Runner}) = (lower = id!(host); UInt64(id!(host)) << 32 | lower)

# Compile the shader whose text comes next in the commands.
function make_shader(host::At{Runner})
    place, count = ViewerCore.next_bytes!(host.words)
    source = C.WGPUShaderSourceWGSL(C.WGPUChainedStruct(C_NULL, C.WGPUSType_ShaderSourceWGSL), C.WGPUStringView(Ptr{Cchar}(place), count % Csize_t))
    description = make(C.WGPUShaderModuleDescriptor; nextInChain = Ptr{C.WGPUChainedStruct}(given!(host, source)))
    return C.wgpuDeviceCreateShaderModule(host.card.device, given!(host, description))
end

function layout_entry(access::ViewerCore.Access, stages::UInt32, binding::Int)
    buffer(type) = make(C.WGPUBindGroupLayoutEntry; binding, visibility = stages, buffer = make(C.WGPUBufferBindingLayout; type))
    texture(sampleType, multisampled = false) = make(C.WGPUBindGroupLayoutEntry; binding, visibility = stages,
        texture = make(C.WGPUTextureBindingLayout; sampleType, multisampled, viewDimension = C.WGPUTextureViewDimension_2D))
    access == ViewerCore.READS_UNIFORM && return buffer(C.WGPUBufferBindingType_Uniform)
    access == ViewerCore.READS_BUFFER && return buffer(C.WGPUBufferBindingType_ReadOnlyStorage)
    access == ViewerCore.WRITES_BUFFER && return buffer(C.WGPUBufferBindingType_Storage)
    access in (ViewerCore.READS_TEXTURE, ViewerCore.READS_SAMPLES) && return texture(C.WGPUTextureSampleType_UnfilterableFloat, access == ViewerCore.READS_SAMPLES)
    access == ViewerCore.READS_VOLUME && return make(C.WGPUBindGroupLayoutEntry; binding, visibility = stages,
        texture = make(C.WGPUTextureBindingLayout; sampleType = C.WGPUTextureSampleType_Float, viewDimension = C.WGPUTextureViewDimension_3D))
    access == ViewerCore.WRITES_VOLUME && return make(C.WGPUBindGroupLayoutEntry; binding, visibility = stages,
        storageTexture = make(C.WGPUStorageTextureBindingLayout; access = C.WGPUStorageTextureAccess_WriteOnly, format = C.WGPUTextureFormat_R32Float,
            viewDimension = C.WGPUTextureViewDimension_3D))
    access == ViewerCore.MIXES_VALUES && return make(C.WGPUBindGroupLayoutEntry; binding, visibility = stages,
        sampler = make(C.WGPUSamplerBindingLayout; type = C.WGPUSamplerBindingType_Filtering))
    return texture(C.WGPUTextureSampleType_Depth, access == ViewerCore.READS_DEPTH_SAMPLES)
end

# The layout of the group that a pipeline reads, whose bindings come next in the commands, and that of the pipeline, which has this
# group only.
function make_layouts(host::At{Runner})
    entries = entries_of(C.WGPUBindGroupLayoutEntry, host)
    for binding in 0:(number!(host) - 1)
        push!(entries, layout_entry(next!(host.words, ViewerCore.Access), id!(host), binding))
    end
    group = C.wgpuDeviceCreateBindGroupLayout(host.card.device,
        given!(host, make(C.WGPUBindGroupLayoutDescriptor; entryCount = length(entries), entries = pointer_to(entries))))
    pipeline = C.wgpuDeviceCreatePipelineLayout(host.card.device,
        given!(host, make(C.WGPUPipelineLayoutDescriptor; bindGroupLayoutCount = 1, bindGroupLayouts = given!(host, group))))
    return group, pipeline
end

function blend_state(blend::ViewerCore.Blend)
    part(source, target) = C.WGPUBlendComponent(C.WGPUBlendOperation_Add, source, target)
    both = blend == ViewerCore.COVER ? part(C.WGPUBlendFactor_One, C.WGPUBlendFactor_OneMinusSrcAlpha) :
        blend == ViewerCore.ADD ? part(C.WGPUBlendFactor_One, C.WGPUBlendFactor_One) :
        blend == ViewerCore.UNDERLIE ? part(C.WGPUBlendFactor_OneMinusDstAlpha, C.WGPUBlendFactor_One) :
        blend == ViewerCore.EMPTY ? part(C.WGPUBlendFactor_Zero, C.WGPUBlendFactor_Zero) : part(C.WGPUBlendFactor_Zero, C.WGPUBlendFactor_OneMinusSrc)
    over = part(C.WGPUBlendFactor_One, C.WGPUBlendFactor_OneMinusSrcAlpha)
    blend == ViewerCore.LEAVE_ALONE && return C.WGPUBlendState(over, part(C.WGPUBlendFactor_Zero, C.WGPUBlendFactor_Zero))
    blend == ViewerCore.UNDERLIE_ALONE && return C.WGPUBlendState(part(C.WGPUBlendFactor_OneMinusDstAlpha, C.WGPUBlendFactor_One), part(C.WGPUBlendFactor_Zero, C.WGPUBlendFactor_Zero))
    blend == ViewerCore.UNDERLIE_COLORS && return C.WGPUBlendState(part(C.WGPUBlendFactor_OneMinusDstAlpha, C.WGPUBlendFactor_One), part(C.WGPUBlendFactor_Zero, C.WGPUBlendFactor_One))
    blend == ViewerCore.COVER_COLORS && return C.WGPUBlendState(over, part(C.WGPUBlendFactor_Zero, C.WGPUBlendFactor_One))
    return C.WGPUBlendState(both, both)
end

# The highest bit of a counter: see `DepthTest`.
const MARK = 0x80
function make_render_pipeline(host::At{Runner})
    words = host.words
    topology, samples = next!(words, ViewerCore.Topology), number!(host)
    depth = ViewerCore.Depth(next!(words, ViewerCore.Format), next!(words, ViewerCore.DepthTest), next!(words, Bool))
    has_runs = next!(words, Bool)
    colors = entries_of(C.WGPUColorTargetState, host)
    for _ in 1:number!(host)
        kind, blend = next!(words, ViewerCore.Format), next!(words, ViewerCore.Blend)
        push!(colors, make(C.WGPUColorTargetState; format = format(host, kind), writeMask = EVERY_COLOR,
            blend = blend == ViewerCore.REPLACE ? Ptr{C.WGPUBlendState}(0) : given!(host, blend_state(blend))))
    end
    layout, pipeline_layout = make_layouts(host)
    shader = make_shader(host)
    fragment = make(C.WGPUFragmentState; _module = shader, entryPoint = view_of(t"fs"), targetCount = length(colors), targets = pointer_to(colors))
    ## Each pixel compares 0 with its counter.
    is_near = depth.test in (ViewerCore.COUNTS_NEAR, ViewerCore.FRONTS_NEAR)
    counts = is_near || depth.test in (ViewerCore.COUNTS_DOWN, ViewerCore.FRONTS_DOWN)
    marks, reads_mark = depth.test in (ViewerCore.FILLS, ViewerCore.MARKS), depth.test in (ViewerCore.MARKED, ViewerCore.UNMARKED)
    face(is_counted) = make(C.WGPUStencilFaceState; failOp = C.WGPUStencilOperation_Keep, depthFailOp = C.WGPUStencilOperation_Keep,
        compare = counts || marks || depth.test == ViewerCore.NOT_FULL ? C.WGPUCompareFunction_Less : depth.test in (ViewerCore.COUNTED, ViewerCore.MARKED) ? C.WGPUCompareFunction_Equal :
            depth.test == ViewerCore.UNMARKED ? C.WGPUCompareFunction_NotEqual : C.WGPUCompareFunction_Always,
        passOp = is_counted ? C.WGPUStencilOperation_DecrementClamp : marks ? C.WGPUStencilOperation_Replace : C.WGPUStencilOperation_Keep)
    compare = depth.test == ViewerCore.NEARER ? C.WGPUCompareFunction_Less : is_near || depth.test == ViewerCore.AS_NEAR ? C.WGPUCompareFunction_LessEqual : C.WGPUCompareFunction_Always
    depths = make(C.WGPUDepthStencilState; format = format(host, depth.format), depthWriteEnabled = depth.writes ? C.WGPUOptionalBool_True : C.WGPUOptionalBool_False,
        depthCompare = compare, stencilFront = face(counts), stencilBack = face(counts && !(depth.test in (ViewerCore.FRONTS_DOWN, ViewerCore.FRONTS_NEAR))), stencilReadMask = reads_mark ? UInt32(MARK) : UInt32(MARK - 1),
        stencilWriteMask = depth.test == ViewerCore.FILLS ? UInt32(MARK - 1) : depth.test == ViewerCore.MARKS ? UInt32(MARK) : UInt32(MARK - 1))
    ## All corners get the same number, because the next one is 0 bytes further.
    run = given!(host, make(C.WGPUVertexAttribute; format = C.WGPUVertexFormat_Uint32))
    runs = make(C.WGPUVertexBufferLayout; stepMode = C.WGPUVertexStepMode_Instance, attributeCount = 1, attributes = run)
    description = make(C.WGPURenderPipelineDescriptor; layout = pipeline_layout,
        vertex = make(C.WGPUVertexState; _module = shader, entryPoint = view_of(t"vs"), bufferCount = has_runs, buffers = given!(host, runs)),
        primitive = make(C.WGPUPrimitiveState; topology = topology == ViewerCore.STRIP ? C.WGPUPrimitiveTopology_TriangleStrip : C.WGPUPrimitiveTopology_TriangleList,
            frontFace = C.WGPUFrontFace_CCW, cullMode = C.WGPUCullMode_None),
        depthStencil = depth.format == ViewerCore.SCREEN_FORMAT ? Ptr{C.WGPUDepthStencilState}(0) : given!(host, depths),
        multisample = make(C.WGPUMultisampleState; count = samples, mask = typemax(UInt32)),
        fragment = isempty(colors) ? Ptr{C.WGPUFragmentState}(0) : given!(host, fragment))
    ## A faulty shader says so once, and not again for its pipeline.
    handle = has_fault(host.card) ? C_NULL : Ptr{Cvoid}(C.wgpuDeviceCreateRenderPipeline(host.card.device, given!(host, description)))
    C.wgpuShaderModuleRelease(shader)
    C.wgpuPipelineLayoutRelease(pipeline_layout)
    return Pipeline(handle, layout)
end

function make_compute_pipeline(host::At{Runner})
    layout, pipeline_layout = make_layouts(host)
    shader = make_shader(host)
    description = make(C.WGPUComputePipelineDescriptor; layout = pipeline_layout, compute = make(C.WGPUComputeState; _module = shader, entryPoint = view_of(t"main")))
    handle = has_fault(host.card) ? C_NULL : Ptr{Cvoid}(C.wgpuDeviceCreateComputePipeline(host.card.device, given!(host, description)))
    C.wgpuShaderModuleRelease(shader)
    C.wgpuPipelineLayoutRelease(pipeline_layout)
    return Pipeline(handle, layout)
end

function make_group!(host::At{Runner}, id::UInt32, pipeline_id::UInt32)
    drop_group!(host, id)
    resources = host.words.at
    has_copies = add_group!(host, id % UInt64, pipeline_id, 0)
    host.words.at = resources
    has_copies && add_group!(host, second(id), pipeline_id, 1)
    return nothing
end
# Make the group that the frames of this turn read. Returns whether it has a buffer with two copies.
function add_group!(host::At{Runner}, key::UInt64, pipeline_id::UInt32, turn::Int)
    entries, has_copies = entries_of(C.WGPUBindGroupEntry, host), false
    for binding in 0:(number!(host) - 1)
        kind, resource, level = number!(host), id!(host), number!(host)
        has_copies |= kind == 0 && find(host.newest, resource % UInt64) != 0
        push!(entries, kind == 2 ? make(C.WGPUBindGroupEntry; binding, sampler = host.card.mixer) :
            kind == 1 ? make(C.WGPUBindGroupEntry; binding, textureView = texture(host, resource).views[level + 1]) :
            make(C.WGPUBindGroupEntry; binding, buffer = C.WGPUBuffer(copy_of(host.buffers, resource, turn)), size = C.WGPU_WHOLE_SIZE))
    end
    description = make(C.WGPUBindGroupDescriptor; layout = pipeline(host, pipeline_id).layout, entryCount = length(entries), entries = pointer_to(entries))
    put!(host.groups, key, Int(C.wgpuDeviceCreateBindGroup(host.card.device, given!(host, description))))
    return has_copies
end

# ## Passes

function encoder!(host::At{Runner})
    host.encoder == C_NULL && (host.encoder = C.wgpuDeviceCreateCommandEncoder(host.card.device, C_NULL))
    return host.encoder
end

function end_pass!(host::At{Runner})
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
    return nothing
end

function target_view(host::At{Runner}, id::UInt32)
    id == ViewerCore.NOTHING && return C.WGPUTextureView(0)
    id == ViewerCore.SCREEN || return texture(host, id).views[1]
    address(host.screen) != 0 && has_texture!(host.screen) || fault!(host.card, t"The window gives no texture to draw on")
    return host.screen.view
end

function start_drawing!(host::At{Runner})
    words = host.words
    depth, clears, far, is_shown = id!(host), next!(words, Bool), decimal!(host), next!(words, Bool)
    end_pass!(host)
    colors = entries_of(C.WGPURenderPassColorAttachment, host)
    for _ in 1:number!(host)
        view, is_cleared = target_view(host, id!(host)), next!(words, Bool)
        clearValue = C.WGPUColor(Float64(decimal!(host)), Float64(decimal!(host)), Float64(decimal!(host)), Float64(decimal!(host)))
        push!(colors, make(C.WGPURenderPassColorAttachment; view, depthSlice = C.WGPU_DEPTH_SLICE_UNDEFINED,
            loadOp = is_cleared ? C.WGPULoadOp_Clear : C.WGPULoadOp_Load, storeOp = is_shown ? C.WGPUStoreOp_Discard : C.WGPUStoreOp_Store, clearValue,
            resolveTarget = target_view(host, is_shown ? ViewerCore.SCREEN % UInt32 : ViewerCore.NOTHING % UInt32)))
    end
    started = clears ? C.WGPULoadOp_Clear : C.WGPULoadOp_Load
    format = depth == ViewerCore.NOTHING ? C.WGPUTextureFormat_Undefined : texture(host, depth).format
    depths = format == C.WGPUTextureFormat_Depth24PlusStencil8 ?
        make(C.WGPURenderPassDepthStencilAttachment; view = target_view(host, depth), depthLoadOp = C.WGPULoadOp_Clear, depthStoreOp = C.WGPUStoreOp_Discard, depthClearValue = 1.0f0,
            stencilLoadOp = C.WGPULoadOp_Clear, stencilStoreOp = C.WGPUStoreOp_Discard, stencilClearValue = unsafe_trunc(UInt32, far)) :
        format == C.WGPUTextureFormat_Stencil8 ?
        make(C.WGPURenderPassDepthStencilAttachment; view = target_view(host, depth), stencilLoadOp = started, stencilStoreOp = C.WGPUStoreOp_Store, stencilClearValue = unsafe_trunc(UInt32, far)) :
        make(C.WGPURenderPassDepthStencilAttachment; view = target_view(host, depth), depthLoadOp = started,
            depthStoreOp = depth != ViewerCore.NOTHING && C.wgpuTextureGetUsage(texture(host, depth).handle) & ViewerCore.ONE_PASS != 0 ? C.WGPUStoreOp_Discard : C.WGPUStoreOp_Store, depthClearValue = far)
    description = make(C.WGPURenderPassDescriptor; colorAttachmentCount = length(colors), colorAttachments = pointer_to(colors),
        depthStencilAttachment = depth == ViewerCore.NOTHING ? Ptr{C.WGPURenderPassDepthStencilAttachment}(0) : given!(host, depths))
    has_fault(host.card) || (host.drawing = C.wgpuCommandEncoderBeginRenderPass(encoder!(host), given!(host, description)))
    has_fault(host.card) || C.wgpuRenderPassEncoderSetStencilReference(host.drawing, UInt32(MARK))
    return nothing
end

# Drop the frame that was being drawn when a command failed.
function give_up!(host::At{Runner})
    end_pass!(host)
    host.encoder == C_NULL || C.wgpuCommandEncoderRelease(host.encoder)
    host.encoder = C_NULL
    return nothing
end

function set_drawing!(host::At{Runner}, pipeline_id::UInt32, group_id::UInt32)
    C.wgpuRenderPassEncoderSetPipeline(host.drawing, C.WGPURenderPipeline(pipeline(host, pipeline_id).handle))
    C.wgpuRenderPassEncoderSetBindGroup(host.drawing, 0x00000000, group(host, group_id), Csize_t(0), C_NULL)
    return nothing
end

function finish!(host::At{Runner})
    end_pass!(host)
    encoder = encoder!(host)
    host.encoder = C_NULL
    take_turn!(host)
    submit!(host, encoder)
    (has_fault(host.card) || address(host.screen) == 0) || show!(host.screen)
    return nothing
end

# Hand the commands of wgpu to the graphics card.
function submit!(host::At{Runner}, encoder::C.WGPUCommandEncoder)
    commands = given!(host, C.wgpuCommandEncoderFinish(encoder, C_NULL))
    C.wgpuCommandEncoderRelease(encoder)
    ## wgpu ends the whole process if it gets faulty commands here.
    has_fault(host.card) || C.wgpuQueueSubmit(host.card.queue, 1 % Csize_t, commands)
    C.wgpuCommandBufferRelease(unsafe_load(commands))
    return nothing
end
