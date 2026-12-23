# The connection to the graphics card, which all figures share.

# ## The structs of C
#
# wgpu takes its arguments as C structs with many fields, most of them 0. `make(T; field = value)` makes one
# with the other fields 0.

zeroed(::Type{T}) where {T} = (value = Ref{T}(); GC.@preserve value Base.memset(Base.unsafe_convert(Ptr{T}, value), 0, sizeof(T)); value[])

make(::Type{T}; fields...) where {T} = make(T, values(fields))
@generated function make(::Type{T}, fields::NamedTuple{names}) where {T, names}
    unknown = setdiff(names, fieldnames(T))
    isempty(unknown) || return :(error($(string(T, " has no field ", first(unknown)))))
    arguments = map(fieldnames(T), fieldtypes(T)) do name, F
        name in names ? :(convert($F, fields.$name)) : :(zeroed($F))
    end
    return :($T($(arguments...)))
end

# A string for wgpu, which reads it only while the function runs that gets it. Keep `text` alive until then.
view_of(text::String) = C.WGPUStringView(pointer(text), sizeof(text))
view_of(bytes::Base.FastContiguousSubArray{UInt8, 1}) = C.WGPUStringView(pointer(bytes), length(bytes))
string_of(text::C.WGPUStringView) = text.data == C_NULL ? "" : unsafe_string(Ptr{UInt8}(text.data), text.length)

# The numbers of the C headers that the binding lacks, because the headers make them variables.
const MAP_READ, MAP_WRITE, COPY_TARGET = 0x0001, 0x0002, 0x0008    # what a buffer is for
const DRAW_ON = 0x0010                         # what a texture is for
const EVERY_COLOR = 0x000f

# ## The device

"""
    Device()

The graphics card, with the pipelines compiled for it so far. Compiling a pipeline takes a while, so every
figure draws with the same device: see [`device`](@ref).
"""
mutable struct Device
    const instance::C.WGPUInstance
    const adapter::C.WGPUAdapter
    const handle::C.WGPUDevice
    const queue::C.WGPUQueue
    # Whether Julia can write into a buffer that shaders read: see `writes_buffers`.
    const writes_buffers::Bool
    # What wgpu answers to `open_buffer!`, and the piece of an array that `fill_buffer!` is about to send.
    const opened::Base.RefValue{Cuint}
    const piece::Vector{UInt8}
    # The pipelines by the hash of the command that asked for them, and of the format of the screen.
    const pipelines::Dict{UInt64, Any}
end

# What wgpu says about faults in the commands. wgpu reports them through a C function while a command runs.
const FAULTS = String[]
const FAULTS_LOCK = Base.Threads.SpinLock()
function report_fault(device, type, message::C.WGPUStringView, _, _)::Cvoid
    text = string_of(message)
    @lock FAULTS_LOCK push!(FAULTS, text)
    return
end
# Throw what wgpu reported since the last call.
function check_faults()
    isempty(FAULTS) && return
    text = @lock FAULTS_LOCK (text = join(FAULTS, "\n"); empty!(FAULTS); text)
    error("wgpu: ", text)
end

# wgpu answers these requests through a C function, which puts the answer into `answer`.
struct Answer
    handle::Ptr{Cvoid}
    message::String
end
function receive_answer(status, handle, message::C.WGPUStringView, answer::Ptr{Cvoid}, _)::Cvoid
    unsafe_pointer_to_objref(answer)[] = Answer(handle, string_of(message))
    return
end
function ask(request, instance)
    answer = Ref{Any}(nothing)
    GC.@preserve answer begin
        request(pointer_from_objref(answer))
        while isnothing(answer[])
            C.wgpuInstanceProcessEvents(instance)
            yield()
        end
    end
    found = answer[]::Answer
    found.handle == C_NULL && @debug "wgpu answers: $(found.message)"
    return found.handle == C_NULL ? nothing : found.handle
end

# Vulkan, Metal and DirectX 12. OpenGL is for computers that have none of them: wgpu makes Julia crash when it looks for OpenGL
# on a thread where GLMakie uses it.
const MODERN, EVERY_INTERFACE = 0x2d, 0x00

"The part of wgpu that finds graphics cards, and the best one it finds through the `interfaces` of the system."
function find_card(interfaces)
    extras = Ref(zeroed(C.WGPUInstanceExtras))
    instance = GC.@preserve extras begin
        chosen = Base.unsafe_convert(Ptr{C.WGPUInstanceExtras}, extras)
        chosen.chain = C.WGPUChainedStruct(C_NULL, reinterpret(C.WGPUSType, UInt32(C.WGPUSType_InstanceExtras)))
        chosen.backends = interfaces
        C.wgpuCreateInstance(Ref(make(C.WGPUInstanceDescriptor; nextInChain = Ptr{C.WGPUChainedStruct}(chosen))))
    end
    instance == C_NULL && error("wgpu could not start")
    options = make(C.WGPURequestAdapterOptions; featureLevel = C.WGPUFeatureLevel_Core, powerPreference = C.WGPUPowerPreference_HighPerformance)
    adapter = ask(instance) do answer
        done = @cfunction(receive_answer, Cvoid, (Cuint, Ptr{Cvoid}, C.WGPUStringView, Ptr{Cvoid}, Ptr{Cvoid}))
        info = make(C.WGPURequestAdapterCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, callback = done, userdata1 = answer)
        C.wgpuInstanceRequestAdapter(instance, Ref(options), info)
    end
    return instance, adapter
end

function Device()
    instance, adapter = find_card(MODERN)
    if isnothing(adapter)
        C.wgpuInstanceRelease(instance)
        instance, adapter = find_card(EVERY_INTERFACE)
        isnothing(adapter) && error("wgpu finds no graphics card")
    end
    adapter = C.WGPUAdapter(adapter)
    ## Without this, a buffer could have only the 128 MB that every graphics card allows.
    limits = Ref(zeroed(C.WGPULimits))
    C.wgpuAdapterGetLimits(adapter, limits)
    direct = writes_buffers(adapter)
    features = direct ? [WRITES_BUFFERS] : C.WGPUFeatureName[]
    handle = GC.@preserve limits features begin
        faults = make(C.WGPUUncapturedErrorCallbackInfo; callback = @cfunction(report_fault, Cvoid, (Ptr{Cvoid}, Cuint, C.WGPUStringView, Ptr{Cvoid}, Ptr{Cvoid})))
        description = make(C.WGPUDeviceDescriptor; requiredLimits = Base.unsafe_convert(Ptr{C.WGPULimits}, limits),
            requiredFeatureCount = length(features), requiredFeatures = pointer(features), uncapturedErrorCallbackInfo = faults)
        ask(instance) do answer
            done = @cfunction(receive_answer, Cvoid, (Cuint, Ptr{Cvoid}, C.WGPUStringView, Ptr{Cvoid}, Ptr{Cvoid}))
            info = make(C.WGPURequestDeviceCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, callback = done, userdata1 = answer)
            C.wgpuAdapterRequestDevice(adapter, Ref(description), info)
        end
    end
    isnothing(handle) && error("The graphics card refuses to work with wgpu")
    device = C.WGPUDevice(handle)
    return Device(instance, adapter, device, C.wgpuDeviceGetQueue(device), direct, Ref{Cuint}(0), UInt8[], Dict{UInt64, Any}())
end

# Whether the processor and the graphics card share one memory, and wgpu lets both use the same buffer. A separate card would have
# to read such a buffer from the memory of the processor for each frame.
function writes_buffers(adapter)
    info = Ref(zeroed(C.WGPUAdapterInfo))
    C.wgpuAdapterGetInfo(adapter, info)
    kind = info[].adapterType
    C.wgpuAdapterInfoFreeMembers(info[])
    return kind in (C.WGPUAdapterType_IntegratedGPU, C.WGPUAdapterType_CPU) && C.wgpuAdapterHasFeature(adapter, WRITES_BUFFERS) != 0
end
const WRITES_BUFFERS = reinterpret(C.WGPUFeatureName, UInt32(C.WGPUNativeFeature_MappablePrimaryBuffers))

const DEVICE = Ref{Union{Nothing, Device}}(nothing)
# Whoever uses the device, a viewer core or its host holds this lock. The viewer's thread takes it too, so hold it only for a
# moment, and never while waiting for that thread.
const DEVICE_LOCK = ReentrantLock()

"The device that every figure of this Julia process draws with."
device() = @lock DEVICE_LOCK begin
    isnothing(DEVICE[]) && (DEVICE[] = Device())
    DEVICE[]
end

"The name of the graphics card and of the system's interface to it, such as Metal."
function Base.show(io::IO, device::Device)
    info = Ref(zeroed(C.WGPUAdapterInfo))
    C.wgpuAdapterGetInfo(device.adapter, info)
    name = string_of(info[].device)
    print(io, "Device(", name, ", ", replace(string(info[].backendType), "WGPUBackendType_" => ""), ")")
    C.wgpuAdapterInfoFreeMembers(info[])
    return
end
