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
const MAP_READ, COPY_TARGET = 0x0001, 0x0008    # what a buffer is for
const COPY_TEXTURE, DRAW_ON = 0x0001, 0x0010                         # what a texture is for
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
    found.handle == C_NULL && error("No graphics card for wgpu: ", found.message)
    return found.handle
end

function Device()
    instance = C.wgpuCreateInstance(C_NULL)
    instance == C_NULL && error("wgpu could not start")
    options = make(C.WGPURequestAdapterOptions; featureLevel = C.WGPUFeatureLevel_Core, powerPreference = C.WGPUPowerPreference_HighPerformance)
    adapter = ask(instance) do answer
        done = @cfunction(receive_answer, Cvoid, (Cuint, Ptr{Cvoid}, C.WGPUStringView, Ptr{Cvoid}, Ptr{Cvoid}))
        info = make(C.WGPURequestAdapterCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, callback = done, userdata1 = answer)
        C.wgpuInstanceRequestAdapter(instance, Ref(options), info)
    end
    adapter = C.WGPUAdapter(adapter)
    ## Without this, a buffer could have only the 128 MB that every graphics card allows.
    limits = Ref(zeroed(C.WGPULimits))
    C.wgpuAdapterGetLimits(adapter, limits)
    handle = GC.@preserve limits begin
        faults = make(C.WGPUUncapturedErrorCallbackInfo; callback = @cfunction(report_fault, Cvoid, (Ptr{Cvoid}, Cuint, C.WGPUStringView, Ptr{Cvoid}, Ptr{Cvoid})))
        description = make(C.WGPUDeviceDescriptor; requiredLimits = Base.unsafe_convert(Ptr{C.WGPULimits}, limits), uncapturedErrorCallbackInfo = faults)
        ask(instance) do answer
            done = @cfunction(receive_answer, Cvoid, (Cuint, Ptr{Cvoid}, C.WGPUStringView, Ptr{Cvoid}, Ptr{Cvoid}))
            info = make(C.WGPURequestDeviceCallbackInfo; mode = C.WGPUCallbackMode_AllowProcessEvents, callback = done, userdata1 = answer)
            C.wgpuAdapterRequestDevice(adapter, Ref(description), info)
        end
    end
    device = C.WGPUDevice(handle)
    return Device(instance, adapter, device, C.wgpuDeviceGetQueue(device), Dict{UInt64, Any}())
end

const DEVICE = Ref{Union{Nothing, Device}}(nothing)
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
