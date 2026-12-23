# # The graphics card
#
# The device, the screens and the host manage their own memory, as the viewer core does: see `memory.jl` there. So together with
# the core they become a library for programs without Julia: see `library.jl`. `session.jl` has the types for a Julia session.
using ..ViewerCore: Record, At, Address, Region, Items, List, Index, address, load, store!, after, take, let_go, fault, as, piece!, new!,
    new_list!, set_length!, place_of, copy_bytes!, find, put!, drop!, let_go!, mixed, next!, text!, @t_str, Letters, Words
import ..ViewerCore: given!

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

# A text for wgpu, which lies in `region`.
function view_of(region::At{Region}, text::Letters{N}) where {N}
    return C.WGPUStringView(Ptr{Cchar}(given!(region, text)), N % Csize_t)
end

# The numbers of the C headers that the binding lacks, because the headers make them variables.
const MAP_READ, MAP_WRITE, COPY_TARGET = 0x0001, 0x0002, 0x0008    # what a buffer is for
const DRAW_ON = 0x0010                         # what a texture is for
const EVERY_COLOR = 0x000f

# ## The card

"""
The graphics card, with the pipelines compiled for it so far. Compiling a pipeline takes a while, so every figure draws with the
same card. Only one thread at a time may use it, and all that draws with it.
"""
struct Card <: Record
    instance::C.WGPUInstance
    adapter::C.WGPUAdapter
    device::C.WGPUDevice
    queue::C.WGPUQueue
    # Whether the host can write into a buffer that shaders read: see `can_write_buffers`.
    writes_buffers::Bool
    region::Region
    # The pipelines, by the hash of the command that asked for them, and of the format of the screen.
    pipelines::Index
    # What wgpu said about faults since they were last looked at.
    faults::Items{UInt8}
end

# wgpu reports faults in the commands through a C function while a command runs.
function report_fault(_, _, message::C.WGPUStringView, card::Ptr{Cvoid}, _)::Cvoid
    faults = At{Card}(Address(card)).faults
    isempty(faults) || push!(faults, UInt8('\n'))
    count, bytes = length(faults), message.length % Int
    set_length!(faults, count + bytes)
    copy_bytes!(place_of(faults, count + 1), Address(message.data), bytes)
    return
end
has_fault(card::At{Card}) = !isempty(card.faults)
fault!(card::At{Card}, text::Letters) = text!(card.faults, text)

# wgpu answers these requests through a C function, which puts what it gives into `answer`.
struct Answer <: Record
    came::Bool
    handle::Ptr{Cvoid}
end
function receive_answer(_, handle::Ptr{Cvoid}, _, answer::Ptr{Cvoid}, _)::Cvoid
    answer = At{Answer}(Address(answer))
    answer.handle = handle
    answer.came = true
    return
end
function wait_for(answer::At{Answer}, card::At{Card})
    while !answer.came
        C.wgpuInstanceProcessEvents(card.instance)
    end
    return answer.handle
end

# These functions as C calls them. The library has its own way to them.
fault_callback() = @cfunction(report_fault, Cvoid, (Ptr{Cvoid}, Cuint, C.WGPUStringView, Ptr{Cvoid}, Ptr{Cvoid}))
answer_callback() = @cfunction(receive_answer, Cvoid, (Cuint, Ptr{Cvoid}, C.WGPUStringView, Ptr{Cvoid}, Ptr{Cvoid}))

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
    info = make(C.WGPURequestAdapterCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, callback = answer_callback(), userdata1 = Ptr{Cvoid}(address(answer)))
    C.wgpuInstanceRequestAdapter(card.instance, given!(card.region, options), info)
    card.adapter = wait_for(answer, card)
    card.adapter == C_NULL && C.wgpuInstanceRelease(card.instance)
    return card.adapter != C_NULL
end

"Connect to the best graphics card. If there is none, `faults` of the result says why."
function open_card()
    card = At{Card}(take(sizeof(Card)))
    address(card) == 0 && fault()
    store!(address(card.region), Region())
    region = card.region
    store!(address(card), Card(C_NULL, C_NULL, C_NULL, C_NULL, false, load(Region, address(region)), Index(region), Items{UInt8}(region)))
    if !(find_adapter!(card, MODERN) || find_adapter!(card, EVERY_INTERFACE))
        fault!(card, t"wgpu finds no graphics card")
        return card
    end
    ## Without this, a buffer could have only the 128 MB that every graphics card allows.
    limits = given!(region, zeroed(C.WGPULimits))
    C.wgpuAdapterGetLimits(card.adapter, limits)
    faults = make(C.WGPUUncapturedErrorCallbackInfo; callback = fault_callback(), userdata1 = Ptr{Cvoid}(address(card)))
    card.writes_buffers = can_write_buffers(card)
    description = make(C.WGPUDeviceDescriptor; requiredLimits = limits, requiredFeatureCount = card.writes_buffers ? 1 : 0,
        requiredFeatures = given!(region, WRITES_BUFFERS), uncapturedErrorCallbackInfo = faults)
    answer = new!(region, Answer(false, C_NULL))
    info = make(C.WGPURequestDeviceCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, callback = answer_callback(), userdata1 = Ptr{Cvoid}(address(answer)))
    C.wgpuAdapterRequestDevice(card.adapter, given!(region, description), info)
    card.device = wait_for(answer, card)
    if card.device == C_NULL
        fault!(card, t"The graphics card refuses to work with wgpu")
    else
        card.queue = C.wgpuDeviceGetQueue(card.device)
    end
    return card
end

# Whether the processor and the graphics card share one memory, and wgpu lets both use the same buffer. A separate card would have
# to read such a buffer from the memory of the processor for each frame.
function can_write_buffers(card::At{Card})
    info = given!(card.region, zeroed(C.WGPUAdapterInfo))
    C.wgpuAdapterGetInfo(card.adapter, info)
    kind = unsafe_load(info).adapterType
    C.wgpuAdapterInfoFreeMembers(unsafe_load(info))
    return (kind == C.WGPUAdapterType_IntegratedGPU || kind == C.WGPUAdapterType_CPU) && C.wgpuAdapterHasFeature(card.adapter, WRITES_BUFFERS) != 0
end
const WRITES_BUFFERS = reinterpret(C.WGPUFeatureName, UInt32(C.WGPUNativeFeature_MappablePrimaryBuffers))
