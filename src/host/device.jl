# # The graphics card
#
# The host manages its own memory, as the viewer core does: see `memory.jl` there.
# ## The structs of C
#
# wgpu takes its arguments as C structs with many fields, most of them 0. `make(T; field = value)` makes one
# with the other fields 0.

@generated function zeroed(::Type{T}) where {T}
    T <: Ptr && return :(T(0))
    isprimitivetype(T) && return :(reinterpret(T, $(zero((UInt8, UInt16, UInt32, UInt64)[trailing_zeros(sizeof(T)) + 1]))))
    return Expr(:new, T, (:(zeroed($F)) for F in fieldtypes(T))...)
end

make(::Type{T}; fields...) where {T} = make(T, values(fields))
@generated function make(::Type{T}, fields::NamedTuple{names}) where {T, names}
    unknown = setdiff(names, fieldnames(T))
    isempty(unknown) || return :(error($(string(T, " has no field ", first(unknown)))))
    arguments = map(fieldnames(T), fieldtypes(T)) do name, F
        name in names ? :(c_value($F, fields.$name)) : :(zeroed($F))
    end
    return Expr(:new, T, arguments...)
end
c_value(::Type{T}, value) where {T} = value isa T ? value : as(T, value)

# A text for wgpu.
view_of(text::Letters) = C.WGPUStringView(Ptr{Cchar}(place_of(text)), length(text) % Csize_t)

# The numbers of the C headers that the binding lacks, because the headers make them variables.
const MAP_READ, COPY_SOURCE, COPY_TARGET = 0x0001, 0x0004, 0x0008    # what a buffer is for
const DRAW_ON = 0x0010                         # what a texture is for
const EVERY_COLOR = 0x000f

# ## The card

# A pipeline that draws all plots with this coverage, on screens with this format. `pipeline` is the address of the `Pipeline`.
struct SharedPipeline
    coverage::ViewerCore.Coverage
    format::C.WGPUTextureFormat
    pipeline::Int
end

"""
The graphics card, with the pipelines compiled for it so far. Compiling a pipeline takes a while, so every figure draws with the
same card.
"""
struct Card <: Record
    instance::C.WGPUInstance
    adapter::C.WGPUAdapter
    device::C.WGPUDevice
    queue::C.WGPUQueue
    # The most bytes that a shader can use of a buffer.
    largest_buffer::Int
    # Whether the card can mix the values of a texture of decimal numbers, and what tells a shader to do so.
    mixes_values::Bool
    mixer::C.WGPUSampler
    region::Region
    # The pipelines, by the hash of the command that asked for them, and of the format of the screen.
    pipelines::Index
    # Those that can draw several plots, for a figure that needs one like them.
    shared::Items{SharedPipeline}
    # Guards the card and all that draws with it: the figures and the screens. A thread holds it while it draws or reads a message.
    lock::Lock
    # `fault()` is a C function of the program, or null: see `escape_fault`.
    on_fault::Ptr{Cvoid}
    # What wgpu said about faults since they were last looked at. wgpu can say it while another thread holds the lock above.
    faults_lock::Lock
    faults_region::Region
    faults::Items{UInt8}
end

# wgpu reports faults in the commands through a C function while a command runs.
function report_fault(card::Ptr{Cvoid}, message::C.WGPUStringView)
    card = At{Card}(Address(card))
    faults = card.faults
    lock!(card.faults_lock)
    isempty(faults) || push!(faults, UInt8('\n'))
    count, bytes = length(faults), message.length % Int
    set_length!(faults, count + bytes)
    copy_bytes!(place_of(faults, count + 1), Address(message.data), bytes)
    unlock!(card.faults_lock)
    return nothing
end
has_fault(card::At{Card}) = !isempty(card.faults)
fault!(card::At{Card}, text::Letters) = (lock!(card.faults_lock); text!(card.faults, text); unlock!(card.faults_lock); nothing)

# wgpu answers these requests through a C function, which puts what it gives into `answer`.
struct Answer <: Record
    came::Bool
    handle::Ptr{Cvoid}
end
function receive_answer(handle::Ptr{Cvoid}, answer::Ptr{Cvoid})
    answer = At{Answer}(Address(answer))
    answer.handle = handle
    answer.came = true
    return nothing
end
function wait_for(answer::At{Answer}, card::At{Card})
    while !answer.came
        C.wgpuInstanceProcessEvents(card.instance)
    end
    return answer.handle
end

# ### As C calls them
#
# A compiled function takes only numbers and addresses. C passes the struct `WGPUStringView`, which has two of them, as two arguments,
# and on Windows as its address.
@static if Sys.iswindows()
    viewer_on_fault(device::Ptr{Cvoid}, type::Cuint, message::Ptr{C.WGPUStringView}, card::Ptr{Cvoid}, other::Ptr{Cvoid}) = report_fault(card, unsafe_load(message))
    viewer_on_answer(status::Cuint, handle::Ptr{Cvoid}, message::Ptr{Cvoid}, answer::Ptr{Cvoid}, other::Ptr{Cvoid}) = receive_answer(handle, answer)
    viewer_on_mapped(status::Cuint, message::Ptr{Cvoid}, mapped::Ptr{Cuint}, other::Ptr{Cvoid}) = (unsafe_store!(mapped, status); nothing)
    const CALLED_BY_WGPU = [(viewer_on_fault, (Ptr{Cvoid}, Cuint, Ptr{C.WGPUStringView}, Ptr{Cvoid}, Ptr{Cvoid})),
        (viewer_on_answer, (Cuint, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid})), (viewer_on_mapped, (Cuint, Ptr{Cvoid}, Ptr{Cuint}, Ptr{Cvoid}))]
else
    viewer_on_fault(device::Ptr{Cvoid}, type::Cuint, text::Ptr{Cchar}, count::Csize_t, card::Ptr{Cvoid}, other::Ptr{Cvoid}) = report_fault(card, C.WGPUStringView(text, count))
    viewer_on_answer(status::Cuint, handle::Ptr{Cvoid}, text::Ptr{Cvoid}, count::Csize_t, answer::Ptr{Cvoid}, other::Ptr{Cvoid}) = receive_answer(handle, answer)
    viewer_on_mapped(status::Cuint, text::Ptr{Cvoid}, count::Csize_t, mapped::Ptr{Cuint}, other::Ptr{Cvoid}) = (unsafe_store!(mapped, status); nothing)
    const CALLED_BY_WGPU = [(viewer_on_fault, (Ptr{Cvoid}, Cuint, Ptr{Cchar}, Csize_t, Ptr{Cvoid}, Ptr{Cvoid})),
        (viewer_on_answer, (Cuint, Ptr{Cvoid}, Ptr{Cvoid}, Csize_t, Ptr{Cvoid}, Ptr{Cvoid})), (viewer_on_mapped, (Cuint, Ptr{Cvoid}, Csize_t, Ptr{Cuint}, Ptr{Cvoid}))]
end

# Vulkan, Metal and DirectX 12. OpenGL is for computers that have none of them: wgpu makes Julia crash when it looks for OpenGL
# on a thread where GLMakie uses it.
const MODERN, EVERY_INTERFACE = 0x2d, 0x00

# Find the best graphics card through the `interfaces` of the system. Returns whether there is one.
function find_adapter!(card::At{Card}, interfaces)
    extras = given!(card.region, zeroed(C.WGPUInstanceExtras))
    unsafe_store!(extras.chain, C.WGPUChainedStruct(C_NULL, reinterpret(C.WGPUSType, UInt32(C.WGPUSType_InstanceExtras))))
    unsafe_store!(extras.backends, interfaces)
    card.instance = C.wgpuCreateInstance(given!(card.region, make(C.WGPUInstanceDescriptor; nextInChain = Ptr{C.WGPUChainedStruct}(extras))))
    card.instance == C_NULL && return false
    options = make(C.WGPURequestAdapterOptions; featureLevel = C.WGPUFeatureLevel_Core, powerPreference = C.WGPUPowerPreference_HighPerformance)
    answer = new!(card.region, Answer(false, C_NULL))
    info = make(C.WGPURequestAdapterCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, callback = @exported(viewer_on_answer), userdata1 = Ptr{Cvoid}(address(answer)))
    C.wgpuInstanceRequestAdapter(card.instance, given!(card.region, options), info)
    card.adapter = wait_for(answer, card)
    card.adapter == C_NULL && C.wgpuInstanceRelease(card.instance)
    return card.adapter != C_NULL
end

const PLACE_OF_ARRAY_LIMIT = fieldoffset(C.WGPULimits, Base.fieldindex(C.WGPULimits, :maxStorageBuffersPerShaderStage)) % Address

"Connect to the best graphics card. If there is none, `faults` of the result says why."
function open_card()
    card = At{Card}(take(sizeof(Card)))
    address(card) == 0 && fault()
    store!(address(card.region), Region())
    region = card.region
    store!(address(card), Card(C_NULL, C_NULL, C_NULL, C_NULL, 0, false, C_NULL, load(Region, address(region)), Index(region), Items{SharedPipeline}(region), Lock(), C_NULL, Lock(), Region(), Items{UInt8}(card.faults_region)))
    set_up!(card.lock)
    set_up!(card.faults_lock)
    if !(find_adapter!(card, MODERN) || find_adapter!(card, EVERY_INTERFACE))
        fault!(card, t"wgpu finds no graphics card")
        return card
    end
    ## Without this, a buffer could have only the 128 MB that every graphics card allows.
    limits = given!(region, zeroed(C.WGPULimits))
    C.wgpuAdapterGetLimits(card.adapter, limits)
    allowed = unsafe_load(limits)
    card.largest_buffer = min(allowed.maxStorageBufferBindingSize, allowed.maxBufferSize, UInt64(1) << 40) % Int
    ## A browser allows a shader only 8 arrays for its corners, its pixels or its computation. With the same limit here, a shader that fails in a browser also
    ## fails in the tests of the desktop.
    store!(Address(limits) + PLACE_OF_ARRAY_LIMIT, UInt32(8))
    ## Not every card can do this.
    filters = given!(region, C.WGPUFeatureName_Float32Filterable)
    card.mixes_values = C.wgpuAdapterHasFeature(card.adapter, C.WGPUFeatureName_Float32Filterable) != 0
    faults = make(C.WGPUUncapturedErrorCallbackInfo; callback = @exported(viewer_on_fault), userdata1 = Ptr{Cvoid}(address(card)))
    description = make(C.WGPUDeviceDescriptor; requiredFeatureCount = card.mixes_values ? 1 : 0, requiredFeatures = filters, requiredLimits = limits, uncapturedErrorCallbackInfo = faults)
    answer = new!(region, Answer(false, C_NULL))
    info = make(C.WGPURequestDeviceCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, callback = @exported(viewer_on_answer), userdata1 = Ptr{Cvoid}(address(answer)))
    C.wgpuAdapterRequestDevice(card.adapter, given!(region, description), info)
    card.device = wait_for(answer, card)
    if card.device == C_NULL
        fault!(card, t"The graphics card refuses to work with wgpu")
    else
        card.queue = C.wgpuDeviceGetQueue(card.device)
        mixer = make(C.WGPUSamplerDescriptor; magFilter = C.WGPUFilterMode_Linear, minFilter = C.WGPUFilterMode_Linear, maxAnisotropy = 1)
        card.mixer = C.wgpuDeviceCreateSampler(card.device, given!(region, mixer))
    end
    return card
end
