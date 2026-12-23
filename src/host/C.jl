module C

using wgpu_native_jll
export wgpu_native_jll

using CEnum: CEnum, @cenum

# gen/generator.jl writes this file from the headers of wgpu's C library. Do not edit it by hand.

# The constants of the headers use these names of C.
UINT32_C(value) = UInt32(value)
const UINT32_MAX, UINT64_MAX, NAN = typemax(UInt32), typemax(UInt64), NaN32


"""
    WGPUStringView

Nullable value defining a pointer+length view into a UTF-8 encoded string.

Values passed into the API may use the special length value WGPU_STRLEN to indicate a null-terminated string. Non-null values passed out of the API (for example as callback arguments) always provide an explicit length and **may or may not be null-terminated**.

Some inputs to the API accept null values. Those which do not accept null values "default" to the empty string when null values are passed.

Values are encoded as follows: - `{NULL, [`WGPU_STRLEN`](@ref)}`: the null value. - `{non\\_null\\_pointer, [`WGPU_STRLEN`](@ref)}`: a null-terminated string view. - `{any, 0}`: the empty string. - `{NULL, non\\_zero\\_length}`: not allowed (null dereference). - `{non\\_null\\_pointer, non\\_zero\\_length}`: an explictly-sized string view with size `non_zero_length` (in bytes).

For info on how this is used in various places, see Strings.
"""
struct WGPUStringView
    data::Ptr{Cchar}
    length::Csize_t
end

@cenum WGPUSType::UInt32 begin
    WGPUSType_ShaderSourceSPIRV = 1
    WGPUSType_ShaderSourceWGSL = 2
    WGPUSType_RenderPassMaxDrawCount = 3
    WGPUSType_SurfaceSourceMetalLayer = 4
    WGPUSType_SurfaceSourceWindowsHWND = 5
    WGPUSType_SurfaceSourceXlibWindow = 6
    WGPUSType_SurfaceSourceWaylandSurface = 7
    WGPUSType_SurfaceSourceAndroidNativeWindow = 8
    WGPUSType_SurfaceSourceXCBWindow = 9
    WGPUSType_SurfaceColorManagement = 10
    WGPUSType_RequestAdapterWebXROptions = 11
    WGPUSType_TextureComponentSwizzleDescriptor = 12
    WGPUSType_ExternalTextureBindingLayout = 13
    WGPUSType_ExternalTextureBindingEntry = 14
    WGPUSType_CompatibilityModeLimits = 15
    WGPUSType_TextureBindingViewDimension = 16
    WGPUSType_Force32 = 2147483647
end

"""
    WGPUChainedStruct

@}

` ChainedStructures Chained Structures`

Structures used to extend descriptors.

@{
"""
struct WGPUChainedStruct
    next::Ptr{WGPUChainedStruct}
    sType::WGPUSType
end

"""
    WGPUCallbackMode

The callback mode controls how a callback for an asynchronous operation may be fired. See Asynchronous-Operations for how these are used.
"""
@cenum WGPUCallbackMode::UInt32 begin
    WGPUCallbackMode_WaitAnyOnly = 1
    WGPUCallbackMode_AllowProcessEvents = 2
    WGPUCallbackMode_AllowSpontaneous = 3
    WGPUCallbackMode_Force32 = 2147483647
end

# typedef void ( * WGPUBufferMapCallback ) ( WGPUMapAsyncStatus status , WGPUStringView message , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `message`: This parameter is PassedWithoutOwnership.
"""
const WGPUBufferMapCallback = Ptr{Cvoid}

"""
    WGPUBufferMapCallbackInfo

` CallbackInfoStructs Callback Info Structs`

Callback info structures that are used in asynchronous functions.

@{
"""
struct WGPUBufferMapCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    mode::WGPUCallbackMode
    callback::WGPUBufferMapCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

# typedef void ( * WGPUCompilationInfoCallback ) ( WGPUCompilationInfoRequestStatus status , struct WGPUCompilationInfo const * compilationInfo , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `compilationInfo`: This argument contains multiple ImplementationAllocatedStructChain roots. Arbitrary chains must be handled gracefully by the application! This parameter is PassedWithoutOwnership.
"""
const WGPUCompilationInfoCallback = Ptr{Cvoid}

struct WGPUCompilationInfoCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    mode::WGPUCallbackMode
    callback::WGPUCompilationInfoCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

# typedef void ( * WGPUCreateComputePipelineAsyncCallback ) ( WGPUCreatePipelineAsyncStatus status , WGPUComputePipeline pipeline , WGPUStringView message , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `pipeline`: This parameter is PassedWithOwnership.
"""
const WGPUCreateComputePipelineAsyncCallback = Ptr{Cvoid}

struct WGPUCreateComputePipelineAsyncCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    mode::WGPUCallbackMode
    callback::WGPUCreateComputePipelineAsyncCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

# typedef void ( * WGPUCreateRenderPipelineAsyncCallback ) ( WGPUCreatePipelineAsyncStatus status , WGPURenderPipeline pipeline , WGPUStringView message , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `pipeline`: This parameter is PassedWithOwnership.
"""
const WGPUCreateRenderPipelineAsyncCallback = Ptr{Cvoid}

struct WGPUCreateRenderPipelineAsyncCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    mode::WGPUCallbackMode
    callback::WGPUCreateRenderPipelineAsyncCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

# typedef void ( * WGPUDeviceLostCallback ) ( WGPUDevice const * device , WGPUDeviceLostReason reason , WGPUStringView message , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `device`: Pointer to the device which was lost. This is always a non-null pointer. The pointed-to WGPUDevice will be null if, and only if, either: (1) The `reason` is WGPUDeviceLostReason_FailedCreation. (2) The last ref of the device has been (or is being) released: see DeviceRelease. This parameter is PassedWithoutOwnership.
* `reason`: An error code explaining why the device was lost.
* `message`: A LocalizableHumanReadableMessageString describing why the device was lost. This parameter is PassedWithoutOwnership.
"""
const WGPUDeviceLostCallback = Ptr{Cvoid}

struct WGPUDeviceLostCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    mode::WGPUCallbackMode
    callback::WGPUDeviceLostCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

# typedef void ( * WGPUPopErrorScopeCallback ) ( WGPUPopErrorScopeStatus status , WGPUErrorType type , WGPUStringView message , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `status`: See WGPUPopErrorScopeStatus.
* `type`: The type of the error caught by the scope, or WGPUErrorType_NoError if there was none. If the `status` is not WGPUPopErrorScopeStatus_Success, this is WGPUErrorType_NoError.
* `message`: If the `status` is not WGPUPopErrorScopeStatus_Success **or** the `type` is not WGPUErrorType_NoError, this is a non-empty LocalizableHumanReadableMessageString; otherwise, this is an empty string. This parameter is PassedWithoutOwnership.
"""
const WGPUPopErrorScopeCallback = Ptr{Cvoid}

struct WGPUPopErrorScopeCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    mode::WGPUCallbackMode
    callback::WGPUPopErrorScopeCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

# typedef void ( * WGPUQueueWorkDoneCallback ) ( WGPUQueueWorkDoneStatus status , WGPUStringView message , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `status`: See WGPUQueueWorkDoneStatus.
* `message`: If the `status` is not WGPUQueueWorkDoneStatus_Success, this is a non-empty LocalizableHumanReadableMessageString; otherwise, this is an empty string. This parameter is PassedWithoutOwnership.
"""
const WGPUQueueWorkDoneCallback = Ptr{Cvoid}

struct WGPUQueueWorkDoneCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    mode::WGPUCallbackMode
    callback::WGPUQueueWorkDoneCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

# typedef void ( * WGPURequestAdapterCallback ) ( WGPURequestAdapterStatus status , WGPUAdapter adapter , WGPUStringView message , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `adapter`: This parameter is PassedWithOwnership.
* `message`: This parameter is PassedWithoutOwnership.
"""
const WGPURequestAdapterCallback = Ptr{Cvoid}

struct WGPURequestAdapterCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    mode::WGPUCallbackMode
    callback::WGPURequestAdapterCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

# typedef void ( * WGPURequestDeviceCallback ) ( WGPURequestDeviceStatus status , WGPUDevice device , WGPUStringView message , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `device`: This parameter is PassedWithOwnership.
* `message`: This parameter is PassedWithoutOwnership.
"""
const WGPURequestDeviceCallback = Ptr{Cvoid}

struct WGPURequestDeviceCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    mode::WGPUCallbackMode
    callback::WGPURequestDeviceCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

# typedef void ( * WGPUUncapturedErrorCallback ) ( WGPUDevice const * device , WGPUErrorType type , WGPUStringView message , WGPU_NULLABLE void * userdata1 , WGPU_NULLABLE void * userdata2 )
"""
See also CallbackError.

# Arguments
* `device`: This parameter is PassedWithoutOwnership.
* `message`: This parameter is PassedWithoutOwnership.
"""
const WGPUUncapturedErrorCallback = Ptr{Cvoid}

struct WGPUUncapturedErrorCallbackInfo
    nextInChain::Ptr{WGPUChainedStruct}
    callback::WGPUUncapturedErrorCallback
    userdata1::Ptr{Cvoid}
    userdata2::Ptr{Cvoid}
end

@cenum WGPUBackendType::UInt32 begin
    WGPUBackendType_Undefined = 0
    WGPUBackendType_Null = 1
    WGPUBackendType_WebGPU = 2
    WGPUBackendType_D3D11 = 3
    WGPUBackendType_D3D12 = 4
    WGPUBackendType_Metal = 5
    WGPUBackendType_Vulkan = 6
    WGPUBackendType_OpenGL = 7
    WGPUBackendType_OpenGLES = 8
    WGPUBackendType_Force32 = 2147483647
end

"""
    WGPUAdapterType

` Enumerations Enumerations`

Enums.

@{
"""
@cenum WGPUAdapterType::UInt32 begin
    WGPUAdapterType_DiscreteGPU = 1
    WGPUAdapterType_IntegratedGPU = 2
    WGPUAdapterType_CPU = 3
    WGPUAdapterType_Unknown = 4
    WGPUAdapterType_Force32 = 2147483647
end

"""
    WGPUAdapterInfo

Default values can be set using WGPU_ADAPTER_INFO_INIT as initializer.
"""
struct WGPUAdapterInfo
    nextInChain::Ptr{WGPUChainedStruct}
    vendor::WGPUStringView
    architecture::WGPUStringView
    device::WGPUStringView
    description::WGPUStringView
    backendType::WGPUBackendType
    adapterType::WGPUAdapterType
    vendorID::UInt32
    deviceID::UInt32
    subgroupMinSize::UInt32
    subgroupMaxSize::UInt32
end

@cenum WGPUBlendOperation::UInt32 begin
    WGPUBlendOperation_Undefined = 0
    WGPUBlendOperation_Add = 1
    WGPUBlendOperation_Subtract = 2
    WGPUBlendOperation_ReverseSubtract = 3
    WGPUBlendOperation_Min = 4
    WGPUBlendOperation_Max = 5
    WGPUBlendOperation_Force32 = 2147483647
end

@cenum WGPUBlendFactor::UInt32 begin
    WGPUBlendFactor_Undefined = 0
    WGPUBlendFactor_Zero = 1
    WGPUBlendFactor_One = 2
    WGPUBlendFactor_Src = 3
    WGPUBlendFactor_OneMinusSrc = 4
    WGPUBlendFactor_SrcAlpha = 5
    WGPUBlendFactor_OneMinusSrcAlpha = 6
    WGPUBlendFactor_Dst = 7
    WGPUBlendFactor_OneMinusDst = 8
    WGPUBlendFactor_DstAlpha = 9
    WGPUBlendFactor_OneMinusDstAlpha = 10
    WGPUBlendFactor_SrcAlphaSaturated = 11
    WGPUBlendFactor_Constant = 12
    WGPUBlendFactor_OneMinusConstant = 13
    WGPUBlendFactor_Src1 = 14
    WGPUBlendFactor_OneMinusSrc1 = 15
    WGPUBlendFactor_Src1Alpha = 16
    WGPUBlendFactor_OneMinusSrc1Alpha = 17
    WGPUBlendFactor_Force32 = 2147483647
end

"""
    WGPUBlendComponent

Default values can be set using WGPU_BLEND_COMPONENT_INIT as initializer.
"""
struct WGPUBlendComponent
    operation::WGPUBlendOperation
    srcFactor::WGPUBlendFactor
    dstFactor::WGPUBlendFactor
end

@cenum WGPUBufferBindingType::UInt32 begin
    WGPUBufferBindingType_BindingNotUsed = 0
    WGPUBufferBindingType_Undefined = 1
    WGPUBufferBindingType_Uniform = 2
    WGPUBufferBindingType_Storage = 3
    WGPUBufferBindingType_ReadOnlyStorage = 4
    WGPUBufferBindingType_Force32 = 2147483647
end

const WGPUBool = UInt32

"""
    WGPUBufferBindingLayout

Default values can be set using WGPU_BUFFER_BINDING_LAYOUT_INIT as initializer.
"""
struct WGPUBufferBindingLayout
    nextInChain::Ptr{WGPUChainedStruct}
    type::WGPUBufferBindingType
    hasDynamicOffset::WGPUBool
    minBindingSize::UInt64
end

const WGPUFlags = UInt64

"""
For reserved non-standard bitflag values, see BitflagRegistry.
"""
const WGPUBufferUsage = WGPUFlags

"""
    WGPUBufferDescriptor

Default values can be set using WGPU_BUFFER_DESCRIPTOR_INIT as initializer.
"""
struct WGPUBufferDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    usage::WGPUBufferUsage
    size::UInt64
    mappedAtCreation::WGPUBool
end

"""
    WGPUColor

An RGBA color. Represents a `f32`, `i32`, or `u32` color using DoubleAsSupertype.

If any channel is non-finite, produces a NonFiniteFloatValueError.

Default values can be set using WGPU_COLOR_INIT as initializer.
"""
struct WGPUColor
    r::Cdouble
    g::Cdouble
    b::Cdouble
    a::Cdouble
end

"""
    WGPUCommandBufferDescriptor

Default values can be set using WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT as initializer.
"""
struct WGPUCommandBufferDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
end

"""
    WGPUCommandEncoderDescriptor

Default values can be set using WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT as initializer.
"""
struct WGPUCommandEncoderDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
end

"""
    WGPUCompatibilityModeLimits

Note: While Compatibility Mode is optional to implement, this extension struct is required to be supported (for both queries and requests) and behave as defined in the WebGPU spec.

Default values can be set using WGPU_COMPATIBILITY_MODE_LIMITS_INIT as initializer.
"""
struct WGPUCompatibilityModeLimits
    chain::WGPUChainedStruct
    maxStorageBuffersInVertexStage::UInt32
    maxStorageTexturesInVertexStage::UInt32
    maxStorageBuffersInFragmentStage::UInt32
    maxStorageTexturesInFragmentStage::UInt32
end

@cenum WGPUCompilationMessageType::UInt32 begin
    WGPUCompilationMessageType_Error = 1
    WGPUCompilationMessageType_Warning = 2
    WGPUCompilationMessageType_Info = 3
    WGPUCompilationMessageType_Force32 = 2147483647
end

"""
    WGPUCompilationMessage

This is an ImplementationAllocatedStructChain root. Arbitrary chains must be handled gracefully by the application!

Default values can be set using WGPU_COMPILATION_MESSAGE_INIT as initializer.
"""
struct WGPUCompilationMessage
    nextInChain::Ptr{WGPUChainedStruct}
    message::WGPUStringView
    type::WGPUCompilationMessageType
    lineNum::UInt64
    linePos::UInt64
    offset::UInt64
    length::UInt64
end

"""
    WGPUConstantEntry

Default values can be set using WGPU_CONSTANT_ENTRY_INIT as initializer.
"""
struct WGPUConstantEntry
    nextInChain::Ptr{WGPUChainedStruct}
    key::WGPUStringView
    value::Cdouble
end

"""
    WGPUExtent3D

Default values can be set using WGPU_EXTENT_3D_INIT as initializer.
"""
struct WGPUExtent3D
    width::UInt32
    height::UInt32
    depthOrArrayLayers::UInt32
end

mutable struct WGPUExternalTextureImpl end

"""
A sampleable 2D texture that may perform 0-copy YUV sampling internally. Creation of WGPUExternalTexture is extremely implementation-dependent and not defined in this header.
"""
const WGPUExternalTexture = Ptr{WGPUExternalTextureImpl}

"""
    WGPUExternalTextureBindingEntry

Chained in an WGPUBindGroupEntry to set it to an WGPUExternalTexture. This must have a corresponding WGPUExternalTextureBindingLayout in the WGPUBindGroupLayout.

Default values can be set using WGPU_EXTERNAL_TEXTURE_BINDING_ENTRY_INIT as initializer.
"""
struct WGPUExternalTextureBindingEntry
    chain::WGPUChainedStruct
    externalTexture::WGPUExternalTexture
end

"""
    WGPUExternalTextureBindingLayout

Chained in WGPUBindGroupLayoutEntry to specify that the corresponding entries in an WGPUBindGroup will contain an WGPUExternalTexture.

Default values can be set using WGPU_EXTERNAL_TEXTURE_BINDING_LAYOUT_INIT as initializer.
"""
struct WGPUExternalTextureBindingLayout
    chain::WGPUChainedStruct
end

"""
    WGPUFuture

Opaque handle to an asynchronous operation. See Asynchronous-Operations for more information.

Default values can be set using WGPU_FUTURE_INIT as initializer.
"""
struct WGPUFuture
    id::UInt64
end

"""
    WGPUInstanceLimits

Default values can be set using WGPU_INSTANCE_LIMITS_INIT as initializer.
"""
struct WGPUInstanceLimits
    nextInChain::Ptr{WGPUChainedStruct}
    timedWaitAnyMaxCount::Csize_t
end

"""
    WGPUMultisampleState

Default values can be set using WGPU_MULTISAMPLE_STATE_INIT as initializer.
"""
struct WGPUMultisampleState
    nextInChain::Ptr{WGPUChainedStruct}
    count::UInt32
    mask::UInt32
    alphaToCoverageEnabled::WGPUBool
end

"""
    WGPUOrigin3D

Default values can be set using WGPU_ORIGIN_3D_INIT as initializer.
"""
struct WGPUOrigin3D
    x::UInt32
    y::UInt32
    z::UInt32
end

mutable struct WGPUQuerySetImpl end

const WGPUQuerySet = Ptr{WGPUQuerySetImpl}

"""
    WGPUPassTimestampWrites

Default values can be set using WGPU_PASS_TIMESTAMP_WRITES_INIT as initializer.
"""
struct WGPUPassTimestampWrites
    nextInChain::Ptr{WGPUChainedStruct}
    querySet::WGPUQuerySet
    beginningOfPassWriteIndex::UInt32
    endOfPassWriteIndex::UInt32
end

mutable struct WGPUBindGroupLayoutImpl end

const WGPUBindGroupLayout = Ptr{WGPUBindGroupLayoutImpl}

"""
    WGPUPipelineLayoutDescriptor

Default values can be set using WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT as initializer.
"""
struct WGPUPipelineLayoutDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    bindGroupLayoutCount::Csize_t
    bindGroupLayouts::Ptr{WGPUBindGroupLayout}
    immediateSize::UInt32
end

@cenum WGPUPrimitiveTopology::UInt32 begin
    WGPUPrimitiveTopology_Undefined = 0
    WGPUPrimitiveTopology_PointList = 1
    WGPUPrimitiveTopology_LineList = 2
    WGPUPrimitiveTopology_LineStrip = 3
    WGPUPrimitiveTopology_TriangleList = 4
    WGPUPrimitiveTopology_TriangleStrip = 5
    WGPUPrimitiveTopology_Force32 = 2147483647
end

@cenum WGPUIndexFormat::UInt32 begin
    WGPUIndexFormat_Undefined = 0
    WGPUIndexFormat_Uint16 = 1
    WGPUIndexFormat_Uint32 = 2
    WGPUIndexFormat_Force32 = 2147483647
end

@cenum WGPUFrontFace::UInt32 begin
    WGPUFrontFace_Undefined = 0
    WGPUFrontFace_CCW = 1
    WGPUFrontFace_CW = 2
    WGPUFrontFace_Force32 = 2147483647
end

@cenum WGPUCullMode::UInt32 begin
    WGPUCullMode_Undefined = 0
    WGPUCullMode_None = 1
    WGPUCullMode_Front = 2
    WGPUCullMode_Back = 3
    WGPUCullMode_Force32 = 2147483647
end

"""
    WGPUPrimitiveState

Default values can be set using WGPU_PRIMITIVE_STATE_INIT as initializer.
"""
struct WGPUPrimitiveState
    nextInChain::Ptr{WGPUChainedStruct}
    topology::WGPUPrimitiveTopology
    stripIndexFormat::WGPUIndexFormat
    frontFace::WGPUFrontFace
    cullMode::WGPUCullMode
    unclippedDepth::WGPUBool
end

@cenum WGPUQueryType::UInt32 begin
    WGPUQueryType_Occlusion = 1
    WGPUQueryType_Timestamp = 2
    WGPUQueryType_Force32 = 2147483647
end

"""
    WGPUQuerySetDescriptor

Default values can be set using WGPU_QUERY_SET_DESCRIPTOR_INIT as initializer.
"""
struct WGPUQuerySetDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    type::WGPUQueryType
    count::UInt32
end

"""
    WGPUQueueDescriptor

Default values can be set using WGPU_QUEUE_DESCRIPTOR_INIT as initializer.
"""
struct WGPUQueueDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
end

"""
    WGPURenderBundleDescriptor

Default values can be set using WGPU_RENDER_BUNDLE_DESCRIPTOR_INIT as initializer.
"""
struct WGPURenderBundleDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
end

@cenum WGPUTextureFormat::UInt32 begin
    WGPUTextureFormat_Undefined = 0
    WGPUTextureFormat_R8Unorm = 1
    WGPUTextureFormat_R8Snorm = 2
    WGPUTextureFormat_R8Uint = 3
    WGPUTextureFormat_R8Sint = 4
    WGPUTextureFormat_R16Unorm = 5
    WGPUTextureFormat_R16Snorm = 6
    WGPUTextureFormat_R16Uint = 7
    WGPUTextureFormat_R16Sint = 8
    WGPUTextureFormat_R16Float = 9
    WGPUTextureFormat_RG8Unorm = 10
    WGPUTextureFormat_RG8Snorm = 11
    WGPUTextureFormat_RG8Uint = 12
    WGPUTextureFormat_RG8Sint = 13
    WGPUTextureFormat_R32Float = 14
    WGPUTextureFormat_R32Uint = 15
    WGPUTextureFormat_R32Sint = 16
    WGPUTextureFormat_RG16Unorm = 17
    WGPUTextureFormat_RG16Snorm = 18
    WGPUTextureFormat_RG16Uint = 19
    WGPUTextureFormat_RG16Sint = 20
    WGPUTextureFormat_RG16Float = 21
    WGPUTextureFormat_RGBA8Unorm = 22
    WGPUTextureFormat_RGBA8UnormSrgb = 23
    WGPUTextureFormat_RGBA8Snorm = 24
    WGPUTextureFormat_RGBA8Uint = 25
    WGPUTextureFormat_RGBA8Sint = 26
    WGPUTextureFormat_BGRA8Unorm = 27
    WGPUTextureFormat_BGRA8UnormSrgb = 28
    WGPUTextureFormat_RGB10A2Uint = 29
    WGPUTextureFormat_RGB10A2Unorm = 30
    WGPUTextureFormat_RG11B10Ufloat = 31
    WGPUTextureFormat_RGB9E5Ufloat = 32
    WGPUTextureFormat_RG32Float = 33
    WGPUTextureFormat_RG32Uint = 34
    WGPUTextureFormat_RG32Sint = 35
    WGPUTextureFormat_RGBA16Unorm = 36
    WGPUTextureFormat_RGBA16Snorm = 37
    WGPUTextureFormat_RGBA16Uint = 38
    WGPUTextureFormat_RGBA16Sint = 39
    WGPUTextureFormat_RGBA16Float = 40
    WGPUTextureFormat_RGBA32Float = 41
    WGPUTextureFormat_RGBA32Uint = 42
    WGPUTextureFormat_RGBA32Sint = 43
    WGPUTextureFormat_Stencil8 = 44
    WGPUTextureFormat_Depth16Unorm = 45
    WGPUTextureFormat_Depth24Plus = 46
    WGPUTextureFormat_Depth24PlusStencil8 = 47
    WGPUTextureFormat_Depth32Float = 48
    WGPUTextureFormat_Depth32FloatStencil8 = 49
    WGPUTextureFormat_BC1RGBAUnorm = 50
    WGPUTextureFormat_BC1RGBAUnormSrgb = 51
    WGPUTextureFormat_BC2RGBAUnorm = 52
    WGPUTextureFormat_BC2RGBAUnormSrgb = 53
    WGPUTextureFormat_BC3RGBAUnorm = 54
    WGPUTextureFormat_BC3RGBAUnormSrgb = 55
    WGPUTextureFormat_BC4RUnorm = 56
    WGPUTextureFormat_BC4RSnorm = 57
    WGPUTextureFormat_BC5RGUnorm = 58
    WGPUTextureFormat_BC5RGSnorm = 59
    WGPUTextureFormat_BC6HRGBUfloat = 60
    WGPUTextureFormat_BC6HRGBFloat = 61
    WGPUTextureFormat_BC7RGBAUnorm = 62
    WGPUTextureFormat_BC7RGBAUnormSrgb = 63
    WGPUTextureFormat_ETC2RGB8Unorm = 64
    WGPUTextureFormat_ETC2RGB8UnormSrgb = 65
    WGPUTextureFormat_ETC2RGB8A1Unorm = 66
    WGPUTextureFormat_ETC2RGB8A1UnormSrgb = 67
    WGPUTextureFormat_ETC2RGBA8Unorm = 68
    WGPUTextureFormat_ETC2RGBA8UnormSrgb = 69
    WGPUTextureFormat_EACR11Unorm = 70
    WGPUTextureFormat_EACR11Snorm = 71
    WGPUTextureFormat_EACRG11Unorm = 72
    WGPUTextureFormat_EACRG11Snorm = 73
    WGPUTextureFormat_ASTC4x4Unorm = 74
    WGPUTextureFormat_ASTC4x4UnormSrgb = 75
    WGPUTextureFormat_ASTC5x4Unorm = 76
    WGPUTextureFormat_ASTC5x4UnormSrgb = 77
    WGPUTextureFormat_ASTC5x5Unorm = 78
    WGPUTextureFormat_ASTC5x5UnormSrgb = 79
    WGPUTextureFormat_ASTC6x5Unorm = 80
    WGPUTextureFormat_ASTC6x5UnormSrgb = 81
    WGPUTextureFormat_ASTC6x6Unorm = 82
    WGPUTextureFormat_ASTC6x6UnormSrgb = 83
    WGPUTextureFormat_ASTC8x5Unorm = 84
    WGPUTextureFormat_ASTC8x5UnormSrgb = 85
    WGPUTextureFormat_ASTC8x6Unorm = 86
    WGPUTextureFormat_ASTC8x6UnormSrgb = 87
    WGPUTextureFormat_ASTC8x8Unorm = 88
    WGPUTextureFormat_ASTC8x8UnormSrgb = 89
    WGPUTextureFormat_ASTC10x5Unorm = 90
    WGPUTextureFormat_ASTC10x5UnormSrgb = 91
    WGPUTextureFormat_ASTC10x6Unorm = 92
    WGPUTextureFormat_ASTC10x6UnormSrgb = 93
    WGPUTextureFormat_ASTC10x8Unorm = 94
    WGPUTextureFormat_ASTC10x8UnormSrgb = 95
    WGPUTextureFormat_ASTC10x10Unorm = 96
    WGPUTextureFormat_ASTC10x10UnormSrgb = 97
    WGPUTextureFormat_ASTC12x10Unorm = 98
    WGPUTextureFormat_ASTC12x10UnormSrgb = 99
    WGPUTextureFormat_ASTC12x12Unorm = 100
    WGPUTextureFormat_ASTC12x12UnormSrgb = 101
    WGPUTextureFormat_Force32 = 2147483647
end

"""
    WGPURenderBundleEncoderDescriptor

Default values can be set using WGPU_RENDER_BUNDLE_ENCODER_DESCRIPTOR_INIT as initializer.
"""
struct WGPURenderBundleEncoderDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    colorFormatCount::Csize_t
    colorFormats::Ptr{WGPUTextureFormat}
    depthStencilFormat::WGPUTextureFormat
    sampleCount::UInt32
    depthReadOnly::WGPUBool
    stencilReadOnly::WGPUBool
end

mutable struct WGPUTextureViewImpl end

const WGPUTextureView = Ptr{WGPUTextureViewImpl}

@cenum WGPULoadOp::UInt32 begin
    WGPULoadOp_Undefined = 0
    WGPULoadOp_Load = 1
    WGPULoadOp_Clear = 2
    WGPULoadOp_Force32 = 2147483647
end

@cenum WGPUStoreOp::UInt32 begin
    WGPUStoreOp_Undefined = 0
    WGPUStoreOp_Store = 1
    WGPUStoreOp_Discard = 2
    WGPUStoreOp_Force32 = 2147483647
end

"""
    WGPURenderPassDepthStencilAttachment

Default values can be set using WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT as initializer.
"""
struct WGPURenderPassDepthStencilAttachment
    nextInChain::Ptr{WGPUChainedStruct}
    view::WGPUTextureView
    depthLoadOp::WGPULoadOp
    depthStoreOp::WGPUStoreOp
    depthClearValue::Cfloat
    depthReadOnly::WGPUBool
    stencilLoadOp::WGPULoadOp
    stencilStoreOp::WGPUStoreOp
    stencilClearValue::UInt32
    stencilReadOnly::WGPUBool
end

"""
    WGPURenderPassMaxDrawCount

Default values can be set using WGPU_RENDER_PASS_MAX_DRAW_COUNT_INIT as initializer.
"""
struct WGPURenderPassMaxDrawCount
    chain::WGPUChainedStruct
    maxDrawCount::UInt64
end

"""
    WGPURequestAdapterWebXROptions

Extension providing requestAdapter options for implementations with WebXR interop (i.e. Wasm).

Default values can be set using WGPU_REQUEST_ADAPTER_WEBXR_OPTIONS_INIT as initializer.
"""
struct WGPURequestAdapterWebXROptions
    chain::WGPUChainedStruct
    xrCompatible::WGPUBool
end

@cenum WGPUSamplerBindingType::UInt32 begin
    WGPUSamplerBindingType_BindingNotUsed = 0
    WGPUSamplerBindingType_Undefined = 1
    WGPUSamplerBindingType_Filtering = 2
    WGPUSamplerBindingType_NonFiltering = 3
    WGPUSamplerBindingType_Comparison = 4
    WGPUSamplerBindingType_Force32 = 2147483647
end

"""
    WGPUSamplerBindingLayout

Default values can be set using WGPU_SAMPLER_BINDING_LAYOUT_INIT as initializer.
"""
struct WGPUSamplerBindingLayout
    nextInChain::Ptr{WGPUChainedStruct}
    type::WGPUSamplerBindingType
end

@cenum WGPUAddressMode::UInt32 begin
    WGPUAddressMode_Undefined = 0
    WGPUAddressMode_ClampToEdge = 1
    WGPUAddressMode_Repeat = 2
    WGPUAddressMode_MirrorRepeat = 3
    WGPUAddressMode_Force32 = 2147483647
end

@cenum WGPUFilterMode::UInt32 begin
    WGPUFilterMode_Undefined = 0
    WGPUFilterMode_Nearest = 1
    WGPUFilterMode_Linear = 2
    WGPUFilterMode_Force32 = 2147483647
end

@cenum WGPUMipmapFilterMode::UInt32 begin
    WGPUMipmapFilterMode_Undefined = 0
    WGPUMipmapFilterMode_Nearest = 1
    WGPUMipmapFilterMode_Linear = 2
    WGPUMipmapFilterMode_Force32 = 2147483647
end

@cenum WGPUCompareFunction::UInt32 begin
    WGPUCompareFunction_Undefined = 0
    WGPUCompareFunction_Never = 1
    WGPUCompareFunction_Less = 2
    WGPUCompareFunction_Equal = 3
    WGPUCompareFunction_LessEqual = 4
    WGPUCompareFunction_Greater = 5
    WGPUCompareFunction_NotEqual = 6
    WGPUCompareFunction_GreaterEqual = 7
    WGPUCompareFunction_Always = 8
    WGPUCompareFunction_Force32 = 2147483647
end

"""
    WGPUSamplerDescriptor

Default values can be set using WGPU_SAMPLER_DESCRIPTOR_INIT as initializer.
"""
struct WGPUSamplerDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    addressModeU::WGPUAddressMode
    addressModeV::WGPUAddressMode
    addressModeW::WGPUAddressMode
    magFilter::WGPUFilterMode
    minFilter::WGPUFilterMode
    mipmapFilter::WGPUMipmapFilterMode
    lodMinClamp::Cfloat
    lodMaxClamp::Cfloat
    compare::WGPUCompareFunction
    maxAnisotropy::UInt16
end

"""
    WGPUShaderSourceSPIRV

Default values can be set using WGPU_SHADER_SOURCE_SPIRV_INIT as initializer.
"""
struct WGPUShaderSourceSPIRV
    chain::WGPUChainedStruct
    codeSize::UInt32
    code::Ptr{UInt32}
end

"""
    WGPUShaderSourceWGSL

Default values can be set using WGPU_SHADER_SOURCE_WGSL_INIT as initializer.
"""
struct WGPUShaderSourceWGSL
    chain::WGPUChainedStruct
    code::WGPUStringView
end

@cenum WGPUStencilOperation::UInt32 begin
    WGPUStencilOperation_Undefined = 0
    WGPUStencilOperation_Keep = 1
    WGPUStencilOperation_Zero = 2
    WGPUStencilOperation_Replace = 3
    WGPUStencilOperation_Invert = 4
    WGPUStencilOperation_IncrementClamp = 5
    WGPUStencilOperation_DecrementClamp = 6
    WGPUStencilOperation_IncrementWrap = 7
    WGPUStencilOperation_DecrementWrap = 8
    WGPUStencilOperation_Force32 = 2147483647
end

"""
    WGPUStencilFaceState

Default values can be set using WGPU_STENCIL_FACE_STATE_INIT as initializer.
"""
struct WGPUStencilFaceState
    compare::WGPUCompareFunction
    failOp::WGPUStencilOperation
    depthFailOp::WGPUStencilOperation
    passOp::WGPUStencilOperation
end

@cenum WGPUStorageTextureAccess::UInt32 begin
    WGPUStorageTextureAccess_BindingNotUsed = 0
    WGPUStorageTextureAccess_Undefined = 1
    WGPUStorageTextureAccess_WriteOnly = 2
    WGPUStorageTextureAccess_ReadOnly = 3
    WGPUStorageTextureAccess_ReadWrite = 4
    WGPUStorageTextureAccess_Force32 = 2147483647
end

@cenum WGPUTextureViewDimension::UInt32 begin
    WGPUTextureViewDimension_Undefined = 0
    WGPUTextureViewDimension_1D = 1
    WGPUTextureViewDimension_2D = 2
    WGPUTextureViewDimension_2DArray = 3
    WGPUTextureViewDimension_Cube = 4
    WGPUTextureViewDimension_CubeArray = 5
    WGPUTextureViewDimension_3D = 6
    WGPUTextureViewDimension_Force32 = 2147483647
end

"""
    WGPUStorageTextureBindingLayout

Default values can be set using WGPU_STORAGE_TEXTURE_BINDING_LAYOUT_INIT as initializer.
"""
struct WGPUStorageTextureBindingLayout
    nextInChain::Ptr{WGPUChainedStruct}
    access::WGPUStorageTextureAccess
    format::WGPUTextureFormat
    viewDimension::WGPUTextureViewDimension
end

@cenum WGPUFeatureName::UInt32 begin
    WGPUFeatureName_CoreFeaturesAndLimits = 1
    WGPUFeatureName_DepthClipControl = 2
    WGPUFeatureName_Depth32FloatStencil8 = 3
    WGPUFeatureName_TextureCompressionBC = 4
    WGPUFeatureName_TextureCompressionBCSliced3D = 5
    WGPUFeatureName_TextureCompressionETC2 = 6
    WGPUFeatureName_TextureCompressionASTC = 7
    WGPUFeatureName_TextureCompressionASTCSliced3D = 8
    WGPUFeatureName_TimestampQuery = 9
    WGPUFeatureName_IndirectFirstInstance = 10
    WGPUFeatureName_ShaderF16 = 11
    WGPUFeatureName_RG11B10UfloatRenderable = 12
    WGPUFeatureName_BGRA8UnormStorage = 13
    WGPUFeatureName_Float32Filterable = 14
    WGPUFeatureName_Float32Blendable = 15
    WGPUFeatureName_ClipDistances = 16
    WGPUFeatureName_DualSourceBlending = 17
    WGPUFeatureName_Subgroups = 18
    WGPUFeatureName_TextureFormatsTier1 = 19
    WGPUFeatureName_TextureFormatsTier2 = 20
    WGPUFeatureName_PrimitiveIndex = 21
    WGPUFeatureName_TextureComponentSwizzle = 22
    WGPUFeatureName_Force32 = 2147483647
end

"""
    WGPUSupportedFeatures

Default values can be set using WGPU_SUPPORTED_FEATURES_INIT as initializer.
"""
struct WGPUSupportedFeatures
    featureCount::Csize_t
    features::Ptr{WGPUFeatureName}
end

@cenum WGPUInstanceFeatureName::UInt32 begin
    WGPUInstanceFeatureName_TimedWaitAny = 1
    WGPUInstanceFeatureName_ShaderSourceSPIRV = 2
    WGPUInstanceFeatureName_MultipleDevicesPerAdapter = 3
    WGPUInstanceFeatureName_Force32 = 2147483647
end

"""
    WGPUSupportedInstanceFeatures

Default values can be set using WGPU_SUPPORTED_INSTANCE_FEATURES_INIT as initializer.
"""
struct WGPUSupportedInstanceFeatures
    featureCount::Csize_t
    features::Ptr{WGPUInstanceFeatureName}
end

@cenum WGPUWGSLLanguageFeatureName::UInt32 begin
    WGPUWGSLLanguageFeatureName_ReadonlyAndReadwriteStorageTextures = 1
    WGPUWGSLLanguageFeatureName_Packed4x8IntegerDotProduct = 2
    WGPUWGSLLanguageFeatureName_UnrestrictedPointerParameters = 3
    WGPUWGSLLanguageFeatureName_PointerCompositeAccess = 4
    WGPUWGSLLanguageFeatureName_UniformBufferStandardLayout = 5
    WGPUWGSLLanguageFeatureName_SubgroupId = 6
    WGPUWGSLLanguageFeatureName_TextureAndSamplerLet = 7
    WGPUWGSLLanguageFeatureName_SubgroupUniformity = 8
    WGPUWGSLLanguageFeatureName_TextureFormatsTier1 = 9
    WGPUWGSLLanguageFeatureName_LinearIndexing = 10
    WGPUWGSLLanguageFeatureName_Force32 = 2147483647
end

"""
    WGPUSupportedWGSLLanguageFeatures

Default values can be set using WGPU_SUPPORTED_WGSL_LANGUAGE_FEATURES_INIT as initializer.
"""
struct WGPUSupportedWGSLLanguageFeatures
    featureCount::Csize_t
    features::Ptr{WGPUWGSLLanguageFeatureName}
end

"""
For reserved non-standard bitflag values, see BitflagRegistry.
"""
const WGPUTextureUsage = WGPUFlags

"""
    WGPUPresentMode

Describes when and in which order frames are presented on the screen when wgpuSurfacePresent is called.
"""
@cenum WGPUPresentMode::UInt32 begin
    WGPUPresentMode_Undefined = 0
    WGPUPresentMode_Fifo = 1
    WGPUPresentMode_FifoRelaxed = 2
    WGPUPresentMode_Immediate = 3
    WGPUPresentMode_Mailbox = 4
    WGPUPresentMode_Force32 = 2147483647
end

"""
    WGPUCompositeAlphaMode

Describes how frames are composited with other contents on the screen when wgpuSurfacePresent is called.
"""
@cenum WGPUCompositeAlphaMode::UInt32 begin
    WGPUCompositeAlphaMode_Auto = 0
    WGPUCompositeAlphaMode_Opaque = 1
    WGPUCompositeAlphaMode_Premultiplied = 2
    WGPUCompositeAlphaMode_Unpremultiplied = 3
    WGPUCompositeAlphaMode_Inherit = 4
    WGPUCompositeAlphaMode_Force32 = 2147483647
end

"""
    WGPUSurfaceCapabilities

Filled by wgpuSurfaceGetCapabilities with what's supported for wgpuSurfaceConfigure for a pair of WGPUSurface and WGPUAdapter.

Default values can be set using WGPU_SURFACE_CAPABILITIES_INIT as initializer.
"""
struct WGPUSurfaceCapabilities
    nextInChain::Ptr{WGPUChainedStruct}
    usages::WGPUTextureUsage
    formatCount::Csize_t
    formats::Ptr{WGPUTextureFormat}
    presentModeCount::Csize_t
    presentModes::Ptr{WGPUPresentMode}
    alphaModeCount::Csize_t
    alphaModes::Ptr{WGPUCompositeAlphaMode}
end

@cenum WGPUPredefinedColorSpace::UInt32 begin
    WGPUPredefinedColorSpace_SRGB = 1
    WGPUPredefinedColorSpace_DisplayP3 = 2
    WGPUPredefinedColorSpace_Force32 = 2147483647
end

@cenum WGPUToneMappingMode::UInt32 begin
    WGPUToneMappingMode_Standard = 1
    WGPUToneMappingMode_Extended = 2
    WGPUToneMappingMode_Force32 = 2147483647
end

"""
    WGPUSurfaceColorManagement

Extension of WGPUSurfaceConfiguration for color spaces and HDR.

Default values can be set using WGPU_SURFACE_COLOR_MANAGEMENT_INIT as initializer.
"""
struct WGPUSurfaceColorManagement
    chain::WGPUChainedStruct
    colorSpace::WGPUPredefinedColorSpace
    toneMappingMode::WGPUToneMappingMode
end

mutable struct WGPUDeviceImpl end

"""
TODO

Releasing the last ref to a [`WGPUDevice`](@ref) also calls wgpuDeviceDestroy. For more info, see DeviceRelease.
"""
const WGPUDevice = Ptr{WGPUDeviceImpl}

"""
    WGPUSurfaceConfiguration

Options to wgpuSurfaceConfigure for defining how a WGPUSurface will be rendered to and presented to the user. See Surface-Configuration for more details.

Default values can be set using WGPU_SURFACE_CONFIGURATION_INIT as initializer.
"""
struct WGPUSurfaceConfiguration
    nextInChain::Ptr{WGPUChainedStruct}
    device::WGPUDevice
    format::WGPUTextureFormat
    usage::WGPUTextureUsage
    width::UInt32
    height::UInt32
    viewFormatCount::Csize_t
    viewFormats::Ptr{WGPUTextureFormat}
    alphaMode::WGPUCompositeAlphaMode
    presentMode::WGPUPresentMode
end

"""
    WGPUSurfaceSourceAndroidNativeWindow

Chained in WGPUSurfaceDescriptor to make an WGPUSurface wrapping an Android [`ANativeWindow`](https://developer.android.com/ndk/reference/group/a-native-window).

Default values can be set using WGPU_SURFACE_SOURCE_ANDROID_NATIVE_WINDOW_INIT as initializer.
"""
struct WGPUSurfaceSourceAndroidNativeWindow
    chain::WGPUChainedStruct
    window::Ptr{Cvoid}
end

"""
    WGPUSurfaceSourceMetalLayer

Chained in WGPUSurfaceDescriptor to make an WGPUSurface wrapping a [`CAMetalLayer`](https://developer.apple.com/documentation/quartzcore/cametallayer?language=objc).

Default values can be set using WGPU_SURFACE_SOURCE_METAL_LAYER_INIT as initializer.
"""
struct WGPUSurfaceSourceMetalLayer
    chain::WGPUChainedStruct
    layer::Ptr{Cvoid}
end

"""
    WGPUSurfaceSourceWaylandSurface

Chained in WGPUSurfaceDescriptor to make an WGPUSurface wrapping a [Wayland](https://wayland.freedesktop.org/) [`wl_surface`](https://wayland.freedesktop.org/docs/html/apa.html#protocol-spec-wl\\_surface).

Default values can be set using WGPU_SURFACE_SOURCE_WAYLAND_SURFACE_INIT as initializer.
"""
struct WGPUSurfaceSourceWaylandSurface
    chain::WGPUChainedStruct
    display::Ptr{Cvoid}
    surface::Ptr{Cvoid}
end

"""
    WGPUSurfaceSourceWindowsHWND

Chained in WGPUSurfaceDescriptor to make an WGPUSurface wrapping a Windows [`HWND`](https://learn.microsoft.com/en-us/windows/apps/develop/ui-input/retrieve-hwnd).

Default values can be set using WGPU_SURFACE_SOURCE_WINDOWS_HWND_INIT as initializer.
"""
struct WGPUSurfaceSourceWindowsHWND
    chain::WGPUChainedStruct
    hinstance::Ptr{Cvoid}
    hwnd::Ptr{Cvoid}
end

"""
    WGPUSurfaceSourceXCBWindow

Chained in WGPUSurfaceDescriptor to make an WGPUSurface wrapping an [XCB](https://xcb.freedesktop.org/) `xcb_window_t`.

Default values can be set using WGPU_SURFACE_SOURCE_XCB_WINDOW_INIT as initializer.
"""
struct WGPUSurfaceSourceXCBWindow
    chain::WGPUChainedStruct
    connection::Ptr{Cvoid}
    window::UInt32
end

"""
    WGPUSurfaceSourceXlibWindow

Chained in WGPUSurfaceDescriptor to make an WGPUSurface wrapping an [Xlib](https://www.x.org/releases/current/doc/libX11/libX11/libX11.html) `Window`.

Default values can be set using WGPU_SURFACE_SOURCE_XLIB_WINDOW_INIT as initializer.
"""
struct WGPUSurfaceSourceXlibWindow
    chain::WGPUChainedStruct
    display::Ptr{Cvoid}
    window::UInt64
end

mutable struct WGPUTextureImpl end

const WGPUTexture = Ptr{WGPUTextureImpl}

"""
    WGPUSurfaceGetCurrentTextureStatus

The status enum for wgpuSurfaceGetCurrentTexture.
"""
@cenum WGPUSurfaceGetCurrentTextureStatus::UInt32 begin
    WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal = 1
    WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal = 2
    WGPUSurfaceGetCurrentTextureStatus_Timeout = 3
    WGPUSurfaceGetCurrentTextureStatus_Outdated = 4
    WGPUSurfaceGetCurrentTextureStatus_Lost = 5
    WGPUSurfaceGetCurrentTextureStatus_Error = 6
    WGPUSurfaceGetCurrentTextureStatus_Force32 = 2147483647
end

"""
    WGPUSurfaceTexture

Queried each frame from a WGPUSurface to get a WGPUTexture to render to along with some metadata. See Surface-Presenting for more details.

Default values can be set using WGPU_SURFACE_TEXTURE_INIT as initializer.
"""
struct WGPUSurfaceTexture
    nextInChain::Ptr{WGPUChainedStruct}
    texture::WGPUTexture
    status::WGPUSurfaceGetCurrentTextureStatus
end

"""
    WGPUTexelCopyBufferLayout

Default values can be set using WGPU_TEXEL_COPY_BUFFER_LAYOUT_INIT as initializer.
"""
struct WGPUTexelCopyBufferLayout
    offset::UInt64
    bytesPerRow::UInt32
    rowsPerImage::UInt32
end

@cenum WGPUTextureSampleType::UInt32 begin
    WGPUTextureSampleType_BindingNotUsed = 0
    WGPUTextureSampleType_Undefined = 1
    WGPUTextureSampleType_Float = 2
    WGPUTextureSampleType_UnfilterableFloat = 3
    WGPUTextureSampleType_Depth = 4
    WGPUTextureSampleType_Sint = 5
    WGPUTextureSampleType_Uint = 6
    WGPUTextureSampleType_Force32 = 2147483647
end

"""
    WGPUTextureBindingLayout

Default values can be set using WGPU_TEXTURE_BINDING_LAYOUT_INIT as initializer.
"""
struct WGPUTextureBindingLayout
    nextInChain::Ptr{WGPUChainedStruct}
    sampleType::WGPUTextureSampleType
    viewDimension::WGPUTextureViewDimension
    multisampled::WGPUBool
end

"""
    WGPUTextureBindingViewDimension

Note: While Compatibility Mode is optional to implement, this extension struct is required to be accepted (but per the WebGPU spec, its contents are ignored on devices that have the WGPUFeatureName_CoreFeaturesAndLimits feature).

Default values can be set using WGPU_TEXTURE_BINDING_VIEW_DIMENSION_INIT as initializer.
"""
struct WGPUTextureBindingViewDimension
    chain::WGPUChainedStruct
    textureBindingViewDimension::WGPUTextureViewDimension
end

@cenum WGPUComponentSwizzle::UInt32 begin
    WGPUComponentSwizzle_Undefined = 0
    WGPUComponentSwizzle_Zero = 1
    WGPUComponentSwizzle_One = 2
    WGPUComponentSwizzle_R = 3
    WGPUComponentSwizzle_G = 4
    WGPUComponentSwizzle_B = 5
    WGPUComponentSwizzle_A = 6
    WGPUComponentSwizzle_Force32 = 2147483647
end

"""
    WGPUTextureComponentSwizzle

When accessed by a shader, the red/green/blue/alpha channels are replaced by the value corresponding to the component specified in r, g, b, and a, respectively unlike the JS API which uses a string of length four, with each character mapping to the texture view's red/green/blue/alpha channels.

Default values can be set using WGPU_TEXTURE_COMPONENT_SWIZZLE_INIT as initializer.
"""
struct WGPUTextureComponentSwizzle
    r::WGPUComponentSwizzle
    g::WGPUComponentSwizzle
    b::WGPUComponentSwizzle
    a::WGPUComponentSwizzle
end

@cenum WGPUVertexFormat::UInt32 begin
    WGPUVertexFormat_Uint8 = 1
    WGPUVertexFormat_Uint8x2 = 2
    WGPUVertexFormat_Uint8x4 = 3
    WGPUVertexFormat_Sint8 = 4
    WGPUVertexFormat_Sint8x2 = 5
    WGPUVertexFormat_Sint8x4 = 6
    WGPUVertexFormat_Unorm8 = 7
    WGPUVertexFormat_Unorm8x2 = 8
    WGPUVertexFormat_Unorm8x4 = 9
    WGPUVertexFormat_Snorm8 = 10
    WGPUVertexFormat_Snorm8x2 = 11
    WGPUVertexFormat_Snorm8x4 = 12
    WGPUVertexFormat_Uint16 = 13
    WGPUVertexFormat_Uint16x2 = 14
    WGPUVertexFormat_Uint16x4 = 15
    WGPUVertexFormat_Sint16 = 16
    WGPUVertexFormat_Sint16x2 = 17
    WGPUVertexFormat_Sint16x4 = 18
    WGPUVertexFormat_Unorm16 = 19
    WGPUVertexFormat_Unorm16x2 = 20
    WGPUVertexFormat_Unorm16x4 = 21
    WGPUVertexFormat_Snorm16 = 22
    WGPUVertexFormat_Snorm16x2 = 23
    WGPUVertexFormat_Snorm16x4 = 24
    WGPUVertexFormat_Float16 = 25
    WGPUVertexFormat_Float16x2 = 26
    WGPUVertexFormat_Float16x4 = 27
    WGPUVertexFormat_Float32 = 28
    WGPUVertexFormat_Float32x2 = 29
    WGPUVertexFormat_Float32x3 = 30
    WGPUVertexFormat_Float32x4 = 31
    WGPUVertexFormat_Uint32 = 32
    WGPUVertexFormat_Uint32x2 = 33
    WGPUVertexFormat_Uint32x3 = 34
    WGPUVertexFormat_Uint32x4 = 35
    WGPUVertexFormat_Sint32 = 36
    WGPUVertexFormat_Sint32x2 = 37
    WGPUVertexFormat_Sint32x3 = 38
    WGPUVertexFormat_Sint32x4 = 39
    WGPUVertexFormat_Unorm10_10_10_2 = 40
    WGPUVertexFormat_Unorm8x4BGRA = 41
    WGPUVertexFormat_Force32 = 2147483647
end

"""
    WGPUVertexAttribute

Default values can be set using WGPU_VERTEX_ATTRIBUTE_INIT as initializer.
"""
struct WGPUVertexAttribute
    nextInChain::Ptr{WGPUChainedStruct}
    format::WGPUVertexFormat
    offset::UInt64
    shaderLocation::UInt32
end

mutable struct WGPUBufferImpl end

const WGPUBuffer = Ptr{WGPUBufferImpl}

mutable struct WGPUSamplerImpl end

const WGPUSampler = Ptr{WGPUSamplerImpl}

"""
    WGPUBindGroupEntry

Default values can be set using WGPU_BIND_GROUP_ENTRY_INIT as initializer.
"""
struct WGPUBindGroupEntry
    nextInChain::Ptr{WGPUChainedStruct}
    binding::UInt32
    buffer::WGPUBuffer
    offset::UInt64
    size::UInt64
    sampler::WGPUSampler
    textureView::WGPUTextureView
end

"""
For reserved non-standard bitflag values, see BitflagRegistry.
"""
const WGPUShaderStage = WGPUFlags

"""
    WGPUBindGroupLayoutEntry

Default values can be set using WGPU_BIND_GROUP_LAYOUT_ENTRY_INIT as initializer.
"""
struct WGPUBindGroupLayoutEntry
    nextInChain::Ptr{WGPUChainedStruct}
    binding::UInt32
    visibility::WGPUShaderStage
    bindingArraySize::UInt32
    buffer::WGPUBufferBindingLayout
    sampler::WGPUSamplerBindingLayout
    texture::WGPUTextureBindingLayout
    storageTexture::WGPUStorageTextureBindingLayout
end

"""
    WGPUBlendState

Default values can be set using WGPU_BLEND_STATE_INIT as initializer.
"""
struct WGPUBlendState
    color::WGPUBlendComponent
    alpha::WGPUBlendComponent
end

"""
    WGPUCompilationInfo

This is an ImplementationAllocatedStructChain root. Arbitrary chains must be handled gracefully by the application!

Default values can be set using WGPU_COMPILATION_INFO_INIT as initializer.
"""
struct WGPUCompilationInfo
    nextInChain::Ptr{WGPUChainedStruct}
    messageCount::Csize_t
    messages::Ptr{WGPUCompilationMessage}
end

"""
    WGPUComputePassDescriptor

Default values can be set using WGPU_COMPUTE_PASS_DESCRIPTOR_INIT as initializer.
"""
struct WGPUComputePassDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    timestampWrites::Ptr{WGPUPassTimestampWrites}
end

mutable struct WGPUShaderModuleImpl end

const WGPUShaderModule = Ptr{WGPUShaderModuleImpl}

"""
    WGPUComputeState

Default values can be set using WGPU_COMPUTE_STATE_INIT as initializer.
"""
struct WGPUComputeState
    nextInChain::Ptr{WGPUChainedStruct}
    _module::WGPUShaderModule
    entryPoint::WGPUStringView
    constantCount::Csize_t
    constants::Ptr{WGPUConstantEntry}
end

@cenum WGPUOptionalBool::UInt32 begin
    WGPUOptionalBool_False = 0
    WGPUOptionalBool_True = 1
    WGPUOptionalBool_Undefined = 2
    WGPUOptionalBool_Force32 = 2147483647
end

"""
    WGPUDepthStencilState

Default values can be set using WGPU_DEPTH_STENCIL_STATE_INIT as initializer.
"""
struct WGPUDepthStencilState
    nextInChain::Ptr{WGPUChainedStruct}
    format::WGPUTextureFormat
    depthWriteEnabled::WGPUOptionalBool
    depthCompare::WGPUCompareFunction
    stencilFront::WGPUStencilFaceState
    stencilBack::WGPUStencilFaceState
    stencilReadMask::UInt32
    stencilWriteMask::UInt32
    depthBias::Int32
    depthBiasSlopeScale::Cfloat
    depthBiasClamp::Cfloat
end

"""
    WGPUFutureWaitInfo

Struct holding a future to wait on, and a `completed` boolean flag.

Default values can be set using WGPU_FUTURE_WAIT_INFO_INIT as initializer.
"""
struct WGPUFutureWaitInfo
    future::WGPUFuture
    completed::WGPUBool
end

"""
    WGPUInstanceDescriptor

Default values can be set using WGPU_INSTANCE_DESCRIPTOR_INIT as initializer.
"""
struct WGPUInstanceDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    requiredFeatureCount::Csize_t
    requiredFeatures::Ptr{WGPUInstanceFeatureName}
    requiredLimits::Ptr{WGPUInstanceLimits}
end

"""
    WGPULimits

Default values can be set using WGPU_LIMITS_INIT as initializer.
"""
struct WGPULimits
    nextInChain::Ptr{WGPUChainedStruct}
    maxTextureDimension1D::UInt32
    maxTextureDimension2D::UInt32
    maxTextureDimension3D::UInt32
    maxTextureArrayLayers::UInt32
    maxBindGroups::UInt32
    maxBindGroupsPlusVertexBuffers::UInt32
    maxBindingsPerBindGroup::UInt32
    maxDynamicUniformBuffersPerPipelineLayout::UInt32
    maxDynamicStorageBuffersPerPipelineLayout::UInt32
    maxSampledTexturesPerShaderStage::UInt32
    maxSamplersPerShaderStage::UInt32
    maxStorageBuffersPerShaderStage::UInt32
    maxStorageTexturesPerShaderStage::UInt32
    maxUniformBuffersPerShaderStage::UInt32
    maxUniformBufferBindingSize::UInt64
    maxStorageBufferBindingSize::UInt64
    minUniformBufferOffsetAlignment::UInt32
    minStorageBufferOffsetAlignment::UInt32
    maxVertexBuffers::UInt32
    maxBufferSize::UInt64
    maxVertexAttributes::UInt32
    maxVertexBufferArrayStride::UInt32
    maxInterStageShaderVariables::UInt32
    maxColorAttachments::UInt32
    maxColorAttachmentBytesPerSample::UInt32
    maxComputeWorkgroupStorageSize::UInt32
    maxComputeInvocationsPerWorkgroup::UInt32
    maxComputeWorkgroupSizeX::UInt32
    maxComputeWorkgroupSizeY::UInt32
    maxComputeWorkgroupSizeZ::UInt32
    maxComputeWorkgroupsPerDimension::UInt32
    maxImmediateSize::UInt32
end

"""
    WGPURenderPassColorAttachment

Default values can be set using WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT as initializer.
"""
struct WGPURenderPassColorAttachment
    nextInChain::Ptr{WGPUChainedStruct}
    view::WGPUTextureView
    depthSlice::UInt32
    resolveTarget::WGPUTextureView
    loadOp::WGPULoadOp
    storeOp::WGPUStoreOp
    clearValue::WGPUColor
end

"""
    WGPUFeatureLevel

See WGPURequestAdapterOptions::featureLevel.
"""
@cenum WGPUFeatureLevel::UInt32 begin
    WGPUFeatureLevel_Undefined = 0
    WGPUFeatureLevel_Compatibility = 1
    WGPUFeatureLevel_Core = 2
    WGPUFeatureLevel_Force32 = 2147483647
end

@cenum WGPUPowerPreference::UInt32 begin
    WGPUPowerPreference_Undefined = 0
    WGPUPowerPreference_LowPower = 1
    WGPUPowerPreference_HighPerformance = 2
    WGPUPowerPreference_Force32 = 2147483647
end

mutable struct WGPUSurfaceImpl end

"""
An object used to continuously present image data to the user, see Surfaces for more details.
"""
const WGPUSurface = Ptr{WGPUSurfaceImpl}

"""
    WGPURequestAdapterOptions

Default values can be set using WGPU_REQUEST_ADAPTER_OPTIONS_INIT as initializer.
"""
struct WGPURequestAdapterOptions
    nextInChain::Ptr{WGPUChainedStruct}
    featureLevel::WGPUFeatureLevel
    powerPreference::WGPUPowerPreference
    forceFallbackAdapter::WGPUBool
    backendType::WGPUBackendType
    compatibleSurface::WGPUSurface
end

"""
    WGPUShaderModuleDescriptor

Default values can be set using WGPU_SHADER_MODULE_DESCRIPTOR_INIT as initializer.
"""
struct WGPUShaderModuleDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
end

"""
    WGPUSurfaceDescriptor

The root descriptor for the creation of an WGPUSurface with wgpuInstanceCreateSurface. It isn't sufficient by itself and must have one of the `WGPUSurfaceSource*` in its chain. See Surface-Creation for more details.

Default values can be set using WGPU_SURFACE_DESCRIPTOR_INIT as initializer.
"""
struct WGPUSurfaceDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
end

"""
    WGPUTexelCopyBufferInfo

Default values can be set using WGPU_TEXEL_COPY_BUFFER_INFO_INIT as initializer.
"""
struct WGPUTexelCopyBufferInfo
    layout::WGPUTexelCopyBufferLayout
    buffer::WGPUBuffer
end

@cenum WGPUTextureAspect::UInt32 begin
    WGPUTextureAspect_Undefined = 0
    WGPUTextureAspect_All = 1
    WGPUTextureAspect_StencilOnly = 2
    WGPUTextureAspect_DepthOnly = 3
    WGPUTextureAspect_Force32 = 2147483647
end

"""
    WGPUTexelCopyTextureInfo

Default values can be set using WGPU_TEXEL_COPY_TEXTURE_INFO_INIT as initializer.
"""
struct WGPUTexelCopyTextureInfo
    texture::WGPUTexture
    mipLevel::UInt32
    origin::WGPUOrigin3D
    aspect::WGPUTextureAspect
end

"""
    WGPUTextureComponentSwizzleDescriptor

Default values can be set using WGPU_TEXTURE_COMPONENT_SWIZZLE_DESCRIPTOR_INIT as initializer.
"""
struct WGPUTextureComponentSwizzleDescriptor
    chain::WGPUChainedStruct
    swizzle::WGPUTextureComponentSwizzle
end

@cenum WGPUTextureDimension::UInt32 begin
    WGPUTextureDimension_Undefined = 0
    WGPUTextureDimension_1D = 1
    WGPUTextureDimension_2D = 2
    WGPUTextureDimension_3D = 3
    WGPUTextureDimension_Force32 = 2147483647
end

"""
    WGPUTextureDescriptor

Default values can be set using WGPU_TEXTURE_DESCRIPTOR_INIT as initializer.
"""
struct WGPUTextureDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    usage::WGPUTextureUsage
    dimension::WGPUTextureDimension
    size::WGPUExtent3D
    format::WGPUTextureFormat
    mipLevelCount::UInt32
    sampleCount::UInt32
    viewFormatCount::Csize_t
    viewFormats::Ptr{WGPUTextureFormat}
end

@cenum WGPUVertexStepMode::UInt32 begin
    WGPUVertexStepMode_Undefined = 0
    WGPUVertexStepMode_Vertex = 1
    WGPUVertexStepMode_Instance = 2
    WGPUVertexStepMode_Force32 = 2147483647
end

"""
    WGPUVertexBufferLayout

If `attributes` is empty *and* `stepMode` is WGPUVertexStepMode_Undefined, indicates a "hole" in the parent WGPUVertexState `buffers` array, with behavior equivalent to `null` in the JS API.

If `attributes` is empty but `stepMode` is *not* WGPUVertexStepMode_Undefined, indicates a vertex buffer with no attributes, with behavior equivalent to `{ attributes: [] }` in the JS API. (TODO: If the JS API changes not to distinguish these cases, then this distinction doesn't matter and we can remove this documentation.)

If `stepMode` is WGPUVertexStepMode_Undefined but `attributes` is *not* empty, `stepMode` [defaults](SentinelValues) to WGPUVertexStepMode_Vertex.

Default values can be set using WGPU_VERTEX_BUFFER_LAYOUT_INIT as initializer.
"""
struct WGPUVertexBufferLayout
    nextInChain::Ptr{WGPUChainedStruct}
    stepMode::WGPUVertexStepMode
    arrayStride::UInt64
    attributeCount::Csize_t
    attributes::Ptr{WGPUVertexAttribute}
end

"""
    WGPUBindGroupDescriptor

Default values can be set using WGPU_BIND_GROUP_DESCRIPTOR_INIT as initializer.
"""
struct WGPUBindGroupDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    layout::WGPUBindGroupLayout
    entryCount::Csize_t
    entries::Ptr{WGPUBindGroupEntry}
end

"""
    WGPUBindGroupLayoutDescriptor

Default values can be set using WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT as initializer.
"""
struct WGPUBindGroupLayoutDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    entryCount::Csize_t
    entries::Ptr{WGPUBindGroupLayoutEntry}
end

"""
For reserved non-standard bitflag values, see BitflagRegistry.
"""
const WGPUColorWriteMask = WGPUFlags

"""
    WGPUColorTargetState

Default values can be set using WGPU_COLOR_TARGET_STATE_INIT as initializer.
"""
struct WGPUColorTargetState
    nextInChain::Ptr{WGPUChainedStruct}
    format::WGPUTextureFormat
    blend::Ptr{WGPUBlendState}
    writeMask::WGPUColorWriteMask
end

mutable struct WGPUPipelineLayoutImpl end

const WGPUPipelineLayout = Ptr{WGPUPipelineLayoutImpl}

"""
    WGPUComputePipelineDescriptor

Default values can be set using WGPU_COMPUTE_PIPELINE_DESCRIPTOR_INIT as initializer.
"""
struct WGPUComputePipelineDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    layout::WGPUPipelineLayout
    compute::WGPUComputeState
end

"""
    WGPUDeviceDescriptor

Default values can be set using WGPU_DEVICE_DESCRIPTOR_INIT as initializer.
"""
struct WGPUDeviceDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    requiredFeatureCount::Csize_t
    requiredFeatures::Ptr{WGPUFeatureName}
    requiredLimits::Ptr{WGPULimits}
    defaultQueue::WGPUQueueDescriptor
    deviceLostCallbackInfo::WGPUDeviceLostCallbackInfo
    uncapturedErrorCallbackInfo::WGPUUncapturedErrorCallbackInfo
end

"""
    WGPURenderPassDescriptor

Default values can be set using WGPU_RENDER_PASS_DESCRIPTOR_INIT as initializer.
"""
struct WGPURenderPassDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    colorAttachmentCount::Csize_t
    colorAttachments::Ptr{WGPURenderPassColorAttachment}
    depthStencilAttachment::Ptr{WGPURenderPassDepthStencilAttachment}
    occlusionQuerySet::WGPUQuerySet
    timestampWrites::Ptr{WGPUPassTimestampWrites}
end

"""
    WGPUTextureViewDescriptor

Default values can be set using WGPU_TEXTURE_VIEW_DESCRIPTOR_INIT as initializer.
"""
struct WGPUTextureViewDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    format::WGPUTextureFormat
    dimension::WGPUTextureViewDimension
    baseMipLevel::UInt32
    mipLevelCount::UInt32
    baseArrayLayer::UInt32
    arrayLayerCount::UInt32
    aspect::WGPUTextureAspect
    usage::WGPUTextureUsage
end

"""
    WGPUVertexState

Default values can be set using WGPU_VERTEX_STATE_INIT as initializer.
"""
struct WGPUVertexState
    nextInChain::Ptr{WGPUChainedStruct}
    _module::WGPUShaderModule
    entryPoint::WGPUStringView
    constantCount::Csize_t
    constants::Ptr{WGPUConstantEntry}
    bufferCount::Csize_t
    buffers::Ptr{WGPUVertexBufferLayout}
end

"""
    WGPUFragmentState

Default values can be set using WGPU_FRAGMENT_STATE_INIT as initializer.
"""
struct WGPUFragmentState
    nextInChain::Ptr{WGPUChainedStruct}
    _module::WGPUShaderModule
    entryPoint::WGPUStringView
    constantCount::Csize_t
    constants::Ptr{WGPUConstantEntry}
    targetCount::Csize_t
    targets::Ptr{WGPUColorTargetState}
end

"""
    WGPURenderPipelineDescriptor

Default values can be set using WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT as initializer.
"""
struct WGPURenderPipelineDescriptor
    nextInChain::Ptr{WGPUChainedStruct}
    label::WGPUStringView
    layout::WGPUPipelineLayout
    vertex::WGPUVertexState
    primitive::WGPUPrimitiveState
    depthStencil::Ptr{WGPUDepthStencilState}
    multisample::WGPUMultisampleState
    fragment::Ptr{WGPUFragmentState}
end

mutable struct WGPUAdapterImpl end

"""
` Objects Objects`

Opaque, non-dispatchable handles to WebGPU objects.

@{
"""
const WGPUAdapter = Ptr{WGPUAdapterImpl}

mutable struct WGPUBindGroupImpl end

const WGPUBindGroup = Ptr{WGPUBindGroupImpl}

mutable struct WGPUCommandBufferImpl end

const WGPUCommandBuffer = Ptr{WGPUCommandBufferImpl}

mutable struct WGPUCommandEncoderImpl end

const WGPUCommandEncoder = Ptr{WGPUCommandEncoderImpl}

mutable struct WGPUComputePassEncoderImpl end

const WGPUComputePassEncoder = Ptr{WGPUComputePassEncoderImpl}

mutable struct WGPUComputePipelineImpl end

const WGPUComputePipeline = Ptr{WGPUComputePipelineImpl}

mutable struct WGPUInstanceImpl end

const WGPUInstance = Ptr{WGPUInstanceImpl}

mutable struct WGPUQueueImpl end

const WGPUQueue = Ptr{WGPUQueueImpl}

mutable struct WGPURenderBundleImpl end

const WGPURenderBundle = Ptr{WGPURenderBundleImpl}

mutable struct WGPURenderBundleEncoderImpl end

const WGPURenderBundleEncoder = Ptr{WGPURenderBundleEncoderImpl}

mutable struct WGPURenderPassEncoderImpl end

const WGPURenderPassEncoder = Ptr{WGPURenderPassEncoderImpl}

mutable struct WGPURenderPipelineImpl end

const WGPURenderPipeline = Ptr{WGPURenderPipelineImpl}

@cenum WGPUBufferMapState::UInt32 begin
    WGPUBufferMapState_Unmapped = 1
    WGPUBufferMapState_Pending = 2
    WGPUBufferMapState_Mapped = 3
    WGPUBufferMapState_Force32 = 2147483647
end

@cenum WGPUCompilationInfoRequestStatus::UInt32 begin
    WGPUCompilationInfoRequestStatus_Success = 1
    WGPUCompilationInfoRequestStatus_CallbackCancelled = 2
    WGPUCompilationInfoRequestStatus_Force32 = 2147483647
end

@cenum WGPUCreatePipelineAsyncStatus::UInt32 begin
    WGPUCreatePipelineAsyncStatus_Success = 1
    WGPUCreatePipelineAsyncStatus_CallbackCancelled = 2
    WGPUCreatePipelineAsyncStatus_ValidationError = 3
    WGPUCreatePipelineAsyncStatus_InternalError = 4
    WGPUCreatePipelineAsyncStatus_Force32 = 2147483647
end

@cenum WGPUDeviceLostReason::UInt32 begin
    WGPUDeviceLostReason_Unknown = 1
    WGPUDeviceLostReason_Destroyed = 2
    WGPUDeviceLostReason_CallbackCancelled = 3
    WGPUDeviceLostReason_FailedCreation = 4
    WGPUDeviceLostReason_Force32 = 2147483647
end

@cenum WGPUErrorFilter::UInt32 begin
    WGPUErrorFilter_Validation = 1
    WGPUErrorFilter_OutOfMemory = 2
    WGPUErrorFilter_Internal = 3
    WGPUErrorFilter_Force32 = 2147483647
end

@cenum WGPUErrorType::UInt32 begin
    WGPUErrorType_NoError = 1
    WGPUErrorType_Validation = 2
    WGPUErrorType_OutOfMemory = 3
    WGPUErrorType_Internal = 4
    WGPUErrorType_Unknown = 5
    WGPUErrorType_Force32 = 2147483647
end

@cenum WGPUMapAsyncStatus::UInt32 begin
    WGPUMapAsyncStatus_Success = 1
    WGPUMapAsyncStatus_CallbackCancelled = 2
    WGPUMapAsyncStatus_Error = 3
    WGPUMapAsyncStatus_Aborted = 4
    WGPUMapAsyncStatus_Force32 = 2147483647
end

@cenum WGPUPopErrorScopeStatus::UInt32 begin
    WGPUPopErrorScopeStatus_Success = 1
    WGPUPopErrorScopeStatus_CallbackCancelled = 2
    WGPUPopErrorScopeStatus_Error = 3
    WGPUPopErrorScopeStatus_Force32 = 2147483647
end

@cenum WGPUQueueWorkDoneStatus::UInt32 begin
    WGPUQueueWorkDoneStatus_Success = 1
    WGPUQueueWorkDoneStatus_CallbackCancelled = 2
    WGPUQueueWorkDoneStatus_Error = 3
    WGPUQueueWorkDoneStatus_Force32 = 2147483647
end

@cenum WGPURequestAdapterStatus::UInt32 begin
    WGPURequestAdapterStatus_Success = 1
    WGPURequestAdapterStatus_CallbackCancelled = 2
    WGPURequestAdapterStatus_Unavailable = 3
    WGPURequestAdapterStatus_Error = 4
    WGPURequestAdapterStatus_Force32 = 2147483647
end

@cenum WGPURequestDeviceStatus::UInt32 begin
    WGPURequestDeviceStatus_Success = 1
    WGPURequestDeviceStatus_CallbackCancelled = 2
    WGPURequestDeviceStatus_Error = 3
    WGPURequestDeviceStatus_Force32 = 2147483647
end

"""
    WGPUStatus

Status code returned (synchronously) from many operations. Generally indicates an invalid input like an unknown enum value or OutStructChainError. Read the function's documentation for specific error conditions.
"""
@cenum WGPUStatus::UInt32 begin
    WGPUStatus_Success = 1
    WGPUStatus_Error = 2
    WGPUStatus_Force32 = 2147483647
end

"""
    WGPUWaitStatus

Status returned from a call to ::[`wgpuInstanceWaitAny`](@ref).
"""
@cenum WGPUWaitStatus::UInt32 begin
    WGPUWaitStatus_Success = 1
    WGPUWaitStatus_TimedOut = 2
    WGPUWaitStatus_Error = 3
    WGPUWaitStatus_Force32 = 2147483647
end

"""
For reserved non-standard bitflag values, see BitflagRegistry.
"""
const WGPUMapMode = WGPUFlags

# typedef void ( * WGPUProc ) ( void )
"""
@}
"""
const WGPUProc = Ptr{Cvoid}

# typedef WGPUInstance ( * WGPUProcCreateInstance ) ( WGPU_NULLABLE WGPUInstanceDescriptor const * descriptor )
"""
Proc pointer type for wgpuCreateInstance: > wgpuCreateInstance
"""
const WGPUProcCreateInstance = Ptr{Cvoid}

# typedef void ( * WGPUProcGetInstanceFeatures ) ( WGPUSupportedInstanceFeatures * features )
"""
Proc pointer type for wgpuGetInstanceFeatures: > wgpuGetInstanceFeatures
"""
const WGPUProcGetInstanceFeatures = Ptr{Cvoid}

# typedef WGPUStatus ( * WGPUProcGetInstanceLimits ) ( WGPUInstanceLimits * limits )
"""
Proc pointer type for wgpuGetInstanceLimits: > wgpuGetInstanceLimits
"""
const WGPUProcGetInstanceLimits = Ptr{Cvoid}

# typedef WGPUBool ( * WGPUProcHasInstanceFeature ) ( WGPUInstanceFeatureName feature )
"""
Proc pointer type for wgpuHasInstanceFeature: > wgpuHasInstanceFeature
"""
const WGPUProcHasInstanceFeature = Ptr{Cvoid}

# typedef WGPUProc ( * WGPUProcGetProcAddress ) ( WGPUStringView procName )
"""
Proc pointer type for wgpuGetProcAddress: > wgpuGetProcAddress
"""
const WGPUProcGetProcAddress = Ptr{Cvoid}

# typedef void ( * WGPUProcAdapterGetFeatures ) ( WGPUAdapter adapter , WGPUSupportedFeatures * features )
"""
Proc pointer type for wgpuAdapterGetFeatures: > wgpuAdapterGetFeatures
"""
const WGPUProcAdapterGetFeatures = Ptr{Cvoid}

# typedef WGPUStatus ( * WGPUProcAdapterGetInfo ) ( WGPUAdapter adapter , WGPUAdapterInfo * info )
"""
Proc pointer type for wgpuAdapterGetInfo: > wgpuAdapterGetInfo
"""
const WGPUProcAdapterGetInfo = Ptr{Cvoid}

# typedef WGPUStatus ( * WGPUProcAdapterGetLimits ) ( WGPUAdapter adapter , WGPULimits * limits )
"""
Proc pointer type for wgpuAdapterGetLimits: > wgpuAdapterGetLimits
"""
const WGPUProcAdapterGetLimits = Ptr{Cvoid}

# typedef WGPUBool ( * WGPUProcAdapterHasFeature ) ( WGPUAdapter adapter , WGPUFeatureName feature )
"""
Proc pointer type for wgpuAdapterHasFeature: > wgpuAdapterHasFeature
"""
const WGPUProcAdapterHasFeature = Ptr{Cvoid}

# typedef WGPUFuture ( * WGPUProcAdapterRequestDevice ) ( WGPUAdapter adapter , WGPU_NULLABLE WGPUDeviceDescriptor const * descriptor , WGPURequestDeviceCallbackInfo callbackInfo )
"""
Proc pointer type for wgpuAdapterRequestDevice: > wgpuAdapterRequestDevice
"""
const WGPUProcAdapterRequestDevice = Ptr{Cvoid}

# typedef void ( * WGPUProcAdapterAddRef ) ( WGPUAdapter adapter )
"""
Proc pointer type for wgpuAdapterAddRef: > wgpuAdapterAddRef
"""
const WGPUProcAdapterAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcAdapterRelease ) ( WGPUAdapter adapter )
"""
Proc pointer type for wgpuAdapterRelease: > wgpuAdapterRelease
"""
const WGPUProcAdapterRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcAdapterInfoFreeMembers ) ( WGPUAdapterInfo adapterInfo )
"""
Proc pointer type for wgpuAdapterInfoFreeMembers: > wgpuAdapterInfoFreeMembers
"""
const WGPUProcAdapterInfoFreeMembers = Ptr{Cvoid}

# typedef void ( * WGPUProcBindGroupSetLabel ) ( WGPUBindGroup bindGroup , WGPUStringView label )
"""
Proc pointer type for wgpuBindGroupSetLabel: > wgpuBindGroupSetLabel
"""
const WGPUProcBindGroupSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcBindGroupAddRef ) ( WGPUBindGroup bindGroup )
"""
Proc pointer type for wgpuBindGroupAddRef: > wgpuBindGroupAddRef
"""
const WGPUProcBindGroupAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcBindGroupRelease ) ( WGPUBindGroup bindGroup )
"""
Proc pointer type for wgpuBindGroupRelease: > wgpuBindGroupRelease
"""
const WGPUProcBindGroupRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcBindGroupLayoutSetLabel ) ( WGPUBindGroupLayout bindGroupLayout , WGPUStringView label )
"""
Proc pointer type for wgpuBindGroupLayoutSetLabel: > wgpuBindGroupLayoutSetLabel
"""
const WGPUProcBindGroupLayoutSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcBindGroupLayoutAddRef ) ( WGPUBindGroupLayout bindGroupLayout )
"""
Proc pointer type for wgpuBindGroupLayoutAddRef: > wgpuBindGroupLayoutAddRef
"""
const WGPUProcBindGroupLayoutAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcBindGroupLayoutRelease ) ( WGPUBindGroupLayout bindGroupLayout )
"""
Proc pointer type for wgpuBindGroupLayoutRelease: > wgpuBindGroupLayoutRelease
"""
const WGPUProcBindGroupLayoutRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcBufferDestroy ) ( WGPUBuffer buffer )
"""
Proc pointer type for wgpuBufferDestroy: > wgpuBufferDestroy
"""
const WGPUProcBufferDestroy = Ptr{Cvoid}

# typedef void const * ( * WGPUProcBufferGetConstMappedRange ) ( WGPUBuffer buffer , size_t offset , size_t size )
"""
Proc pointer type for wgpuBufferGetConstMappedRange: > wgpuBufferGetConstMappedRange
"""
const WGPUProcBufferGetConstMappedRange = Ptr{Cvoid}

# typedef void * ( * WGPUProcBufferGetMappedRange ) ( WGPUBuffer buffer , size_t offset , size_t size )
"""
Proc pointer type for wgpuBufferGetMappedRange: > wgpuBufferGetMappedRange
"""
const WGPUProcBufferGetMappedRange = Ptr{Cvoid}

# typedef WGPUBufferMapState ( * WGPUProcBufferGetMapState ) ( WGPUBuffer buffer )
"""
Proc pointer type for wgpuBufferGetMapState: > wgpuBufferGetMapState
"""
const WGPUProcBufferGetMapState = Ptr{Cvoid}

# typedef uint64_t ( * WGPUProcBufferGetSize ) ( WGPUBuffer buffer )
"""
Proc pointer type for wgpuBufferGetSize: > wgpuBufferGetSize
"""
const WGPUProcBufferGetSize = Ptr{Cvoid}

# typedef WGPUBufferUsage ( * WGPUProcBufferGetUsage ) ( WGPUBuffer buffer )
"""
Proc pointer type for wgpuBufferGetUsage: > wgpuBufferGetUsage
"""
const WGPUProcBufferGetUsage = Ptr{Cvoid}

# typedef WGPUFuture ( * WGPUProcBufferMapAsync ) ( WGPUBuffer buffer , WGPUMapMode mode , size_t offset , size_t size , WGPUBufferMapCallbackInfo callbackInfo )
"""
Proc pointer type for wgpuBufferMapAsync: > wgpuBufferMapAsync
"""
const WGPUProcBufferMapAsync = Ptr{Cvoid}

# typedef WGPUStatus ( * WGPUProcBufferReadMappedRange ) ( WGPUBuffer buffer , size_t offset , void * data , size_t size )
"""
Proc pointer type for wgpuBufferReadMappedRange: > wgpuBufferReadMappedRange
"""
const WGPUProcBufferReadMappedRange = Ptr{Cvoid}

# typedef void ( * WGPUProcBufferSetLabel ) ( WGPUBuffer buffer , WGPUStringView label )
"""
Proc pointer type for wgpuBufferSetLabel: > wgpuBufferSetLabel
"""
const WGPUProcBufferSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcBufferUnmap ) ( WGPUBuffer buffer )
"""
Proc pointer type for wgpuBufferUnmap: > wgpuBufferUnmap
"""
const WGPUProcBufferUnmap = Ptr{Cvoid}

# typedef WGPUStatus ( * WGPUProcBufferWriteMappedRange ) ( WGPUBuffer buffer , size_t offset , void const * data , size_t size )
"""
Proc pointer type for wgpuBufferWriteMappedRange: > wgpuBufferWriteMappedRange
"""
const WGPUProcBufferWriteMappedRange = Ptr{Cvoid}

# typedef void ( * WGPUProcBufferAddRef ) ( WGPUBuffer buffer )
"""
Proc pointer type for wgpuBufferAddRef: > wgpuBufferAddRef
"""
const WGPUProcBufferAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcBufferRelease ) ( WGPUBuffer buffer )
"""
Proc pointer type for wgpuBufferRelease: > wgpuBufferRelease
"""
const WGPUProcBufferRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandBufferSetLabel ) ( WGPUCommandBuffer commandBuffer , WGPUStringView label )
"""
Proc pointer type for wgpuCommandBufferSetLabel: > wgpuCommandBufferSetLabel
"""
const WGPUProcCommandBufferSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandBufferAddRef ) ( WGPUCommandBuffer commandBuffer )
"""
Proc pointer type for wgpuCommandBufferAddRef: > wgpuCommandBufferAddRef
"""
const WGPUProcCommandBufferAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandBufferRelease ) ( WGPUCommandBuffer commandBuffer )
"""
Proc pointer type for wgpuCommandBufferRelease: > wgpuCommandBufferRelease
"""
const WGPUProcCommandBufferRelease = Ptr{Cvoid}

# typedef WGPUComputePassEncoder ( * WGPUProcCommandEncoderBeginComputePass ) ( WGPUCommandEncoder commandEncoder , WGPU_NULLABLE WGPUComputePassDescriptor const * descriptor )
"""
Proc pointer type for wgpuCommandEncoderBeginComputePass: > wgpuCommandEncoderBeginComputePass
"""
const WGPUProcCommandEncoderBeginComputePass = Ptr{Cvoid}

# typedef WGPURenderPassEncoder ( * WGPUProcCommandEncoderBeginRenderPass ) ( WGPUCommandEncoder commandEncoder , WGPURenderPassDescriptor const * descriptor )
"""
Proc pointer type for wgpuCommandEncoderBeginRenderPass: > wgpuCommandEncoderBeginRenderPass
"""
const WGPUProcCommandEncoderBeginRenderPass = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderClearBuffer ) ( WGPUCommandEncoder commandEncoder , WGPUBuffer buffer , uint64_t offset , uint64_t size )
"""
Proc pointer type for wgpuCommandEncoderClearBuffer: > wgpuCommandEncoderClearBuffer
"""
const WGPUProcCommandEncoderClearBuffer = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderCopyBufferToBuffer ) ( WGPUCommandEncoder commandEncoder , WGPUBuffer source , uint64_t sourceOffset , WGPUBuffer destination , uint64_t destinationOffset , uint64_t size )
"""
Proc pointer type for wgpuCommandEncoderCopyBufferToBuffer: > wgpuCommandEncoderCopyBufferToBuffer
"""
const WGPUProcCommandEncoderCopyBufferToBuffer = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderCopyBufferToTexture ) ( WGPUCommandEncoder commandEncoder , WGPUTexelCopyBufferInfo const * source , WGPUTexelCopyTextureInfo const * destination , WGPUExtent3D const * copySize )
"""
Proc pointer type for wgpuCommandEncoderCopyBufferToTexture: > wgpuCommandEncoderCopyBufferToTexture
"""
const WGPUProcCommandEncoderCopyBufferToTexture = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderCopyTextureToBuffer ) ( WGPUCommandEncoder commandEncoder , WGPUTexelCopyTextureInfo const * source , WGPUTexelCopyBufferInfo const * destination , WGPUExtent3D const * copySize )
"""
Proc pointer type for wgpuCommandEncoderCopyTextureToBuffer: > wgpuCommandEncoderCopyTextureToBuffer
"""
const WGPUProcCommandEncoderCopyTextureToBuffer = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderCopyTextureToTexture ) ( WGPUCommandEncoder commandEncoder , WGPUTexelCopyTextureInfo const * source , WGPUTexelCopyTextureInfo const * destination , WGPUExtent3D const * copySize )
"""
Proc pointer type for wgpuCommandEncoderCopyTextureToTexture: > wgpuCommandEncoderCopyTextureToTexture
"""
const WGPUProcCommandEncoderCopyTextureToTexture = Ptr{Cvoid}

# typedef WGPUCommandBuffer ( * WGPUProcCommandEncoderFinish ) ( WGPUCommandEncoder commandEncoder , WGPU_NULLABLE WGPUCommandBufferDescriptor const * descriptor )
"""
Proc pointer type for wgpuCommandEncoderFinish: > wgpuCommandEncoderFinish
"""
const WGPUProcCommandEncoderFinish = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderInsertDebugMarker ) ( WGPUCommandEncoder commandEncoder , WGPUStringView markerLabel )
"""
Proc pointer type for wgpuCommandEncoderInsertDebugMarker: > wgpuCommandEncoderInsertDebugMarker
"""
const WGPUProcCommandEncoderInsertDebugMarker = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderPopDebugGroup ) ( WGPUCommandEncoder commandEncoder )
"""
Proc pointer type for wgpuCommandEncoderPopDebugGroup: > wgpuCommandEncoderPopDebugGroup
"""
const WGPUProcCommandEncoderPopDebugGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderPushDebugGroup ) ( WGPUCommandEncoder commandEncoder , WGPUStringView groupLabel )
"""
Proc pointer type for wgpuCommandEncoderPushDebugGroup: > wgpuCommandEncoderPushDebugGroup
"""
const WGPUProcCommandEncoderPushDebugGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderResolveQuerySet ) ( WGPUCommandEncoder commandEncoder , WGPUQuerySet querySet , uint32_t firstQuery , uint32_t queryCount , WGPUBuffer destination , uint64_t destinationOffset )
"""
Proc pointer type for wgpuCommandEncoderResolveQuerySet: > wgpuCommandEncoderResolveQuerySet
"""
const WGPUProcCommandEncoderResolveQuerySet = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderSetLabel ) ( WGPUCommandEncoder commandEncoder , WGPUStringView label )
"""
Proc pointer type for wgpuCommandEncoderSetLabel: > wgpuCommandEncoderSetLabel
"""
const WGPUProcCommandEncoderSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderWriteTimestamp ) ( WGPUCommandEncoder commandEncoder , WGPUQuerySet querySet , uint32_t queryIndex )
"""
Proc pointer type for wgpuCommandEncoderWriteTimestamp: > wgpuCommandEncoderWriteTimestamp
"""
const WGPUProcCommandEncoderWriteTimestamp = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderAddRef ) ( WGPUCommandEncoder commandEncoder )
"""
Proc pointer type for wgpuCommandEncoderAddRef: > wgpuCommandEncoderAddRef
"""
const WGPUProcCommandEncoderAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcCommandEncoderRelease ) ( WGPUCommandEncoder commandEncoder )
"""
Proc pointer type for wgpuCommandEncoderRelease: > wgpuCommandEncoderRelease
"""
const WGPUProcCommandEncoderRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderDispatchWorkgroups ) ( WGPUComputePassEncoder computePassEncoder , uint32_t workgroupCountX , uint32_t workgroupCountY , uint32_t workgroupCountZ )
"""
Proc pointer type for wgpuComputePassEncoderDispatchWorkgroups: > wgpuComputePassEncoderDispatchWorkgroups
"""
const WGPUProcComputePassEncoderDispatchWorkgroups = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderDispatchWorkgroupsIndirect ) ( WGPUComputePassEncoder computePassEncoder , WGPUBuffer indirectBuffer , uint64_t indirectOffset )
"""
Proc pointer type for wgpuComputePassEncoderDispatchWorkgroupsIndirect: > wgpuComputePassEncoderDispatchWorkgroupsIndirect
"""
const WGPUProcComputePassEncoderDispatchWorkgroupsIndirect = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderEnd ) ( WGPUComputePassEncoder computePassEncoder )
"""
Proc pointer type for wgpuComputePassEncoderEnd: > wgpuComputePassEncoderEnd
"""
const WGPUProcComputePassEncoderEnd = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderInsertDebugMarker ) ( WGPUComputePassEncoder computePassEncoder , WGPUStringView markerLabel )
"""
Proc pointer type for wgpuComputePassEncoderInsertDebugMarker: > wgpuComputePassEncoderInsertDebugMarker
"""
const WGPUProcComputePassEncoderInsertDebugMarker = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderPopDebugGroup ) ( WGPUComputePassEncoder computePassEncoder )
"""
Proc pointer type for wgpuComputePassEncoderPopDebugGroup: > wgpuComputePassEncoderPopDebugGroup
"""
const WGPUProcComputePassEncoderPopDebugGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderPushDebugGroup ) ( WGPUComputePassEncoder computePassEncoder , WGPUStringView groupLabel )
"""
Proc pointer type for wgpuComputePassEncoderPushDebugGroup: > wgpuComputePassEncoderPushDebugGroup
"""
const WGPUProcComputePassEncoderPushDebugGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderSetBindGroup ) ( WGPUComputePassEncoder computePassEncoder , uint32_t groupIndex , WGPU_NULLABLE WGPUBindGroup group , size_t dynamicOffsetCount , uint32_t const * dynamicOffsets )
"""
Proc pointer type for wgpuComputePassEncoderSetBindGroup: > wgpuComputePassEncoderSetBindGroup
"""
const WGPUProcComputePassEncoderSetBindGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderSetImmediates ) ( WGPUComputePassEncoder computePassEncoder , uint32_t offset , void const * data , size_t size )
"""
Proc pointer type for wgpuComputePassEncoderSetImmediates: > wgpuComputePassEncoderSetImmediates
"""
const WGPUProcComputePassEncoderSetImmediates = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderSetLabel ) ( WGPUComputePassEncoder computePassEncoder , WGPUStringView label )
"""
Proc pointer type for wgpuComputePassEncoderSetLabel: > wgpuComputePassEncoderSetLabel
"""
const WGPUProcComputePassEncoderSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderSetPipeline ) ( WGPUComputePassEncoder computePassEncoder , WGPUComputePipeline pipeline )
"""
Proc pointer type for wgpuComputePassEncoderSetPipeline: > wgpuComputePassEncoderSetPipeline
"""
const WGPUProcComputePassEncoderSetPipeline = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderAddRef ) ( WGPUComputePassEncoder computePassEncoder )
"""
Proc pointer type for wgpuComputePassEncoderAddRef: > wgpuComputePassEncoderAddRef
"""
const WGPUProcComputePassEncoderAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePassEncoderRelease ) ( WGPUComputePassEncoder computePassEncoder )
"""
Proc pointer type for wgpuComputePassEncoderRelease: > wgpuComputePassEncoderRelease
"""
const WGPUProcComputePassEncoderRelease = Ptr{Cvoid}

# typedef WGPUBindGroupLayout ( * WGPUProcComputePipelineGetBindGroupLayout ) ( WGPUComputePipeline computePipeline , uint32_t groupIndex )
"""
Proc pointer type for wgpuComputePipelineGetBindGroupLayout: > wgpuComputePipelineGetBindGroupLayout
"""
const WGPUProcComputePipelineGetBindGroupLayout = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePipelineSetLabel ) ( WGPUComputePipeline computePipeline , WGPUStringView label )
"""
Proc pointer type for wgpuComputePipelineSetLabel: > wgpuComputePipelineSetLabel
"""
const WGPUProcComputePipelineSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePipelineAddRef ) ( WGPUComputePipeline computePipeline )
"""
Proc pointer type for wgpuComputePipelineAddRef: > wgpuComputePipelineAddRef
"""
const WGPUProcComputePipelineAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcComputePipelineRelease ) ( WGPUComputePipeline computePipeline )
"""
Proc pointer type for wgpuComputePipelineRelease: > wgpuComputePipelineRelease
"""
const WGPUProcComputePipelineRelease = Ptr{Cvoid}

# typedef WGPUBindGroup ( * WGPUProcDeviceCreateBindGroup ) ( WGPUDevice device , WGPUBindGroupDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateBindGroup: > wgpuDeviceCreateBindGroup
"""
const WGPUProcDeviceCreateBindGroup = Ptr{Cvoid}

# typedef WGPUBindGroupLayout ( * WGPUProcDeviceCreateBindGroupLayout ) ( WGPUDevice device , WGPUBindGroupLayoutDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateBindGroupLayout: > wgpuDeviceCreateBindGroupLayout
"""
const WGPUProcDeviceCreateBindGroupLayout = Ptr{Cvoid}

# typedef WGPU_NULLABLE WGPUBuffer ( * WGPUProcDeviceCreateBuffer ) ( WGPUDevice device , WGPUBufferDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateBuffer: > wgpuDeviceCreateBuffer
"""
const WGPUProcDeviceCreateBuffer = Ptr{Cvoid}

# typedef WGPUCommandEncoder ( * WGPUProcDeviceCreateCommandEncoder ) ( WGPUDevice device , WGPU_NULLABLE WGPUCommandEncoderDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateCommandEncoder: > wgpuDeviceCreateCommandEncoder
"""
const WGPUProcDeviceCreateCommandEncoder = Ptr{Cvoid}

# typedef WGPUComputePipeline ( * WGPUProcDeviceCreateComputePipeline ) ( WGPUDevice device , WGPUComputePipelineDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateComputePipeline: > wgpuDeviceCreateComputePipeline
"""
const WGPUProcDeviceCreateComputePipeline = Ptr{Cvoid}

# typedef WGPUFuture ( * WGPUProcDeviceCreateComputePipelineAsync ) ( WGPUDevice device , WGPUComputePipelineDescriptor const * descriptor , WGPUCreateComputePipelineAsyncCallbackInfo callbackInfo )
"""
Proc pointer type for wgpuDeviceCreateComputePipelineAsync: > wgpuDeviceCreateComputePipelineAsync
"""
const WGPUProcDeviceCreateComputePipelineAsync = Ptr{Cvoid}

# typedef WGPUPipelineLayout ( * WGPUProcDeviceCreatePipelineLayout ) ( WGPUDevice device , WGPUPipelineLayoutDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreatePipelineLayout: > wgpuDeviceCreatePipelineLayout
"""
const WGPUProcDeviceCreatePipelineLayout = Ptr{Cvoid}

# typedef WGPUQuerySet ( * WGPUProcDeviceCreateQuerySet ) ( WGPUDevice device , WGPUQuerySetDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateQuerySet: > wgpuDeviceCreateQuerySet
"""
const WGPUProcDeviceCreateQuerySet = Ptr{Cvoid}

# typedef WGPURenderBundleEncoder ( * WGPUProcDeviceCreateRenderBundleEncoder ) ( WGPUDevice device , WGPURenderBundleEncoderDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateRenderBundleEncoder: > wgpuDeviceCreateRenderBundleEncoder
"""
const WGPUProcDeviceCreateRenderBundleEncoder = Ptr{Cvoid}

# typedef WGPURenderPipeline ( * WGPUProcDeviceCreateRenderPipeline ) ( WGPUDevice device , WGPURenderPipelineDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateRenderPipeline: > wgpuDeviceCreateRenderPipeline
"""
const WGPUProcDeviceCreateRenderPipeline = Ptr{Cvoid}

# typedef WGPUFuture ( * WGPUProcDeviceCreateRenderPipelineAsync ) ( WGPUDevice device , WGPURenderPipelineDescriptor const * descriptor , WGPUCreateRenderPipelineAsyncCallbackInfo callbackInfo )
"""
Proc pointer type for wgpuDeviceCreateRenderPipelineAsync: > wgpuDeviceCreateRenderPipelineAsync
"""
const WGPUProcDeviceCreateRenderPipelineAsync = Ptr{Cvoid}

# typedef WGPUSampler ( * WGPUProcDeviceCreateSampler ) ( WGPUDevice device , WGPU_NULLABLE WGPUSamplerDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateSampler: > wgpuDeviceCreateSampler
"""
const WGPUProcDeviceCreateSampler = Ptr{Cvoid}

# typedef WGPUShaderModule ( * WGPUProcDeviceCreateShaderModule ) ( WGPUDevice device , WGPUShaderModuleDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateShaderModule: > wgpuDeviceCreateShaderModule
"""
const WGPUProcDeviceCreateShaderModule = Ptr{Cvoid}

# typedef WGPUTexture ( * WGPUProcDeviceCreateTexture ) ( WGPUDevice device , WGPUTextureDescriptor const * descriptor )
"""
Proc pointer type for wgpuDeviceCreateTexture: > wgpuDeviceCreateTexture
"""
const WGPUProcDeviceCreateTexture = Ptr{Cvoid}

# typedef void ( * WGPUProcDeviceDestroy ) ( WGPUDevice device )
"""
Proc pointer type for wgpuDeviceDestroy: > wgpuDeviceDestroy
"""
const WGPUProcDeviceDestroy = Ptr{Cvoid}

# typedef WGPUStatus ( * WGPUProcDeviceGetAdapterInfo ) ( WGPUDevice device , WGPUAdapterInfo * adapterInfo )
"""
Proc pointer type for wgpuDeviceGetAdapterInfo: > wgpuDeviceGetAdapterInfo
"""
const WGPUProcDeviceGetAdapterInfo = Ptr{Cvoid}

# typedef void ( * WGPUProcDeviceGetFeatures ) ( WGPUDevice device , WGPUSupportedFeatures * features )
"""
Proc pointer type for wgpuDeviceGetFeatures: > wgpuDeviceGetFeatures
"""
const WGPUProcDeviceGetFeatures = Ptr{Cvoid}

# typedef WGPUStatus ( * WGPUProcDeviceGetLimits ) ( WGPUDevice device , WGPULimits * limits )
"""
Proc pointer type for wgpuDeviceGetLimits: > wgpuDeviceGetLimits
"""
const WGPUProcDeviceGetLimits = Ptr{Cvoid}

# typedef WGPUFuture ( * WGPUProcDeviceGetLostFuture ) ( WGPUDevice device )
"""
Proc pointer type for wgpuDeviceGetLostFuture: > wgpuDeviceGetLostFuture
"""
const WGPUProcDeviceGetLostFuture = Ptr{Cvoid}

# typedef WGPUQueue ( * WGPUProcDeviceGetQueue ) ( WGPUDevice device )
"""
Proc pointer type for wgpuDeviceGetQueue: > wgpuDeviceGetQueue
"""
const WGPUProcDeviceGetQueue = Ptr{Cvoid}

# typedef WGPUBool ( * WGPUProcDeviceHasFeature ) ( WGPUDevice device , WGPUFeatureName feature )
"""
Proc pointer type for wgpuDeviceHasFeature: > wgpuDeviceHasFeature
"""
const WGPUProcDeviceHasFeature = Ptr{Cvoid}

# typedef WGPUFuture ( * WGPUProcDevicePopErrorScope ) ( WGPUDevice device , WGPUPopErrorScopeCallbackInfo callbackInfo )
"""
Proc pointer type for wgpuDevicePopErrorScope: > wgpuDevicePopErrorScope
"""
const WGPUProcDevicePopErrorScope = Ptr{Cvoid}

# typedef void ( * WGPUProcDevicePushErrorScope ) ( WGPUDevice device , WGPUErrorFilter filter )
"""
Proc pointer type for wgpuDevicePushErrorScope: > wgpuDevicePushErrorScope
"""
const WGPUProcDevicePushErrorScope = Ptr{Cvoid}

# typedef void ( * WGPUProcDeviceSetLabel ) ( WGPUDevice device , WGPUStringView label )
"""
Proc pointer type for wgpuDeviceSetLabel: > wgpuDeviceSetLabel
"""
const WGPUProcDeviceSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcDeviceAddRef ) ( WGPUDevice device )
"""
Proc pointer type for wgpuDeviceAddRef: > wgpuDeviceAddRef
"""
const WGPUProcDeviceAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcDeviceRelease ) ( WGPUDevice device )
"""
Proc pointer type for wgpuDeviceRelease: > wgpuDeviceRelease
"""
const WGPUProcDeviceRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcExternalTextureSetLabel ) ( WGPUExternalTexture externalTexture , WGPUStringView label )
"""
Proc pointer type for wgpuExternalTextureSetLabel: > wgpuExternalTextureSetLabel
"""
const WGPUProcExternalTextureSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcExternalTextureAddRef ) ( WGPUExternalTexture externalTexture )
"""
Proc pointer type for wgpuExternalTextureAddRef: > wgpuExternalTextureAddRef
"""
const WGPUProcExternalTextureAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcExternalTextureRelease ) ( WGPUExternalTexture externalTexture )
"""
Proc pointer type for wgpuExternalTextureRelease: > wgpuExternalTextureRelease
"""
const WGPUProcExternalTextureRelease = Ptr{Cvoid}

# typedef WGPUSurface ( * WGPUProcInstanceCreateSurface ) ( WGPUInstance instance , WGPUSurfaceDescriptor const * descriptor )
"""
Proc pointer type for wgpuInstanceCreateSurface: > wgpuInstanceCreateSurface
"""
const WGPUProcInstanceCreateSurface = Ptr{Cvoid}

# typedef void ( * WGPUProcInstanceGetWGSLLanguageFeatures ) ( WGPUInstance instance , WGPUSupportedWGSLLanguageFeatures * features )
"""
Proc pointer type for wgpuInstanceGetWGSLLanguageFeatures: > wgpuInstanceGetWGSLLanguageFeatures
"""
const WGPUProcInstanceGetWGSLLanguageFeatures = Ptr{Cvoid}

# typedef WGPUBool ( * WGPUProcInstanceHasWGSLLanguageFeature ) ( WGPUInstance instance , WGPUWGSLLanguageFeatureName feature )
"""
Proc pointer type for wgpuInstanceHasWGSLLanguageFeature: > wgpuInstanceHasWGSLLanguageFeature
"""
const WGPUProcInstanceHasWGSLLanguageFeature = Ptr{Cvoid}

# typedef void ( * WGPUProcInstanceProcessEvents ) ( WGPUInstance instance )
"""
Proc pointer type for wgpuInstanceProcessEvents: > wgpuInstanceProcessEvents
"""
const WGPUProcInstanceProcessEvents = Ptr{Cvoid}

# typedef WGPUFuture ( * WGPUProcInstanceRequestAdapter ) ( WGPUInstance instance , WGPU_NULLABLE WGPURequestAdapterOptions const * options , WGPURequestAdapterCallbackInfo callbackInfo )
"""
Proc pointer type for wgpuInstanceRequestAdapter: > wgpuInstanceRequestAdapter
"""
const WGPUProcInstanceRequestAdapter = Ptr{Cvoid}

# typedef WGPUWaitStatus ( * WGPUProcInstanceWaitAny ) ( WGPUInstance instance , size_t futureCount , WGPU_NULLABLE WGPUFutureWaitInfo * futures , uint64_t timeoutNS )
"""
Proc pointer type for wgpuInstanceWaitAny: > wgpuInstanceWaitAny
"""
const WGPUProcInstanceWaitAny = Ptr{Cvoid}

# typedef void ( * WGPUProcInstanceAddRef ) ( WGPUInstance instance )
"""
Proc pointer type for wgpuInstanceAddRef: > wgpuInstanceAddRef
"""
const WGPUProcInstanceAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcInstanceRelease ) ( WGPUInstance instance )
"""
Proc pointer type for wgpuInstanceRelease: > wgpuInstanceRelease
"""
const WGPUProcInstanceRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcPipelineLayoutSetLabel ) ( WGPUPipelineLayout pipelineLayout , WGPUStringView label )
"""
Proc pointer type for wgpuPipelineLayoutSetLabel: > wgpuPipelineLayoutSetLabel
"""
const WGPUProcPipelineLayoutSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcPipelineLayoutAddRef ) ( WGPUPipelineLayout pipelineLayout )
"""
Proc pointer type for wgpuPipelineLayoutAddRef: > wgpuPipelineLayoutAddRef
"""
const WGPUProcPipelineLayoutAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcPipelineLayoutRelease ) ( WGPUPipelineLayout pipelineLayout )
"""
Proc pointer type for wgpuPipelineLayoutRelease: > wgpuPipelineLayoutRelease
"""
const WGPUProcPipelineLayoutRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcQuerySetDestroy ) ( WGPUQuerySet querySet )
"""
Proc pointer type for wgpuQuerySetDestroy: > wgpuQuerySetDestroy
"""
const WGPUProcQuerySetDestroy = Ptr{Cvoid}

# typedef uint32_t ( * WGPUProcQuerySetGetCount ) ( WGPUQuerySet querySet )
"""
Proc pointer type for wgpuQuerySetGetCount: > wgpuQuerySetGetCount
"""
const WGPUProcQuerySetGetCount = Ptr{Cvoid}

# typedef WGPUQueryType ( * WGPUProcQuerySetGetType ) ( WGPUQuerySet querySet )
"""
Proc pointer type for wgpuQuerySetGetType: > wgpuQuerySetGetType
"""
const WGPUProcQuerySetGetType = Ptr{Cvoid}

# typedef void ( * WGPUProcQuerySetSetLabel ) ( WGPUQuerySet querySet , WGPUStringView label )
"""
Proc pointer type for wgpuQuerySetSetLabel: > wgpuQuerySetSetLabel
"""
const WGPUProcQuerySetSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcQuerySetAddRef ) ( WGPUQuerySet querySet )
"""
Proc pointer type for wgpuQuerySetAddRef: > wgpuQuerySetAddRef
"""
const WGPUProcQuerySetAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcQuerySetRelease ) ( WGPUQuerySet querySet )
"""
Proc pointer type for wgpuQuerySetRelease: > wgpuQuerySetRelease
"""
const WGPUProcQuerySetRelease = Ptr{Cvoid}

# typedef WGPUFuture ( * WGPUProcQueueOnSubmittedWorkDone ) ( WGPUQueue queue , WGPUQueueWorkDoneCallbackInfo callbackInfo )
"""
Proc pointer type for wgpuQueueOnSubmittedWorkDone: > wgpuQueueOnSubmittedWorkDone
"""
const WGPUProcQueueOnSubmittedWorkDone = Ptr{Cvoid}

# typedef void ( * WGPUProcQueueSetLabel ) ( WGPUQueue queue , WGPUStringView label )
"""
Proc pointer type for wgpuQueueSetLabel: > wgpuQueueSetLabel
"""
const WGPUProcQueueSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcQueueSubmit ) ( WGPUQueue queue , size_t commandCount , WGPUCommandBuffer const * commands )
"""
Proc pointer type for wgpuQueueSubmit: > wgpuQueueSubmit
"""
const WGPUProcQueueSubmit = Ptr{Cvoid}

# typedef void ( * WGPUProcQueueWriteBuffer ) ( WGPUQueue queue , WGPUBuffer buffer , uint64_t bufferOffset , void const * data , size_t size )
"""
Proc pointer type for wgpuQueueWriteBuffer: > wgpuQueueWriteBuffer
"""
const WGPUProcQueueWriteBuffer = Ptr{Cvoid}

# typedef void ( * WGPUProcQueueWriteTexture ) ( WGPUQueue queue , WGPUTexelCopyTextureInfo const * destination , void const * data , size_t dataSize , WGPUTexelCopyBufferLayout const * dataLayout , WGPUExtent3D const * writeSize )
"""
Proc pointer type for wgpuQueueWriteTexture: > wgpuQueueWriteTexture
"""
const WGPUProcQueueWriteTexture = Ptr{Cvoid}

# typedef void ( * WGPUProcQueueAddRef ) ( WGPUQueue queue )
"""
Proc pointer type for wgpuQueueAddRef: > wgpuQueueAddRef
"""
const WGPUProcQueueAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcQueueRelease ) ( WGPUQueue queue )
"""
Proc pointer type for wgpuQueueRelease: > wgpuQueueRelease
"""
const WGPUProcQueueRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleSetLabel ) ( WGPURenderBundle renderBundle , WGPUStringView label )
"""
Proc pointer type for wgpuRenderBundleSetLabel: > wgpuRenderBundleSetLabel
"""
const WGPUProcRenderBundleSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleAddRef ) ( WGPURenderBundle renderBundle )
"""
Proc pointer type for wgpuRenderBundleAddRef: > wgpuRenderBundleAddRef
"""
const WGPUProcRenderBundleAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleRelease ) ( WGPURenderBundle renderBundle )
"""
Proc pointer type for wgpuRenderBundleRelease: > wgpuRenderBundleRelease
"""
const WGPUProcRenderBundleRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderDraw ) ( WGPURenderBundleEncoder renderBundleEncoder , uint32_t vertexCount , uint32_t instanceCount , uint32_t firstVertex , uint32_t firstInstance )
"""
Proc pointer type for wgpuRenderBundleEncoderDraw: > wgpuRenderBundleEncoderDraw
"""
const WGPUProcRenderBundleEncoderDraw = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderDrawIndexed ) ( WGPURenderBundleEncoder renderBundleEncoder , uint32_t indexCount , uint32_t instanceCount , uint32_t firstIndex , int32_t baseVertex , uint32_t firstInstance )
"""
Proc pointer type for wgpuRenderBundleEncoderDrawIndexed: > wgpuRenderBundleEncoderDrawIndexed
"""
const WGPUProcRenderBundleEncoderDrawIndexed = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderDrawIndexedIndirect ) ( WGPURenderBundleEncoder renderBundleEncoder , WGPUBuffer indirectBuffer , uint64_t indirectOffset )
"""
Proc pointer type for wgpuRenderBundleEncoderDrawIndexedIndirect: > wgpuRenderBundleEncoderDrawIndexedIndirect
"""
const WGPUProcRenderBundleEncoderDrawIndexedIndirect = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderDrawIndirect ) ( WGPURenderBundleEncoder renderBundleEncoder , WGPUBuffer indirectBuffer , uint64_t indirectOffset )
"""
Proc pointer type for wgpuRenderBundleEncoderDrawIndirect: > wgpuRenderBundleEncoderDrawIndirect
"""
const WGPUProcRenderBundleEncoderDrawIndirect = Ptr{Cvoid}

# typedef WGPURenderBundle ( * WGPUProcRenderBundleEncoderFinish ) ( WGPURenderBundleEncoder renderBundleEncoder , WGPU_NULLABLE WGPURenderBundleDescriptor const * descriptor )
"""
Proc pointer type for wgpuRenderBundleEncoderFinish: > wgpuRenderBundleEncoderFinish
"""
const WGPUProcRenderBundleEncoderFinish = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderInsertDebugMarker ) ( WGPURenderBundleEncoder renderBundleEncoder , WGPUStringView markerLabel )
"""
Proc pointer type for wgpuRenderBundleEncoderInsertDebugMarker: > wgpuRenderBundleEncoderInsertDebugMarker
"""
const WGPUProcRenderBundleEncoderInsertDebugMarker = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderPopDebugGroup ) ( WGPURenderBundleEncoder renderBundleEncoder )
"""
Proc pointer type for wgpuRenderBundleEncoderPopDebugGroup: > wgpuRenderBundleEncoderPopDebugGroup
"""
const WGPUProcRenderBundleEncoderPopDebugGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderPushDebugGroup ) ( WGPURenderBundleEncoder renderBundleEncoder , WGPUStringView groupLabel )
"""
Proc pointer type for wgpuRenderBundleEncoderPushDebugGroup: > wgpuRenderBundleEncoderPushDebugGroup
"""
const WGPUProcRenderBundleEncoderPushDebugGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderSetBindGroup ) ( WGPURenderBundleEncoder renderBundleEncoder , uint32_t groupIndex , WGPU_NULLABLE WGPUBindGroup group , size_t dynamicOffsetCount , uint32_t const * dynamicOffsets )
"""
Proc pointer type for wgpuRenderBundleEncoderSetBindGroup: > wgpuRenderBundleEncoderSetBindGroup
"""
const WGPUProcRenderBundleEncoderSetBindGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderSetImmediates ) ( WGPURenderBundleEncoder renderBundleEncoder , uint32_t offset , void const * data , size_t size )
"""
Proc pointer type for wgpuRenderBundleEncoderSetImmediates: > wgpuRenderBundleEncoderSetImmediates
"""
const WGPUProcRenderBundleEncoderSetImmediates = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderSetIndexBuffer ) ( WGPURenderBundleEncoder renderBundleEncoder , WGPUBuffer buffer , WGPUIndexFormat format , uint64_t offset , uint64_t size )
"""
Proc pointer type for wgpuRenderBundleEncoderSetIndexBuffer: > wgpuRenderBundleEncoderSetIndexBuffer
"""
const WGPUProcRenderBundleEncoderSetIndexBuffer = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderSetLabel ) ( WGPURenderBundleEncoder renderBundleEncoder , WGPUStringView label )
"""
Proc pointer type for wgpuRenderBundleEncoderSetLabel: > wgpuRenderBundleEncoderSetLabel
"""
const WGPUProcRenderBundleEncoderSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderSetPipeline ) ( WGPURenderBundleEncoder renderBundleEncoder , WGPURenderPipeline pipeline )
"""
Proc pointer type for wgpuRenderBundleEncoderSetPipeline: > wgpuRenderBundleEncoderSetPipeline
"""
const WGPUProcRenderBundleEncoderSetPipeline = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderSetVertexBuffer ) ( WGPURenderBundleEncoder renderBundleEncoder , uint32_t slot , WGPU_NULLABLE WGPUBuffer buffer , uint64_t offset , uint64_t size )
"""
Proc pointer type for wgpuRenderBundleEncoderSetVertexBuffer: > wgpuRenderBundleEncoderSetVertexBuffer
"""
const WGPUProcRenderBundleEncoderSetVertexBuffer = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderAddRef ) ( WGPURenderBundleEncoder renderBundleEncoder )
"""
Proc pointer type for wgpuRenderBundleEncoderAddRef: > wgpuRenderBundleEncoderAddRef
"""
const WGPUProcRenderBundleEncoderAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderBundleEncoderRelease ) ( WGPURenderBundleEncoder renderBundleEncoder )
"""
Proc pointer type for wgpuRenderBundleEncoderRelease: > wgpuRenderBundleEncoderRelease
"""
const WGPUProcRenderBundleEncoderRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderBeginOcclusionQuery ) ( WGPURenderPassEncoder renderPassEncoder , uint32_t queryIndex )
"""
Proc pointer type for wgpuRenderPassEncoderBeginOcclusionQuery: > wgpuRenderPassEncoderBeginOcclusionQuery
"""
const WGPUProcRenderPassEncoderBeginOcclusionQuery = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderDraw ) ( WGPURenderPassEncoder renderPassEncoder , uint32_t vertexCount , uint32_t instanceCount , uint32_t firstVertex , uint32_t firstInstance )
"""
Proc pointer type for wgpuRenderPassEncoderDraw: > wgpuRenderPassEncoderDraw
"""
const WGPUProcRenderPassEncoderDraw = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderDrawIndexed ) ( WGPURenderPassEncoder renderPassEncoder , uint32_t indexCount , uint32_t instanceCount , uint32_t firstIndex , int32_t baseVertex , uint32_t firstInstance )
"""
Proc pointer type for wgpuRenderPassEncoderDrawIndexed: > wgpuRenderPassEncoderDrawIndexed
"""
const WGPUProcRenderPassEncoderDrawIndexed = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderDrawIndexedIndirect ) ( WGPURenderPassEncoder renderPassEncoder , WGPUBuffer indirectBuffer , uint64_t indirectOffset )
"""
Proc pointer type for wgpuRenderPassEncoderDrawIndexedIndirect: > wgpuRenderPassEncoderDrawIndexedIndirect
"""
const WGPUProcRenderPassEncoderDrawIndexedIndirect = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderDrawIndirect ) ( WGPURenderPassEncoder renderPassEncoder , WGPUBuffer indirectBuffer , uint64_t indirectOffset )
"""
Proc pointer type for wgpuRenderPassEncoderDrawIndirect: > wgpuRenderPassEncoderDrawIndirect
"""
const WGPUProcRenderPassEncoderDrawIndirect = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderEnd ) ( WGPURenderPassEncoder renderPassEncoder )
"""
Proc pointer type for wgpuRenderPassEncoderEnd: > wgpuRenderPassEncoderEnd
"""
const WGPUProcRenderPassEncoderEnd = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderEndOcclusionQuery ) ( WGPURenderPassEncoder renderPassEncoder )
"""
Proc pointer type for wgpuRenderPassEncoderEndOcclusionQuery: > wgpuRenderPassEncoderEndOcclusionQuery
"""
const WGPUProcRenderPassEncoderEndOcclusionQuery = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderExecuteBundles ) ( WGPURenderPassEncoder renderPassEncoder , size_t bundleCount , WGPURenderBundle const * bundles )
"""
Proc pointer type for wgpuRenderPassEncoderExecuteBundles: > wgpuRenderPassEncoderExecuteBundles
"""
const WGPUProcRenderPassEncoderExecuteBundles = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderInsertDebugMarker ) ( WGPURenderPassEncoder renderPassEncoder , WGPUStringView markerLabel )
"""
Proc pointer type for wgpuRenderPassEncoderInsertDebugMarker: > wgpuRenderPassEncoderInsertDebugMarker
"""
const WGPUProcRenderPassEncoderInsertDebugMarker = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderPopDebugGroup ) ( WGPURenderPassEncoder renderPassEncoder )
"""
Proc pointer type for wgpuRenderPassEncoderPopDebugGroup: > wgpuRenderPassEncoderPopDebugGroup
"""
const WGPUProcRenderPassEncoderPopDebugGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderPushDebugGroup ) ( WGPURenderPassEncoder renderPassEncoder , WGPUStringView groupLabel )
"""
Proc pointer type for wgpuRenderPassEncoderPushDebugGroup: > wgpuRenderPassEncoderPushDebugGroup
"""
const WGPUProcRenderPassEncoderPushDebugGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetBindGroup ) ( WGPURenderPassEncoder renderPassEncoder , uint32_t groupIndex , WGPU_NULLABLE WGPUBindGroup group , size_t dynamicOffsetCount , uint32_t const * dynamicOffsets )
"""
Proc pointer type for wgpuRenderPassEncoderSetBindGroup: > wgpuRenderPassEncoderSetBindGroup
"""
const WGPUProcRenderPassEncoderSetBindGroup = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetBlendConstant ) ( WGPURenderPassEncoder renderPassEncoder , WGPUColor const * color )
"""
Proc pointer type for wgpuRenderPassEncoderSetBlendConstant: > wgpuRenderPassEncoderSetBlendConstant
"""
const WGPUProcRenderPassEncoderSetBlendConstant = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetImmediates ) ( WGPURenderPassEncoder renderPassEncoder , uint32_t offset , void const * data , size_t size )
"""
Proc pointer type for wgpuRenderPassEncoderSetImmediates: > wgpuRenderPassEncoderSetImmediates
"""
const WGPUProcRenderPassEncoderSetImmediates = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetIndexBuffer ) ( WGPURenderPassEncoder renderPassEncoder , WGPUBuffer buffer , WGPUIndexFormat format , uint64_t offset , uint64_t size )
"""
Proc pointer type for wgpuRenderPassEncoderSetIndexBuffer: > wgpuRenderPassEncoderSetIndexBuffer
"""
const WGPUProcRenderPassEncoderSetIndexBuffer = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetLabel ) ( WGPURenderPassEncoder renderPassEncoder , WGPUStringView label )
"""
Proc pointer type for wgpuRenderPassEncoderSetLabel: > wgpuRenderPassEncoderSetLabel
"""
const WGPUProcRenderPassEncoderSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetPipeline ) ( WGPURenderPassEncoder renderPassEncoder , WGPURenderPipeline pipeline )
"""
Proc pointer type for wgpuRenderPassEncoderSetPipeline: > wgpuRenderPassEncoderSetPipeline
"""
const WGPUProcRenderPassEncoderSetPipeline = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetScissorRect ) ( WGPURenderPassEncoder renderPassEncoder , uint32_t x , uint32_t y , uint32_t width , uint32_t height )
"""
Proc pointer type for wgpuRenderPassEncoderSetScissorRect: > wgpuRenderPassEncoderSetScissorRect
"""
const WGPUProcRenderPassEncoderSetScissorRect = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetStencilReference ) ( WGPURenderPassEncoder renderPassEncoder , uint32_t reference )
"""
Proc pointer type for wgpuRenderPassEncoderSetStencilReference: > wgpuRenderPassEncoderSetStencilReference
"""
const WGPUProcRenderPassEncoderSetStencilReference = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetVertexBuffer ) ( WGPURenderPassEncoder renderPassEncoder , uint32_t slot , WGPU_NULLABLE WGPUBuffer buffer , uint64_t offset , uint64_t size )
"""
Proc pointer type for wgpuRenderPassEncoderSetVertexBuffer: > wgpuRenderPassEncoderSetVertexBuffer
"""
const WGPUProcRenderPassEncoderSetVertexBuffer = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderSetViewport ) ( WGPURenderPassEncoder renderPassEncoder , float x , float y , float width , float height , float minDepth , float maxDepth )
"""
Proc pointer type for wgpuRenderPassEncoderSetViewport: > wgpuRenderPassEncoderSetViewport
"""
const WGPUProcRenderPassEncoderSetViewport = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderAddRef ) ( WGPURenderPassEncoder renderPassEncoder )
"""
Proc pointer type for wgpuRenderPassEncoderAddRef: > wgpuRenderPassEncoderAddRef
"""
const WGPUProcRenderPassEncoderAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPassEncoderRelease ) ( WGPURenderPassEncoder renderPassEncoder )
"""
Proc pointer type for wgpuRenderPassEncoderRelease: > wgpuRenderPassEncoderRelease
"""
const WGPUProcRenderPassEncoderRelease = Ptr{Cvoid}

# typedef WGPUBindGroupLayout ( * WGPUProcRenderPipelineGetBindGroupLayout ) ( WGPURenderPipeline renderPipeline , uint32_t groupIndex )
"""
Proc pointer type for wgpuRenderPipelineGetBindGroupLayout: > wgpuRenderPipelineGetBindGroupLayout
"""
const WGPUProcRenderPipelineGetBindGroupLayout = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPipelineSetLabel ) ( WGPURenderPipeline renderPipeline , WGPUStringView label )
"""
Proc pointer type for wgpuRenderPipelineSetLabel: > wgpuRenderPipelineSetLabel
"""
const WGPUProcRenderPipelineSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPipelineAddRef ) ( WGPURenderPipeline renderPipeline )
"""
Proc pointer type for wgpuRenderPipelineAddRef: > wgpuRenderPipelineAddRef
"""
const WGPUProcRenderPipelineAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcRenderPipelineRelease ) ( WGPURenderPipeline renderPipeline )
"""
Proc pointer type for wgpuRenderPipelineRelease: > wgpuRenderPipelineRelease
"""
const WGPUProcRenderPipelineRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcSamplerSetLabel ) ( WGPUSampler sampler , WGPUStringView label )
"""
Proc pointer type for wgpuSamplerSetLabel: > wgpuSamplerSetLabel
"""
const WGPUProcSamplerSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcSamplerAddRef ) ( WGPUSampler sampler )
"""
Proc pointer type for wgpuSamplerAddRef: > wgpuSamplerAddRef
"""
const WGPUProcSamplerAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcSamplerRelease ) ( WGPUSampler sampler )
"""
Proc pointer type for wgpuSamplerRelease: > wgpuSamplerRelease
"""
const WGPUProcSamplerRelease = Ptr{Cvoid}

# typedef WGPUFuture ( * WGPUProcShaderModuleGetCompilationInfo ) ( WGPUShaderModule shaderModule , WGPUCompilationInfoCallbackInfo callbackInfo )
"""
Proc pointer type for wgpuShaderModuleGetCompilationInfo: > wgpuShaderModuleGetCompilationInfo
"""
const WGPUProcShaderModuleGetCompilationInfo = Ptr{Cvoid}

# typedef void ( * WGPUProcShaderModuleSetLabel ) ( WGPUShaderModule shaderModule , WGPUStringView label )
"""
Proc pointer type for wgpuShaderModuleSetLabel: > wgpuShaderModuleSetLabel
"""
const WGPUProcShaderModuleSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcShaderModuleAddRef ) ( WGPUShaderModule shaderModule )
"""
Proc pointer type for wgpuShaderModuleAddRef: > wgpuShaderModuleAddRef
"""
const WGPUProcShaderModuleAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcShaderModuleRelease ) ( WGPUShaderModule shaderModule )
"""
Proc pointer type for wgpuShaderModuleRelease: > wgpuShaderModuleRelease
"""
const WGPUProcShaderModuleRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcSupportedFeaturesFreeMembers ) ( WGPUSupportedFeatures supportedFeatures )
"""
Proc pointer type for wgpuSupportedFeaturesFreeMembers: > wgpuSupportedFeaturesFreeMembers
"""
const WGPUProcSupportedFeaturesFreeMembers = Ptr{Cvoid}

# typedef void ( * WGPUProcSupportedInstanceFeaturesFreeMembers ) ( WGPUSupportedInstanceFeatures supportedInstanceFeatures )
"""
Proc pointer type for wgpuSupportedInstanceFeaturesFreeMembers: > wgpuSupportedInstanceFeaturesFreeMembers
"""
const WGPUProcSupportedInstanceFeaturesFreeMembers = Ptr{Cvoid}

# typedef void ( * WGPUProcSupportedWGSLLanguageFeaturesFreeMembers ) ( WGPUSupportedWGSLLanguageFeatures supportedWGSLLanguageFeatures )
"""
Proc pointer type for wgpuSupportedWGSLLanguageFeaturesFreeMembers: > wgpuSupportedWGSLLanguageFeaturesFreeMembers
"""
const WGPUProcSupportedWGSLLanguageFeaturesFreeMembers = Ptr{Cvoid}

# typedef void ( * WGPUProcSurfaceConfigure ) ( WGPUSurface surface , WGPUSurfaceConfiguration const * config )
"""
Proc pointer type for wgpuSurfaceConfigure: > wgpuSurfaceConfigure
"""
const WGPUProcSurfaceConfigure = Ptr{Cvoid}

# typedef WGPUStatus ( * WGPUProcSurfaceGetCapabilities ) ( WGPUSurface surface , WGPUAdapter adapter , WGPUSurfaceCapabilities * capabilities )
"""
Proc pointer type for wgpuSurfaceGetCapabilities: > wgpuSurfaceGetCapabilities
"""
const WGPUProcSurfaceGetCapabilities = Ptr{Cvoid}

# typedef void ( * WGPUProcSurfaceGetCurrentTexture ) ( WGPUSurface surface , WGPUSurfaceTexture * surfaceTexture )
"""
Proc pointer type for wgpuSurfaceGetCurrentTexture: > wgpuSurfaceGetCurrentTexture
"""
const WGPUProcSurfaceGetCurrentTexture = Ptr{Cvoid}

# typedef WGPUStatus ( * WGPUProcSurfacePresent ) ( WGPUSurface surface )
"""
Proc pointer type for wgpuSurfacePresent: > wgpuSurfacePresent
"""
const WGPUProcSurfacePresent = Ptr{Cvoid}

# typedef void ( * WGPUProcSurfaceSetLabel ) ( WGPUSurface surface , WGPUStringView label )
"""
Proc pointer type for wgpuSurfaceSetLabel: > wgpuSurfaceSetLabel
"""
const WGPUProcSurfaceSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcSurfaceUnconfigure ) ( WGPUSurface surface )
"""
Proc pointer type for wgpuSurfaceUnconfigure: > wgpuSurfaceUnconfigure
"""
const WGPUProcSurfaceUnconfigure = Ptr{Cvoid}

# typedef void ( * WGPUProcSurfaceAddRef ) ( WGPUSurface surface )
"""
Proc pointer type for wgpuSurfaceAddRef: > wgpuSurfaceAddRef
"""
const WGPUProcSurfaceAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcSurfaceRelease ) ( WGPUSurface surface )
"""
Proc pointer type for wgpuSurfaceRelease: > wgpuSurfaceRelease
"""
const WGPUProcSurfaceRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcSurfaceCapabilitiesFreeMembers ) ( WGPUSurfaceCapabilities surfaceCapabilities )
"""
Proc pointer type for wgpuSurfaceCapabilitiesFreeMembers: > wgpuSurfaceCapabilitiesFreeMembers
"""
const WGPUProcSurfaceCapabilitiesFreeMembers = Ptr{Cvoid}

# typedef WGPUTextureView ( * WGPUProcTextureCreateView ) ( WGPUTexture texture , WGPU_NULLABLE WGPUTextureViewDescriptor const * descriptor )
"""
Proc pointer type for wgpuTextureCreateView: > wgpuTextureCreateView
"""
const WGPUProcTextureCreateView = Ptr{Cvoid}

# typedef void ( * WGPUProcTextureDestroy ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureDestroy: > wgpuTextureDestroy
"""
const WGPUProcTextureDestroy = Ptr{Cvoid}

# typedef uint32_t ( * WGPUProcTextureGetDepthOrArrayLayers ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureGetDepthOrArrayLayers: > wgpuTextureGetDepthOrArrayLayers
"""
const WGPUProcTextureGetDepthOrArrayLayers = Ptr{Cvoid}

# typedef WGPUTextureDimension ( * WGPUProcTextureGetDimension ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureGetDimension: > wgpuTextureGetDimension
"""
const WGPUProcTextureGetDimension = Ptr{Cvoid}

# typedef WGPUTextureFormat ( * WGPUProcTextureGetFormat ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureGetFormat: > wgpuTextureGetFormat
"""
const WGPUProcTextureGetFormat = Ptr{Cvoid}

# typedef uint32_t ( * WGPUProcTextureGetHeight ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureGetHeight: > wgpuTextureGetHeight
"""
const WGPUProcTextureGetHeight = Ptr{Cvoid}

# typedef uint32_t ( * WGPUProcTextureGetMipLevelCount ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureGetMipLevelCount: > wgpuTextureGetMipLevelCount
"""
const WGPUProcTextureGetMipLevelCount = Ptr{Cvoid}

# typedef uint32_t ( * WGPUProcTextureGetSampleCount ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureGetSampleCount: > wgpuTextureGetSampleCount
"""
const WGPUProcTextureGetSampleCount = Ptr{Cvoid}

# typedef WGPUTextureViewDimension ( * WGPUProcTextureGetTextureBindingViewDimension ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureGetTextureBindingViewDimension: > wgpuTextureGetTextureBindingViewDimension
"""
const WGPUProcTextureGetTextureBindingViewDimension = Ptr{Cvoid}

# typedef WGPUTextureUsage ( * WGPUProcTextureGetUsage ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureGetUsage: > wgpuTextureGetUsage
"""
const WGPUProcTextureGetUsage = Ptr{Cvoid}

# typedef uint32_t ( * WGPUProcTextureGetWidth ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureGetWidth: > wgpuTextureGetWidth
"""
const WGPUProcTextureGetWidth = Ptr{Cvoid}

# typedef void ( * WGPUProcTextureSetLabel ) ( WGPUTexture texture , WGPUStringView label )
"""
Proc pointer type for wgpuTextureSetLabel: > wgpuTextureSetLabel
"""
const WGPUProcTextureSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcTextureAddRef ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureAddRef: > wgpuTextureAddRef
"""
const WGPUProcTextureAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcTextureRelease ) ( WGPUTexture texture )
"""
Proc pointer type for wgpuTextureRelease: > wgpuTextureRelease
"""
const WGPUProcTextureRelease = Ptr{Cvoid}

# typedef void ( * WGPUProcTextureViewSetLabel ) ( WGPUTextureView textureView , WGPUStringView label )
"""
Proc pointer type for wgpuTextureViewSetLabel: > wgpuTextureViewSetLabel
"""
const WGPUProcTextureViewSetLabel = Ptr{Cvoid}

# typedef void ( * WGPUProcTextureViewAddRef ) ( WGPUTextureView textureView )
"""
Proc pointer type for wgpuTextureViewAddRef: > wgpuTextureViewAddRef
"""
const WGPUProcTextureViewAddRef = Ptr{Cvoid}

# typedef void ( * WGPUProcTextureViewRelease ) ( WGPUTextureView textureView )
"""
Proc pointer type for wgpuTextureViewRelease: > wgpuTextureViewRelease
"""
const WGPUProcTextureViewRelease = Ptr{Cvoid}

"""
    wgpuCreateInstance(descriptor)

` GlobalFunctions Global Functions`

Functions that are not specific to an object.

@{

Create a [`WGPUInstance`](@ref)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuCreateInstance(descriptor)
    @ccall libwgpu_native.wgpuCreateInstance(descriptor::Ptr{WGPUInstanceDescriptor})::WGPUInstance
end

"""
    wgpuGetInstanceFeatures(features)

Get the list of WGPUInstanceFeatureName values supported by the instance.

# Arguments
* `features`: This parameter is ReturnedWithOwnership.
"""
function wgpuGetInstanceFeatures(features)
    @ccall libwgpu_native.wgpuGetInstanceFeatures(features::Ptr{WGPUSupportedInstanceFeatures})::Cvoid
end

"""
    wgpuGetInstanceLimits(limits)

Get the limits supported by the instance.

# Returns
Indicates if there was an OutStructChainError.
"""
function wgpuGetInstanceLimits(limits)
    @ccall libwgpu_native.wgpuGetInstanceLimits(limits::Ptr{WGPUInstanceLimits})::WGPUStatus
end

"""
    wgpuHasInstanceFeature(feature)

Check whether a particular WGPUInstanceFeatureName is supported by the instance.
"""
function wgpuHasInstanceFeature(feature)
    @ccall libwgpu_native.wgpuHasInstanceFeature(feature::WGPUInstanceFeatureName)::WGPUBool
end

"""
    wgpuGetProcAddress(procName)

Returns the "procedure address" (function pointer) of the named function. The result must be cast to the appropriate proc pointer type.
"""
function wgpuGetProcAddress(procName)
    @ccall libwgpu_native.wgpuGetProcAddress(procName::WGPUStringView)::WGPUProc
end

"""
    wgpuAdapterGetFeatures(adapter, features)

` WGPUAdapterMethods WGPUAdapter methods`

Functions whose first argument has type [`WGPUAdapter`](@ref).

@{

Get the list of WGPUFeatureName values supported by the adapter.

# Arguments
* `features`: This parameter is ReturnedWithOwnership.
"""
function wgpuAdapterGetFeatures(adapter, features)
    @ccall libwgpu_native.wgpuAdapterGetFeatures(adapter::WGPUAdapter, features::Ptr{WGPUSupportedFeatures})::Cvoid
end

"""
    wgpuAdapterGetInfo(adapter, info)

# Arguments
* `info`: This parameter is ReturnedWithOwnership.
# Returns
Indicates if there was an OutStructChainError.
"""
function wgpuAdapterGetInfo(adapter, info)
    @ccall libwgpu_native.wgpuAdapterGetInfo(adapter::WGPUAdapter, info::Ptr{WGPUAdapterInfo})::WGPUStatus
end

"""
    wgpuAdapterGetLimits(adapter, limits)

# Returns
Indicates if there was an OutStructChainError.
"""
function wgpuAdapterGetLimits(adapter, limits)
    @ccall libwgpu_native.wgpuAdapterGetLimits(adapter::WGPUAdapter, limits::Ptr{WGPULimits})::WGPUStatus
end

function wgpuAdapterHasFeature(adapter, feature)
    @ccall libwgpu_native.wgpuAdapterHasFeature(adapter::WGPUAdapter, feature::WGPUFeatureName)::WGPUBool
end

function wgpuAdapterRequestDevice(adapter, descriptor, callbackInfo)
    @ccall libwgpu_native.wgpuAdapterRequestDevice(adapter::WGPUAdapter, descriptor::Ptr{WGPUDeviceDescriptor}, callbackInfo::WGPURequestDeviceCallbackInfo)::WGPUFuture
end

function wgpuAdapterAddRef(adapter)
    @ccall libwgpu_native.wgpuAdapterAddRef(adapter::WGPUAdapter)::Cvoid
end

function wgpuAdapterRelease(adapter)
    @ccall libwgpu_native.wgpuAdapterRelease(adapter::WGPUAdapter)::Cvoid
end

"""
    wgpuAdapterInfoFreeMembers(adapterInfo)

` WGPUAdapterInfoMethods WGPUAdapterInfo methods`

Functions whose first argument has type [`WGPUAdapterInfo`](@ref).

@{

Frees members which were allocated by the API.
"""
function wgpuAdapterInfoFreeMembers(adapterInfo)
    @ccall libwgpu_native.wgpuAdapterInfoFreeMembers(adapterInfo::WGPUAdapterInfo)::Cvoid
end

"""
    wgpuBindGroupSetLabel(bindGroup, label)

` WGPUBindGroupMethods WGPUBindGroup methods`

Functions whose first argument has type [`WGPUBindGroup`](@ref).

@{
"""
function wgpuBindGroupSetLabel(bindGroup, label)
    @ccall libwgpu_native.wgpuBindGroupSetLabel(bindGroup::WGPUBindGroup, label::WGPUStringView)::Cvoid
end

function wgpuBindGroupAddRef(bindGroup)
    @ccall libwgpu_native.wgpuBindGroupAddRef(bindGroup::WGPUBindGroup)::Cvoid
end

function wgpuBindGroupRelease(bindGroup)
    @ccall libwgpu_native.wgpuBindGroupRelease(bindGroup::WGPUBindGroup)::Cvoid
end

"""
    wgpuBindGroupLayoutSetLabel(bindGroupLayout, label)

` WGPUBindGroupLayoutMethods WGPUBindGroupLayout methods`

Functions whose first argument has type [`WGPUBindGroupLayout`](@ref).

@{
"""
function wgpuBindGroupLayoutSetLabel(bindGroupLayout, label)
    @ccall libwgpu_native.wgpuBindGroupLayoutSetLabel(bindGroupLayout::WGPUBindGroupLayout, label::WGPUStringView)::Cvoid
end

function wgpuBindGroupLayoutAddRef(bindGroupLayout)
    @ccall libwgpu_native.wgpuBindGroupLayoutAddRef(bindGroupLayout::WGPUBindGroupLayout)::Cvoid
end

function wgpuBindGroupLayoutRelease(bindGroupLayout)
    @ccall libwgpu_native.wgpuBindGroupLayoutRelease(bindGroupLayout::WGPUBindGroupLayout)::Cvoid
end

"""
    wgpuBufferDestroy(buffer)

` WGPUBufferMethods WGPUBuffer methods`

Functions whose first argument has type [`WGPUBuffer`](@ref).

@{
"""
function wgpuBufferDestroy(buffer)
    @ccall libwgpu_native.wgpuBufferDestroy(buffer::WGPUBuffer)::Cvoid
end

"""
    wgpuBufferGetConstMappedRange(buffer, offset, size)

Returns a const pointer to beginning of the mapped range. It must not be written; writing to this range causes undefined behavior. See MappedRangeBehavior for error conditions and guarantees. This function is safe to call inside spontaneous callbacks (see CallbackReentrancy).

In Wasm, if `memcpy`ing from this range, prefer using wgpuBufferReadMappedRange instead for better performance.

# Arguments
* `offset`: Byte offset relative to the beginning of the buffer.
* `size`: Byte size of the range to get. If this is WGPU_WHOLE_MAP_SIZE, it defaults to `buffer.size - offset`. The returned pointer is valid for exactly this many bytes.
"""
function wgpuBufferGetConstMappedRange(buffer, offset, size)
    @ccall libwgpu_native.wgpuBufferGetConstMappedRange(buffer::WGPUBuffer, offset::Csize_t, size::Csize_t)::Ptr{Cvoid}
end

"""
    wgpuBufferGetMappedRange(buffer, offset, size)

Returns a mutable pointer to beginning of the mapped range. See MappedRangeBehavior for error conditions and guarantees. This function is safe to call inside spontaneous callbacks (see CallbackReentrancy).

In Wasm, if `memcpy`ing into this range, prefer using wgpuBufferWriteMappedRange instead for better performance.

# Arguments
* `offset`: Byte offset relative to the beginning of the buffer.
* `size`: Byte size of the range to get. If this is WGPU_WHOLE_MAP_SIZE, it defaults to `buffer.size - offset`. The returned pointer is valid for exactly this many bytes.
"""
function wgpuBufferGetMappedRange(buffer, offset, size)
    @ccall libwgpu_native.wgpuBufferGetMappedRange(buffer::WGPUBuffer, offset::Csize_t, size::Csize_t)::Ptr{Cvoid}
end

function wgpuBufferGetMapState(buffer)
    @ccall libwgpu_native.wgpuBufferGetMapState(buffer::WGPUBuffer)::WGPUBufferMapState
end

function wgpuBufferGetSize(buffer)
    @ccall libwgpu_native.wgpuBufferGetSize(buffer::WGPUBuffer)::UInt64
end

function wgpuBufferGetUsage(buffer)
    @ccall libwgpu_native.wgpuBufferGetUsage(buffer::WGPUBuffer)::WGPUBufferUsage
end

"""
    wgpuBufferMapAsync(buffer, mode, offset, size, callbackInfo)

# Arguments
* `mode`: The mapping mode (read or write).
* `offset`: Byte offset relative to beginning of the buffer.
* `size`: Byte size of the region to map. If this is WGPU_WHOLE_MAP_SIZE, it defaults to `buffer.size - offset`.
"""
function wgpuBufferMapAsync(buffer, mode, offset, size, callbackInfo)
    @ccall libwgpu_native.wgpuBufferMapAsync(buffer::WGPUBuffer, mode::WGPUMapMode, offset::Csize_t, size::Csize_t, callbackInfo::WGPUBufferMapCallbackInfo)::WGPUFuture
end

"""
    wgpuBufferReadMappedRange(buffer, offset, data, size)

Copies a range of data from the buffer mapping into the provided destination pointer. See MappedRangeBehavior for error conditions and guarantees. This function is safe to call inside spontaneous callbacks (see CallbackReentrancy).

In Wasm, this is more efficient than copying from a mapped range into a `malloc`'d range.

# Arguments
* `offset`: Byte offset relative to the beginning of the buffer.
* `data`: Destination, to read buffer data into.
* `size`: Number of bytes of data to read from the buffer. (Note WGPU_WHOLE_MAP_SIZE is *not* accepted here.)
# Returns
WGPUStatus_Error if the copy did not occur.
"""
function wgpuBufferReadMappedRange(buffer, offset, data, size)
    @ccall libwgpu_native.wgpuBufferReadMappedRange(buffer::WGPUBuffer, offset::Csize_t, data::Ptr{Cvoid}, size::Csize_t)::WGPUStatus
end

function wgpuBufferSetLabel(buffer, label)
    @ccall libwgpu_native.wgpuBufferSetLabel(buffer::WGPUBuffer, label::WGPUStringView)::Cvoid
end

function wgpuBufferUnmap(buffer)
    @ccall libwgpu_native.wgpuBufferUnmap(buffer::WGPUBuffer)::Cvoid
end

"""
    wgpuBufferWriteMappedRange(buffer, offset, data, size)

Copies a range of data from the provided source pointer into the buffer mapping. See MappedRangeBehavior for error conditions and guarantees. This function is safe to call inside spontaneous callbacks (see CallbackReentrancy).

In Wasm, this is more efficient than copying from a `malloc`'d range into a mapped range.

# Arguments
* `offset`: Byte offset relative to the beginning of the buffer.
* `data`: Source, to write buffer data from.
* `size`: Number of bytes of data to write to the buffer. (Note WGPU_WHOLE_MAP_SIZE is *not* accepted here.)
# Returns
WGPUStatus_Error if the copy did not occur.
"""
function wgpuBufferWriteMappedRange(buffer, offset, data, size)
    @ccall libwgpu_native.wgpuBufferWriteMappedRange(buffer::WGPUBuffer, offset::Csize_t, data::Ptr{Cvoid}, size::Csize_t)::WGPUStatus
end

function wgpuBufferAddRef(buffer)
    @ccall libwgpu_native.wgpuBufferAddRef(buffer::WGPUBuffer)::Cvoid
end

function wgpuBufferRelease(buffer)
    @ccall libwgpu_native.wgpuBufferRelease(buffer::WGPUBuffer)::Cvoid
end

"""
    wgpuCommandBufferSetLabel(commandBuffer, label)

` WGPUCommandBufferMethods WGPUCommandBuffer methods`

Functions whose first argument has type [`WGPUCommandBuffer`](@ref).

@{
"""
function wgpuCommandBufferSetLabel(commandBuffer, label)
    @ccall libwgpu_native.wgpuCommandBufferSetLabel(commandBuffer::WGPUCommandBuffer, label::WGPUStringView)::Cvoid
end

function wgpuCommandBufferAddRef(commandBuffer)
    @ccall libwgpu_native.wgpuCommandBufferAddRef(commandBuffer::WGPUCommandBuffer)::Cvoid
end

function wgpuCommandBufferRelease(commandBuffer)
    @ccall libwgpu_native.wgpuCommandBufferRelease(commandBuffer::WGPUCommandBuffer)::Cvoid
end

"""
    wgpuCommandEncoderBeginComputePass(commandEncoder, descriptor)

` WGPUCommandEncoderMethods WGPUCommandEncoder methods`

Functions whose first argument has type [`WGPUCommandEncoder`](@ref).

@{

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuCommandEncoderBeginComputePass(commandEncoder, descriptor)
    @ccall libwgpu_native.wgpuCommandEncoderBeginComputePass(commandEncoder::WGPUCommandEncoder, descriptor::Ptr{WGPUComputePassDescriptor})::WGPUComputePassEncoder
end

"""
    wgpuCommandEncoderBeginRenderPass(commandEncoder, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuCommandEncoderBeginRenderPass(commandEncoder, descriptor)
    @ccall libwgpu_native.wgpuCommandEncoderBeginRenderPass(commandEncoder::WGPUCommandEncoder, descriptor::Ptr{WGPURenderPassDescriptor})::WGPURenderPassEncoder
end

function wgpuCommandEncoderClearBuffer(commandEncoder, buffer, offset, size)
    @ccall libwgpu_native.wgpuCommandEncoderClearBuffer(commandEncoder::WGPUCommandEncoder, buffer::WGPUBuffer, offset::UInt64, size::UInt64)::Cvoid
end

function wgpuCommandEncoderCopyBufferToBuffer(commandEncoder, source, sourceOffset, destination, destinationOffset, size)
    @ccall libwgpu_native.wgpuCommandEncoderCopyBufferToBuffer(commandEncoder::WGPUCommandEncoder, source::WGPUBuffer, sourceOffset::UInt64, destination::WGPUBuffer, destinationOffset::UInt64, size::UInt64)::Cvoid
end

function wgpuCommandEncoderCopyBufferToTexture(commandEncoder, source, destination, copySize)
    @ccall libwgpu_native.wgpuCommandEncoderCopyBufferToTexture(commandEncoder::WGPUCommandEncoder, source::Ptr{WGPUTexelCopyBufferInfo}, destination::Ptr{WGPUTexelCopyTextureInfo}, copySize::Ptr{WGPUExtent3D})::Cvoid
end

function wgpuCommandEncoderCopyTextureToBuffer(commandEncoder, source, destination, copySize)
    @ccall libwgpu_native.wgpuCommandEncoderCopyTextureToBuffer(commandEncoder::WGPUCommandEncoder, source::Ptr{WGPUTexelCopyTextureInfo}, destination::Ptr{WGPUTexelCopyBufferInfo}, copySize::Ptr{WGPUExtent3D})::Cvoid
end

function wgpuCommandEncoderCopyTextureToTexture(commandEncoder, source, destination, copySize)
    @ccall libwgpu_native.wgpuCommandEncoderCopyTextureToTexture(commandEncoder::WGPUCommandEncoder, source::Ptr{WGPUTexelCopyTextureInfo}, destination::Ptr{WGPUTexelCopyTextureInfo}, copySize::Ptr{WGPUExtent3D})::Cvoid
end

"""
    wgpuCommandEncoderFinish(commandEncoder, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuCommandEncoderFinish(commandEncoder, descriptor)
    @ccall libwgpu_native.wgpuCommandEncoderFinish(commandEncoder::WGPUCommandEncoder, descriptor::Ptr{WGPUCommandBufferDescriptor})::WGPUCommandBuffer
end

function wgpuCommandEncoderInsertDebugMarker(commandEncoder, markerLabel)
    @ccall libwgpu_native.wgpuCommandEncoderInsertDebugMarker(commandEncoder::WGPUCommandEncoder, markerLabel::WGPUStringView)::Cvoid
end

function wgpuCommandEncoderPopDebugGroup(commandEncoder)
    @ccall libwgpu_native.wgpuCommandEncoderPopDebugGroup(commandEncoder::WGPUCommandEncoder)::Cvoid
end

function wgpuCommandEncoderPushDebugGroup(commandEncoder, groupLabel)
    @ccall libwgpu_native.wgpuCommandEncoderPushDebugGroup(commandEncoder::WGPUCommandEncoder, groupLabel::WGPUStringView)::Cvoid
end

function wgpuCommandEncoderResolveQuerySet(commandEncoder, querySet, firstQuery, queryCount, destination, destinationOffset)
    @ccall libwgpu_native.wgpuCommandEncoderResolveQuerySet(commandEncoder::WGPUCommandEncoder, querySet::WGPUQuerySet, firstQuery::UInt32, queryCount::UInt32, destination::WGPUBuffer, destinationOffset::UInt64)::Cvoid
end

function wgpuCommandEncoderSetLabel(commandEncoder, label)
    @ccall libwgpu_native.wgpuCommandEncoderSetLabel(commandEncoder::WGPUCommandEncoder, label::WGPUStringView)::Cvoid
end

function wgpuCommandEncoderWriteTimestamp(commandEncoder, querySet, queryIndex)
    @ccall libwgpu_native.wgpuCommandEncoderWriteTimestamp(commandEncoder::WGPUCommandEncoder, querySet::WGPUQuerySet, queryIndex::UInt32)::Cvoid
end

function wgpuCommandEncoderAddRef(commandEncoder)
    @ccall libwgpu_native.wgpuCommandEncoderAddRef(commandEncoder::WGPUCommandEncoder)::Cvoid
end

function wgpuCommandEncoderRelease(commandEncoder)
    @ccall libwgpu_native.wgpuCommandEncoderRelease(commandEncoder::WGPUCommandEncoder)::Cvoid
end

"""
    wgpuComputePassEncoderDispatchWorkgroups(computePassEncoder, workgroupCountX, workgroupCountY, workgroupCountZ)

` WGPUComputePassEncoderMethods WGPUComputePassEncoder methods`

Functions whose first argument has type [`WGPUComputePassEncoder`](@ref).

@{
"""
function wgpuComputePassEncoderDispatchWorkgroups(computePassEncoder, workgroupCountX, workgroupCountY, workgroupCountZ)
    @ccall libwgpu_native.wgpuComputePassEncoderDispatchWorkgroups(computePassEncoder::WGPUComputePassEncoder, workgroupCountX::UInt32, workgroupCountY::UInt32, workgroupCountZ::UInt32)::Cvoid
end

function wgpuComputePassEncoderDispatchWorkgroupsIndirect(computePassEncoder, indirectBuffer, indirectOffset)
    @ccall libwgpu_native.wgpuComputePassEncoderDispatchWorkgroupsIndirect(computePassEncoder::WGPUComputePassEncoder, indirectBuffer::WGPUBuffer, indirectOffset::UInt64)::Cvoid
end

function wgpuComputePassEncoderEnd(computePassEncoder)
    @ccall libwgpu_native.wgpuComputePassEncoderEnd(computePassEncoder::WGPUComputePassEncoder)::Cvoid
end

function wgpuComputePassEncoderInsertDebugMarker(computePassEncoder, markerLabel)
    @ccall libwgpu_native.wgpuComputePassEncoderInsertDebugMarker(computePassEncoder::WGPUComputePassEncoder, markerLabel::WGPUStringView)::Cvoid
end

function wgpuComputePassEncoderPopDebugGroup(computePassEncoder)
    @ccall libwgpu_native.wgpuComputePassEncoderPopDebugGroup(computePassEncoder::WGPUComputePassEncoder)::Cvoid
end

function wgpuComputePassEncoderPushDebugGroup(computePassEncoder, groupLabel)
    @ccall libwgpu_native.wgpuComputePassEncoderPushDebugGroup(computePassEncoder::WGPUComputePassEncoder, groupLabel::WGPUStringView)::Cvoid
end

function wgpuComputePassEncoderSetBindGroup(computePassEncoder, groupIndex, group, dynamicOffsetCount, dynamicOffsets)
    @ccall libwgpu_native.wgpuComputePassEncoderSetBindGroup(computePassEncoder::WGPUComputePassEncoder, groupIndex::UInt32, group::WGPUBindGroup, dynamicOffsetCount::Csize_t, dynamicOffsets::Ptr{UInt32})::Cvoid
end

function wgpuComputePassEncoderSetImmediates(computePassEncoder, offset, data, size)
    @ccall libwgpu_native.wgpuComputePassEncoderSetImmediates(computePassEncoder::WGPUComputePassEncoder, offset::UInt32, data::Ptr{Cvoid}, size::Csize_t)::Cvoid
end

function wgpuComputePassEncoderSetLabel(computePassEncoder, label)
    @ccall libwgpu_native.wgpuComputePassEncoderSetLabel(computePassEncoder::WGPUComputePassEncoder, label::WGPUStringView)::Cvoid
end

function wgpuComputePassEncoderSetPipeline(computePassEncoder, pipeline)
    @ccall libwgpu_native.wgpuComputePassEncoderSetPipeline(computePassEncoder::WGPUComputePassEncoder, pipeline::WGPUComputePipeline)::Cvoid
end

function wgpuComputePassEncoderAddRef(computePassEncoder)
    @ccall libwgpu_native.wgpuComputePassEncoderAddRef(computePassEncoder::WGPUComputePassEncoder)::Cvoid
end

function wgpuComputePassEncoderRelease(computePassEncoder)
    @ccall libwgpu_native.wgpuComputePassEncoderRelease(computePassEncoder::WGPUComputePassEncoder)::Cvoid
end

"""
    wgpuComputePipelineGetBindGroupLayout(computePipeline, groupIndex)

` WGPUComputePipelineMethods WGPUComputePipeline methods`

Functions whose first argument has type [`WGPUComputePipeline`](@ref).

@{

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuComputePipelineGetBindGroupLayout(computePipeline, groupIndex)
    @ccall libwgpu_native.wgpuComputePipelineGetBindGroupLayout(computePipeline::WGPUComputePipeline, groupIndex::UInt32)::WGPUBindGroupLayout
end

function wgpuComputePipelineSetLabel(computePipeline, label)
    @ccall libwgpu_native.wgpuComputePipelineSetLabel(computePipeline::WGPUComputePipeline, label::WGPUStringView)::Cvoid
end

function wgpuComputePipelineAddRef(computePipeline)
    @ccall libwgpu_native.wgpuComputePipelineAddRef(computePipeline::WGPUComputePipeline)::Cvoid
end

function wgpuComputePipelineRelease(computePipeline)
    @ccall libwgpu_native.wgpuComputePipelineRelease(computePipeline::WGPUComputePipeline)::Cvoid
end

"""
    wgpuDeviceCreateBindGroup(device, descriptor)

` WGPUDeviceMethods WGPUDevice methods`

Functions whose first argument has type [`WGPUDevice`](@ref).

@{

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateBindGroup(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateBindGroup(device::WGPUDevice, descriptor::Ptr{WGPUBindGroupDescriptor})::WGPUBindGroup
end

"""
    wgpuDeviceCreateBindGroupLayout(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateBindGroupLayout(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateBindGroupLayout(device::WGPUDevice, descriptor::Ptr{WGPUBindGroupLayoutDescriptor})::WGPUBindGroupLayout
end

"""
    wgpuDeviceCreateBuffer(device, descriptor)

TODO

If WGPUBufferDescriptor::mappedAtCreation is `true` and the mapping allocation fails, returns `NULL`.

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateBuffer(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateBuffer(device::WGPUDevice, descriptor::Ptr{WGPUBufferDescriptor})::WGPUBuffer
end

"""
    wgpuDeviceCreateCommandEncoder(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateCommandEncoder(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateCommandEncoder(device::WGPUDevice, descriptor::Ptr{WGPUCommandEncoderDescriptor})::WGPUCommandEncoder
end

"""
    wgpuDeviceCreateComputePipeline(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateComputePipeline(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateComputePipeline(device::WGPUDevice, descriptor::Ptr{WGPUComputePipelineDescriptor})::WGPUComputePipeline
end

function wgpuDeviceCreateComputePipelineAsync(device, descriptor, callbackInfo)
    @ccall libwgpu_native.wgpuDeviceCreateComputePipelineAsync(device::WGPUDevice, descriptor::Ptr{WGPUComputePipelineDescriptor}, callbackInfo::WGPUCreateComputePipelineAsyncCallbackInfo)::WGPUFuture
end

"""
    wgpuDeviceCreatePipelineLayout(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreatePipelineLayout(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreatePipelineLayout(device::WGPUDevice, descriptor::Ptr{WGPUPipelineLayoutDescriptor})::WGPUPipelineLayout
end

"""
    wgpuDeviceCreateQuerySet(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateQuerySet(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateQuerySet(device::WGPUDevice, descriptor::Ptr{WGPUQuerySetDescriptor})::WGPUQuerySet
end

"""
    wgpuDeviceCreateRenderBundleEncoder(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateRenderBundleEncoder(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateRenderBundleEncoder(device::WGPUDevice, descriptor::Ptr{WGPURenderBundleEncoderDescriptor})::WGPURenderBundleEncoder
end

"""
    wgpuDeviceCreateRenderPipeline(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateRenderPipeline(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateRenderPipeline(device::WGPUDevice, descriptor::Ptr{WGPURenderPipelineDescriptor})::WGPURenderPipeline
end

function wgpuDeviceCreateRenderPipelineAsync(device, descriptor, callbackInfo)
    @ccall libwgpu_native.wgpuDeviceCreateRenderPipelineAsync(device::WGPUDevice, descriptor::Ptr{WGPURenderPipelineDescriptor}, callbackInfo::WGPUCreateRenderPipelineAsyncCallbackInfo)::WGPUFuture
end

"""
    wgpuDeviceCreateSampler(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateSampler(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateSampler(device::WGPUDevice, descriptor::Ptr{WGPUSamplerDescriptor})::WGPUSampler
end

"""
    wgpuDeviceCreateShaderModule(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateShaderModule(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateShaderModule(device::WGPUDevice, descriptor::Ptr{WGPUShaderModuleDescriptor})::WGPUShaderModule
end

"""
    wgpuDeviceCreateTexture(device, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceCreateTexture(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateTexture(device::WGPUDevice, descriptor::Ptr{WGPUTextureDescriptor})::WGPUTexture
end

function wgpuDeviceDestroy(device)
    @ccall libwgpu_native.wgpuDeviceDestroy(device::WGPUDevice)::Cvoid
end

"""
    wgpuDeviceGetAdapterInfo(device, adapterInfo)

# Arguments
* `adapterInfo`: This parameter is ReturnedWithOwnership.
# Returns
Indicates if there was an OutStructChainError.
"""
function wgpuDeviceGetAdapterInfo(device, adapterInfo)
    @ccall libwgpu_native.wgpuDeviceGetAdapterInfo(device::WGPUDevice, adapterInfo::Ptr{WGPUAdapterInfo})::WGPUStatus
end

"""
    wgpuDeviceGetFeatures(device, features)

Get the list of WGPUFeatureName values supported by the device.

# Arguments
* `features`: This parameter is ReturnedWithOwnership.
"""
function wgpuDeviceGetFeatures(device, features)
    @ccall libwgpu_native.wgpuDeviceGetFeatures(device::WGPUDevice, features::Ptr{WGPUSupportedFeatures})::Cvoid
end

"""
    wgpuDeviceGetLimits(device, limits)

# Returns
Indicates if there was an OutStructChainError.
"""
function wgpuDeviceGetLimits(device, limits)
    @ccall libwgpu_native.wgpuDeviceGetLimits(device::WGPUDevice, limits::Ptr{WGPULimits})::WGPUStatus
end

"""
    wgpuDeviceGetLostFuture(device)

# Returns
The WGPUFuture for the device-lost event of the device.
"""
function wgpuDeviceGetLostFuture(device)
    @ccall libwgpu_native.wgpuDeviceGetLostFuture(device::WGPUDevice)::WGPUFuture
end

"""
    wgpuDeviceGetQueue(device)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuDeviceGetQueue(device)
    @ccall libwgpu_native.wgpuDeviceGetQueue(device::WGPUDevice)::WGPUQueue
end

function wgpuDeviceHasFeature(device, feature)
    @ccall libwgpu_native.wgpuDeviceHasFeature(device::WGPUDevice, feature::WGPUFeatureName)::WGPUBool
end

"""
    wgpuDevicePopErrorScope(device, callbackInfo)

Pops an error scope to the current thread's error scope stack, asynchronously returning the result. See ErrorScopes.
"""
function wgpuDevicePopErrorScope(device, callbackInfo)
    @ccall libwgpu_native.wgpuDevicePopErrorScope(device::WGPUDevice, callbackInfo::WGPUPopErrorScopeCallbackInfo)::WGPUFuture
end

"""
    wgpuDevicePushErrorScope(device, filter)

Pushes an error scope to the current thread's error scope stack. See ErrorScopes.
"""
function wgpuDevicePushErrorScope(device, filter)
    @ccall libwgpu_native.wgpuDevicePushErrorScope(device::WGPUDevice, filter::WGPUErrorFilter)::Cvoid
end

function wgpuDeviceSetLabel(device, label)
    @ccall libwgpu_native.wgpuDeviceSetLabel(device::WGPUDevice, label::WGPUStringView)::Cvoid
end

function wgpuDeviceAddRef(device)
    @ccall libwgpu_native.wgpuDeviceAddRef(device::WGPUDevice)::Cvoid
end

function wgpuDeviceRelease(device)
    @ccall libwgpu_native.wgpuDeviceRelease(device::WGPUDevice)::Cvoid
end

"""
    wgpuExternalTextureSetLabel(externalTexture, label)

` WGPUExternalTextureMethods WGPUExternalTexture methods`

Functions whose first argument has type [`WGPUExternalTexture`](@ref).

@{
"""
function wgpuExternalTextureSetLabel(externalTexture, label)
    @ccall libwgpu_native.wgpuExternalTextureSetLabel(externalTexture::WGPUExternalTexture, label::WGPUStringView)::Cvoid
end

function wgpuExternalTextureAddRef(externalTexture)
    @ccall libwgpu_native.wgpuExternalTextureAddRef(externalTexture::WGPUExternalTexture)::Cvoid
end

function wgpuExternalTextureRelease(externalTexture)
    @ccall libwgpu_native.wgpuExternalTextureRelease(externalTexture::WGPUExternalTexture)::Cvoid
end

"""
    wgpuInstanceCreateSurface(instance, descriptor)

` WGPUInstanceMethods WGPUInstance methods`

Functions whose first argument has type [`WGPUInstance`](@ref).

@{

Creates a WGPUSurface, see Surface-Creation for more details.

# Arguments
* `descriptor`: The description of the WGPUSurface to create.
# Returns
A new WGPUSurface for this descriptor (or an error WGPUSurface). This value is ReturnedWithOwnership.
"""
function wgpuInstanceCreateSurface(instance, descriptor)
    @ccall libwgpu_native.wgpuInstanceCreateSurface(instance::WGPUInstance, descriptor::Ptr{WGPUSurfaceDescriptor})::WGPUSurface
end

"""
    wgpuInstanceGetWGSLLanguageFeatures(instance, features)

Get the list of WGPUWGSLLanguageFeatureName values supported by the instance.
"""
function wgpuInstanceGetWGSLLanguageFeatures(instance, features)
    @ccall libwgpu_native.wgpuInstanceGetWGSLLanguageFeatures(instance::WGPUInstance, features::Ptr{WGPUSupportedWGSLLanguageFeatures})::Cvoid
end

function wgpuInstanceHasWGSLLanguageFeature(instance, feature)
    @ccall libwgpu_native.wgpuInstanceHasWGSLLanguageFeature(instance::WGPUInstance, feature::WGPUWGSLLanguageFeatureName)::WGPUBool
end

"""
    wgpuInstanceProcessEvents(instance)

Processes asynchronous events on this [`WGPUInstance`](@ref), calling any callbacks for asynchronous operations created with WGPUCallbackMode_AllowProcessEvents.

See Process-Events for more information.
"""
function wgpuInstanceProcessEvents(instance)
    @ccall libwgpu_native.wgpuInstanceProcessEvents(instance::WGPUInstance)::Cvoid
end

function wgpuInstanceRequestAdapter(instance, options, callbackInfo)
    @ccall libwgpu_native.wgpuInstanceRequestAdapter(instance::WGPUInstance, options::Ptr{WGPURequestAdapterOptions}, callbackInfo::WGPURequestAdapterCallbackInfo)::WGPUFuture
end

"""
    wgpuInstanceWaitAny(instance, futureCount, futures, timeoutNS)

Wait for at least one [`WGPUFuture`](@ref) in `futures` to complete, and call callbacks of the respective completed asynchronous operations.

See Wait-Any for more information.
"""
function wgpuInstanceWaitAny(instance, futureCount, futures, timeoutNS)
    @ccall libwgpu_native.wgpuInstanceWaitAny(instance::WGPUInstance, futureCount::Csize_t, futures::Ptr{WGPUFutureWaitInfo}, timeoutNS::UInt64)::WGPUWaitStatus
end

function wgpuInstanceAddRef(instance)
    @ccall libwgpu_native.wgpuInstanceAddRef(instance::WGPUInstance)::Cvoid
end

function wgpuInstanceRelease(instance)
    @ccall libwgpu_native.wgpuInstanceRelease(instance::WGPUInstance)::Cvoid
end

"""
    wgpuPipelineLayoutSetLabel(pipelineLayout, label)

` WGPUPipelineLayoutMethods WGPUPipelineLayout methods`

Functions whose first argument has type [`WGPUPipelineLayout`](@ref).

@{
"""
function wgpuPipelineLayoutSetLabel(pipelineLayout, label)
    @ccall libwgpu_native.wgpuPipelineLayoutSetLabel(pipelineLayout::WGPUPipelineLayout, label::WGPUStringView)::Cvoid
end

function wgpuPipelineLayoutAddRef(pipelineLayout)
    @ccall libwgpu_native.wgpuPipelineLayoutAddRef(pipelineLayout::WGPUPipelineLayout)::Cvoid
end

function wgpuPipelineLayoutRelease(pipelineLayout)
    @ccall libwgpu_native.wgpuPipelineLayoutRelease(pipelineLayout::WGPUPipelineLayout)::Cvoid
end

"""
    wgpuQuerySetDestroy(querySet)

` WGPUQuerySetMethods WGPUQuerySet methods`

Functions whose first argument has type [`WGPUQuerySet`](@ref).

@{
"""
function wgpuQuerySetDestroy(querySet)
    @ccall libwgpu_native.wgpuQuerySetDestroy(querySet::WGPUQuerySet)::Cvoid
end

function wgpuQuerySetGetCount(querySet)
    @ccall libwgpu_native.wgpuQuerySetGetCount(querySet::WGPUQuerySet)::UInt32
end

function wgpuQuerySetGetType(querySet)
    @ccall libwgpu_native.wgpuQuerySetGetType(querySet::WGPUQuerySet)::WGPUQueryType
end

function wgpuQuerySetSetLabel(querySet, label)
    @ccall libwgpu_native.wgpuQuerySetSetLabel(querySet::WGPUQuerySet, label::WGPUStringView)::Cvoid
end

function wgpuQuerySetAddRef(querySet)
    @ccall libwgpu_native.wgpuQuerySetAddRef(querySet::WGPUQuerySet)::Cvoid
end

function wgpuQuerySetRelease(querySet)
    @ccall libwgpu_native.wgpuQuerySetRelease(querySet::WGPUQuerySet)::Cvoid
end

"""
    wgpuQueueOnSubmittedWorkDone(queue, callbackInfo)

` WGPUQueueMethods WGPUQueue methods`

Functions whose first argument has type [`WGPUQueue`](@ref).

@{
"""
function wgpuQueueOnSubmittedWorkDone(queue, callbackInfo)
    @ccall libwgpu_native.wgpuQueueOnSubmittedWorkDone(queue::WGPUQueue, callbackInfo::WGPUQueueWorkDoneCallbackInfo)::WGPUFuture
end

function wgpuQueueSetLabel(queue, label)
    @ccall libwgpu_native.wgpuQueueSetLabel(queue::WGPUQueue, label::WGPUStringView)::Cvoid
end

function wgpuQueueSubmit(queue, commandCount, commands)
    @ccall libwgpu_native.wgpuQueueSubmit(queue::WGPUQueue, commandCount::Csize_t, commands::Ptr{WGPUCommandBuffer})::Cvoid
end

"""
    wgpuQueueWriteBuffer(queue, buffer, bufferOffset, data, size)

Produces a DeviceError both content-timeline (`size` alignment) and device-timeline errors defined by the WebGPU specification.
"""
function wgpuQueueWriteBuffer(queue, buffer, bufferOffset, data, size)
    @ccall libwgpu_native.wgpuQueueWriteBuffer(queue::WGPUQueue, buffer::WGPUBuffer, bufferOffset::UInt64, data::Ptr{Cvoid}, size::Csize_t)::Cvoid
end

function wgpuQueueWriteTexture(queue, destination, data, dataSize, dataLayout, writeSize)
    @ccall libwgpu_native.wgpuQueueWriteTexture(queue::WGPUQueue, destination::Ptr{WGPUTexelCopyTextureInfo}, data::Ptr{Cvoid}, dataSize::Csize_t, dataLayout::Ptr{WGPUTexelCopyBufferLayout}, writeSize::Ptr{WGPUExtent3D})::Cvoid
end

function wgpuQueueAddRef(queue)
    @ccall libwgpu_native.wgpuQueueAddRef(queue::WGPUQueue)::Cvoid
end

function wgpuQueueRelease(queue)
    @ccall libwgpu_native.wgpuQueueRelease(queue::WGPUQueue)::Cvoid
end

"""
    wgpuRenderBundleSetLabel(renderBundle, label)

` WGPURenderBundleMethods WGPURenderBundle methods`

Functions whose first argument has type [`WGPURenderBundle`](@ref).

@{
"""
function wgpuRenderBundleSetLabel(renderBundle, label)
    @ccall libwgpu_native.wgpuRenderBundleSetLabel(renderBundle::WGPURenderBundle, label::WGPUStringView)::Cvoid
end

function wgpuRenderBundleAddRef(renderBundle)
    @ccall libwgpu_native.wgpuRenderBundleAddRef(renderBundle::WGPURenderBundle)::Cvoid
end

function wgpuRenderBundleRelease(renderBundle)
    @ccall libwgpu_native.wgpuRenderBundleRelease(renderBundle::WGPURenderBundle)::Cvoid
end

"""
    wgpuRenderBundleEncoderDraw(renderBundleEncoder, vertexCount, instanceCount, firstVertex, firstInstance)

` WGPURenderBundleEncoderMethods WGPURenderBundleEncoder methods`

Functions whose first argument has type [`WGPURenderBundleEncoder`](@ref).

@{
"""
function wgpuRenderBundleEncoderDraw(renderBundleEncoder, vertexCount, instanceCount, firstVertex, firstInstance)
    @ccall libwgpu_native.wgpuRenderBundleEncoderDraw(renderBundleEncoder::WGPURenderBundleEncoder, vertexCount::UInt32, instanceCount::UInt32, firstVertex::UInt32, firstInstance::UInt32)::Cvoid
end

function wgpuRenderBundleEncoderDrawIndexed(renderBundleEncoder, indexCount, instanceCount, firstIndex, baseVertex, firstInstance)
    @ccall libwgpu_native.wgpuRenderBundleEncoderDrawIndexed(renderBundleEncoder::WGPURenderBundleEncoder, indexCount::UInt32, instanceCount::UInt32, firstIndex::UInt32, baseVertex::Int32, firstInstance::UInt32)::Cvoid
end

function wgpuRenderBundleEncoderDrawIndexedIndirect(renderBundleEncoder, indirectBuffer, indirectOffset)
    @ccall libwgpu_native.wgpuRenderBundleEncoderDrawIndexedIndirect(renderBundleEncoder::WGPURenderBundleEncoder, indirectBuffer::WGPUBuffer, indirectOffset::UInt64)::Cvoid
end

function wgpuRenderBundleEncoderDrawIndirect(renderBundleEncoder, indirectBuffer, indirectOffset)
    @ccall libwgpu_native.wgpuRenderBundleEncoderDrawIndirect(renderBundleEncoder::WGPURenderBundleEncoder, indirectBuffer::WGPUBuffer, indirectOffset::UInt64)::Cvoid
end

"""
    wgpuRenderBundleEncoderFinish(renderBundleEncoder, descriptor)

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuRenderBundleEncoderFinish(renderBundleEncoder, descriptor)
    @ccall libwgpu_native.wgpuRenderBundleEncoderFinish(renderBundleEncoder::WGPURenderBundleEncoder, descriptor::Ptr{WGPURenderBundleDescriptor})::WGPURenderBundle
end

function wgpuRenderBundleEncoderInsertDebugMarker(renderBundleEncoder, markerLabel)
    @ccall libwgpu_native.wgpuRenderBundleEncoderInsertDebugMarker(renderBundleEncoder::WGPURenderBundleEncoder, markerLabel::WGPUStringView)::Cvoid
end

function wgpuRenderBundleEncoderPopDebugGroup(renderBundleEncoder)
    @ccall libwgpu_native.wgpuRenderBundleEncoderPopDebugGroup(renderBundleEncoder::WGPURenderBundleEncoder)::Cvoid
end

function wgpuRenderBundleEncoderPushDebugGroup(renderBundleEncoder, groupLabel)
    @ccall libwgpu_native.wgpuRenderBundleEncoderPushDebugGroup(renderBundleEncoder::WGPURenderBundleEncoder, groupLabel::WGPUStringView)::Cvoid
end

function wgpuRenderBundleEncoderSetBindGroup(renderBundleEncoder, groupIndex, group, dynamicOffsetCount, dynamicOffsets)
    @ccall libwgpu_native.wgpuRenderBundleEncoderSetBindGroup(renderBundleEncoder::WGPURenderBundleEncoder, groupIndex::UInt32, group::WGPUBindGroup, dynamicOffsetCount::Csize_t, dynamicOffsets::Ptr{UInt32})::Cvoid
end

function wgpuRenderBundleEncoderSetImmediates(renderBundleEncoder, offset, data, size)
    @ccall libwgpu_native.wgpuRenderBundleEncoderSetImmediates(renderBundleEncoder::WGPURenderBundleEncoder, offset::UInt32, data::Ptr{Cvoid}, size::Csize_t)::Cvoid
end

function wgpuRenderBundleEncoderSetIndexBuffer(renderBundleEncoder, buffer, format, offset, size)
    @ccall libwgpu_native.wgpuRenderBundleEncoderSetIndexBuffer(renderBundleEncoder::WGPURenderBundleEncoder, buffer::WGPUBuffer, format::WGPUIndexFormat, offset::UInt64, size::UInt64)::Cvoid
end

function wgpuRenderBundleEncoderSetLabel(renderBundleEncoder, label)
    @ccall libwgpu_native.wgpuRenderBundleEncoderSetLabel(renderBundleEncoder::WGPURenderBundleEncoder, label::WGPUStringView)::Cvoid
end

function wgpuRenderBundleEncoderSetPipeline(renderBundleEncoder, pipeline)
    @ccall libwgpu_native.wgpuRenderBundleEncoderSetPipeline(renderBundleEncoder::WGPURenderBundleEncoder, pipeline::WGPURenderPipeline)::Cvoid
end

function wgpuRenderBundleEncoderSetVertexBuffer(renderBundleEncoder, slot, buffer, offset, size)
    @ccall libwgpu_native.wgpuRenderBundleEncoderSetVertexBuffer(renderBundleEncoder::WGPURenderBundleEncoder, slot::UInt32, buffer::WGPUBuffer, offset::UInt64, size::UInt64)::Cvoid
end

function wgpuRenderBundleEncoderAddRef(renderBundleEncoder)
    @ccall libwgpu_native.wgpuRenderBundleEncoderAddRef(renderBundleEncoder::WGPURenderBundleEncoder)::Cvoid
end

function wgpuRenderBundleEncoderRelease(renderBundleEncoder)
    @ccall libwgpu_native.wgpuRenderBundleEncoderRelease(renderBundleEncoder::WGPURenderBundleEncoder)::Cvoid
end

"""
    wgpuRenderPassEncoderBeginOcclusionQuery(renderPassEncoder, queryIndex)

` WGPURenderPassEncoderMethods WGPURenderPassEncoder methods`

Functions whose first argument has type [`WGPURenderPassEncoder`](@ref).

@{
"""
function wgpuRenderPassEncoderBeginOcclusionQuery(renderPassEncoder, queryIndex)
    @ccall libwgpu_native.wgpuRenderPassEncoderBeginOcclusionQuery(renderPassEncoder::WGPURenderPassEncoder, queryIndex::UInt32)::Cvoid
end

function wgpuRenderPassEncoderDraw(renderPassEncoder, vertexCount, instanceCount, firstVertex, firstInstance)
    @ccall libwgpu_native.wgpuRenderPassEncoderDraw(renderPassEncoder::WGPURenderPassEncoder, vertexCount::UInt32, instanceCount::UInt32, firstVertex::UInt32, firstInstance::UInt32)::Cvoid
end

function wgpuRenderPassEncoderDrawIndexed(renderPassEncoder, indexCount, instanceCount, firstIndex, baseVertex, firstInstance)
    @ccall libwgpu_native.wgpuRenderPassEncoderDrawIndexed(renderPassEncoder::WGPURenderPassEncoder, indexCount::UInt32, instanceCount::UInt32, firstIndex::UInt32, baseVertex::Int32, firstInstance::UInt32)::Cvoid
end

function wgpuRenderPassEncoderDrawIndexedIndirect(renderPassEncoder, indirectBuffer, indirectOffset)
    @ccall libwgpu_native.wgpuRenderPassEncoderDrawIndexedIndirect(renderPassEncoder::WGPURenderPassEncoder, indirectBuffer::WGPUBuffer, indirectOffset::UInt64)::Cvoid
end

function wgpuRenderPassEncoderDrawIndirect(renderPassEncoder, indirectBuffer, indirectOffset)
    @ccall libwgpu_native.wgpuRenderPassEncoderDrawIndirect(renderPassEncoder::WGPURenderPassEncoder, indirectBuffer::WGPUBuffer, indirectOffset::UInt64)::Cvoid
end

function wgpuRenderPassEncoderEnd(renderPassEncoder)
    @ccall libwgpu_native.wgpuRenderPassEncoderEnd(renderPassEncoder::WGPURenderPassEncoder)::Cvoid
end

function wgpuRenderPassEncoderEndOcclusionQuery(renderPassEncoder)
    @ccall libwgpu_native.wgpuRenderPassEncoderEndOcclusionQuery(renderPassEncoder::WGPURenderPassEncoder)::Cvoid
end

function wgpuRenderPassEncoderExecuteBundles(renderPassEncoder, bundleCount, bundles)
    @ccall libwgpu_native.wgpuRenderPassEncoderExecuteBundles(renderPassEncoder::WGPURenderPassEncoder, bundleCount::Csize_t, bundles::Ptr{WGPURenderBundle})::Cvoid
end

function wgpuRenderPassEncoderInsertDebugMarker(renderPassEncoder, markerLabel)
    @ccall libwgpu_native.wgpuRenderPassEncoderInsertDebugMarker(renderPassEncoder::WGPURenderPassEncoder, markerLabel::WGPUStringView)::Cvoid
end

function wgpuRenderPassEncoderPopDebugGroup(renderPassEncoder)
    @ccall libwgpu_native.wgpuRenderPassEncoderPopDebugGroup(renderPassEncoder::WGPURenderPassEncoder)::Cvoid
end

function wgpuRenderPassEncoderPushDebugGroup(renderPassEncoder, groupLabel)
    @ccall libwgpu_native.wgpuRenderPassEncoderPushDebugGroup(renderPassEncoder::WGPURenderPassEncoder, groupLabel::WGPUStringView)::Cvoid
end

function wgpuRenderPassEncoderSetBindGroup(renderPassEncoder, groupIndex, group, dynamicOffsetCount, dynamicOffsets)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetBindGroup(renderPassEncoder::WGPURenderPassEncoder, groupIndex::UInt32, group::WGPUBindGroup, dynamicOffsetCount::Csize_t, dynamicOffsets::Ptr{UInt32})::Cvoid
end

"""
    wgpuRenderPassEncoderSetBlendConstant(renderPassEncoder, color)

# Arguments
* `color`: The RGBA blend constant. Represents an `f32` color using DoubleAsSupertype.
"""
function wgpuRenderPassEncoderSetBlendConstant(renderPassEncoder, color)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetBlendConstant(renderPassEncoder::WGPURenderPassEncoder, color::Ptr{WGPUColor})::Cvoid
end

function wgpuRenderPassEncoderSetImmediates(renderPassEncoder, offset, data, size)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetImmediates(renderPassEncoder::WGPURenderPassEncoder, offset::UInt32, data::Ptr{Cvoid}, size::Csize_t)::Cvoid
end

function wgpuRenderPassEncoderSetIndexBuffer(renderPassEncoder, buffer, format, offset, size)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetIndexBuffer(renderPassEncoder::WGPURenderPassEncoder, buffer::WGPUBuffer, format::WGPUIndexFormat, offset::UInt64, size::UInt64)::Cvoid
end

function wgpuRenderPassEncoderSetLabel(renderPassEncoder, label)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetLabel(renderPassEncoder::WGPURenderPassEncoder, label::WGPUStringView)::Cvoid
end

function wgpuRenderPassEncoderSetPipeline(renderPassEncoder, pipeline)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetPipeline(renderPassEncoder::WGPURenderPassEncoder, pipeline::WGPURenderPipeline)::Cvoid
end

function wgpuRenderPassEncoderSetScissorRect(renderPassEncoder, x, y, width, height)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetScissorRect(renderPassEncoder::WGPURenderPassEncoder, x::UInt32, y::UInt32, width::UInt32, height::UInt32)::Cvoid
end

function wgpuRenderPassEncoderSetStencilReference(renderPassEncoder, reference)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetStencilReference(renderPassEncoder::WGPURenderPassEncoder, reference::UInt32)::Cvoid
end

function wgpuRenderPassEncoderSetVertexBuffer(renderPassEncoder, slot, buffer, offset, size)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetVertexBuffer(renderPassEncoder::WGPURenderPassEncoder, slot::UInt32, buffer::WGPUBuffer, offset::UInt64, size::UInt64)::Cvoid
end

"""
    wgpuRenderPassEncoderSetViewport(renderPassEncoder, x, y, width, height, minDepth, maxDepth)

TODO

If any argument is non-finite, produces a NonFiniteFloatValueError.
"""
function wgpuRenderPassEncoderSetViewport(renderPassEncoder, x, y, width, height, minDepth, maxDepth)
    @ccall libwgpu_native.wgpuRenderPassEncoderSetViewport(renderPassEncoder::WGPURenderPassEncoder, x::Cfloat, y::Cfloat, width::Cfloat, height::Cfloat, minDepth::Cfloat, maxDepth::Cfloat)::Cvoid
end

function wgpuRenderPassEncoderAddRef(renderPassEncoder)
    @ccall libwgpu_native.wgpuRenderPassEncoderAddRef(renderPassEncoder::WGPURenderPassEncoder)::Cvoid
end

function wgpuRenderPassEncoderRelease(renderPassEncoder)
    @ccall libwgpu_native.wgpuRenderPassEncoderRelease(renderPassEncoder::WGPURenderPassEncoder)::Cvoid
end

"""
    wgpuRenderPipelineGetBindGroupLayout(renderPipeline, groupIndex)

` WGPURenderPipelineMethods WGPURenderPipeline methods`

Functions whose first argument has type [`WGPURenderPipeline`](@ref).

@{

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuRenderPipelineGetBindGroupLayout(renderPipeline, groupIndex)
    @ccall libwgpu_native.wgpuRenderPipelineGetBindGroupLayout(renderPipeline::WGPURenderPipeline, groupIndex::UInt32)::WGPUBindGroupLayout
end

function wgpuRenderPipelineSetLabel(renderPipeline, label)
    @ccall libwgpu_native.wgpuRenderPipelineSetLabel(renderPipeline::WGPURenderPipeline, label::WGPUStringView)::Cvoid
end

function wgpuRenderPipelineAddRef(renderPipeline)
    @ccall libwgpu_native.wgpuRenderPipelineAddRef(renderPipeline::WGPURenderPipeline)::Cvoid
end

function wgpuRenderPipelineRelease(renderPipeline)
    @ccall libwgpu_native.wgpuRenderPipelineRelease(renderPipeline::WGPURenderPipeline)::Cvoid
end

"""
    wgpuSamplerSetLabel(sampler, label)

` WGPUSamplerMethods WGPUSampler methods`

Functions whose first argument has type [`WGPUSampler`](@ref).

@{
"""
function wgpuSamplerSetLabel(sampler, label)
    @ccall libwgpu_native.wgpuSamplerSetLabel(sampler::WGPUSampler, label::WGPUStringView)::Cvoid
end

function wgpuSamplerAddRef(sampler)
    @ccall libwgpu_native.wgpuSamplerAddRef(sampler::WGPUSampler)::Cvoid
end

function wgpuSamplerRelease(sampler)
    @ccall libwgpu_native.wgpuSamplerRelease(sampler::WGPUSampler)::Cvoid
end

"""
    wgpuShaderModuleGetCompilationInfo(shaderModule, callbackInfo)

` WGPUShaderModuleMethods WGPUShaderModule methods`

Functions whose first argument has type [`WGPUShaderModule`](@ref).

@{
"""
function wgpuShaderModuleGetCompilationInfo(shaderModule, callbackInfo)
    @ccall libwgpu_native.wgpuShaderModuleGetCompilationInfo(shaderModule::WGPUShaderModule, callbackInfo::WGPUCompilationInfoCallbackInfo)::WGPUFuture
end

function wgpuShaderModuleSetLabel(shaderModule, label)
    @ccall libwgpu_native.wgpuShaderModuleSetLabel(shaderModule::WGPUShaderModule, label::WGPUStringView)::Cvoid
end

function wgpuShaderModuleAddRef(shaderModule)
    @ccall libwgpu_native.wgpuShaderModuleAddRef(shaderModule::WGPUShaderModule)::Cvoid
end

function wgpuShaderModuleRelease(shaderModule)
    @ccall libwgpu_native.wgpuShaderModuleRelease(shaderModule::WGPUShaderModule)::Cvoid
end

"""
    wgpuSupportedFeaturesFreeMembers(supportedFeatures)

` WGPUSupportedFeaturesMethods WGPUSupportedFeatures methods`

Functions whose first argument has type [`WGPUSupportedFeatures`](@ref).

@{

Frees members which were allocated by the API.
"""
function wgpuSupportedFeaturesFreeMembers(supportedFeatures)
    @ccall libwgpu_native.wgpuSupportedFeaturesFreeMembers(supportedFeatures::WGPUSupportedFeatures)::Cvoid
end

"""
    wgpuSupportedInstanceFeaturesFreeMembers(supportedInstanceFeatures)

` WGPUSupportedInstanceFeaturesMethods WGPUSupportedInstanceFeatures methods`

Functions whose first argument has type [`WGPUSupportedInstanceFeatures`](@ref).

@{

Frees members which were allocated by the API.
"""
function wgpuSupportedInstanceFeaturesFreeMembers(supportedInstanceFeatures)
    @ccall libwgpu_native.wgpuSupportedInstanceFeaturesFreeMembers(supportedInstanceFeatures::WGPUSupportedInstanceFeatures)::Cvoid
end

"""
    wgpuSupportedWGSLLanguageFeaturesFreeMembers(supportedWGSLLanguageFeatures)

` WGPUSupportedWGSLLanguageFeaturesMethods WGPUSupportedWGSLLanguageFeatures methods`

Functions whose first argument has type [`WGPUSupportedWGSLLanguageFeatures`](@ref).

@{

Frees members which were allocated by the API.
"""
function wgpuSupportedWGSLLanguageFeaturesFreeMembers(supportedWGSLLanguageFeatures)
    @ccall libwgpu_native.wgpuSupportedWGSLLanguageFeaturesFreeMembers(supportedWGSLLanguageFeatures::WGPUSupportedWGSLLanguageFeatures)::Cvoid
end

"""
    wgpuSurfaceConfigure(surface, config)

` WGPUSurfaceMethods WGPUSurface methods`

Functions whose first argument has type [`WGPUSurface`](@ref).

@{

Configures parameters for rendering to `surface`. Produces a DeviceError for all content-timeline errors defined by the WebGPU specification.

See Surface-Configuration for more details.

# Arguments
* `config`: The new configuration to use.
"""
function wgpuSurfaceConfigure(surface, config)
    @ccall libwgpu_native.wgpuSurfaceConfigure(surface::WGPUSurface, config::Ptr{WGPUSurfaceConfiguration})::Cvoid
end

"""
    wgpuSurfaceGetCapabilities(surface, adapter, capabilities)

Provides information on how `adapter` is able to use `surface`. See Surface-Capabilities for more details.

# Arguments
* `adapter`: The WGPUAdapter to get capabilities for presenting to this WGPUSurface.
* `capabilities`: The structure to fill capabilities in. It may contain memory allocations so wgpuSurfaceCapabilitiesFreeMembers must be called to avoid memory leaks. This parameter is ReturnedWithOwnership.
# Returns
Indicates if there was an OutStructChainError.
"""
function wgpuSurfaceGetCapabilities(surface, adapter, capabilities)
    @ccall libwgpu_native.wgpuSurfaceGetCapabilities(surface::WGPUSurface, adapter::WGPUAdapter, capabilities::Ptr{WGPUSurfaceCapabilities})::WGPUStatus
end

"""
    wgpuSurfaceGetCurrentTexture(surface, surfaceTexture)

Returns the WGPUTexture to render to `surface` this frame along with metadata on the frame. Returns `NULL` and WGPUSurfaceGetCurrentTextureStatus_Error if the surface is not configured.

See Surface-Presenting for more details.

# Arguments
* `surfaceTexture`: The structure to fill the WGPUTexture and metadata in.
"""
function wgpuSurfaceGetCurrentTexture(surface, surfaceTexture)
    @ccall libwgpu_native.wgpuSurfaceGetCurrentTexture(surface::WGPUSurface, surfaceTexture::Ptr{WGPUSurfaceTexture})::Cvoid
end

"""
    wgpuSurfacePresent(surface)

Shows `surface`'s current texture to the user. See Surface-Presenting for more details.

# Returns
Returns WGPUStatus_Error if the surface doesn't have a current texture.
"""
function wgpuSurfacePresent(surface)
    @ccall libwgpu_native.wgpuSurfacePresent(surface::WGPUSurface)::WGPUStatus
end

"""
    wgpuSurfaceSetLabel(surface, label)

Modifies the label used to refer to `surface`.

# Arguments
* `label`: The new label.
"""
function wgpuSurfaceSetLabel(surface, label)
    @ccall libwgpu_native.wgpuSurfaceSetLabel(surface::WGPUSurface, label::WGPUStringView)::Cvoid
end

"""
    wgpuSurfaceUnconfigure(surface)

Removes the configuration for `surface`. See Surface-Configuration for more details.
"""
function wgpuSurfaceUnconfigure(surface)
    @ccall libwgpu_native.wgpuSurfaceUnconfigure(surface::WGPUSurface)::Cvoid
end

function wgpuSurfaceAddRef(surface)
    @ccall libwgpu_native.wgpuSurfaceAddRef(surface::WGPUSurface)::Cvoid
end

function wgpuSurfaceRelease(surface)
    @ccall libwgpu_native.wgpuSurfaceRelease(surface::WGPUSurface)::Cvoid
end

"""
    wgpuSurfaceCapabilitiesFreeMembers(surfaceCapabilities)

` WGPUSurfaceCapabilitiesMethods WGPUSurfaceCapabilities methods`

Functions whose first argument has type [`WGPUSurfaceCapabilities`](@ref).

@{

Frees members which were allocated by the API.
"""
function wgpuSurfaceCapabilitiesFreeMembers(surfaceCapabilities)
    @ccall libwgpu_native.wgpuSurfaceCapabilitiesFreeMembers(surfaceCapabilities::WGPUSurfaceCapabilities)::Cvoid
end

"""
    wgpuTextureCreateView(texture, descriptor)

` WGPUTextureMethods WGPUTexture methods`

Functions whose first argument has type [`WGPUTexture`](@ref).

@{

# Returns
This value is ReturnedWithOwnership.
"""
function wgpuTextureCreateView(texture, descriptor)
    @ccall libwgpu_native.wgpuTextureCreateView(texture::WGPUTexture, descriptor::Ptr{WGPUTextureViewDescriptor})::WGPUTextureView
end

function wgpuTextureDestroy(texture)
    @ccall libwgpu_native.wgpuTextureDestroy(texture::WGPUTexture)::Cvoid
end

function wgpuTextureGetDepthOrArrayLayers(texture)
    @ccall libwgpu_native.wgpuTextureGetDepthOrArrayLayers(texture::WGPUTexture)::UInt32
end

function wgpuTextureGetDimension(texture)
    @ccall libwgpu_native.wgpuTextureGetDimension(texture::WGPUTexture)::WGPUTextureDimension
end

function wgpuTextureGetFormat(texture)
    @ccall libwgpu_native.wgpuTextureGetFormat(texture::WGPUTexture)::WGPUTextureFormat
end

function wgpuTextureGetHeight(texture)
    @ccall libwgpu_native.wgpuTextureGetHeight(texture::WGPUTexture)::UInt32
end

function wgpuTextureGetMipLevelCount(texture)
    @ccall libwgpu_native.wgpuTextureGetMipLevelCount(texture::WGPUTexture)::UInt32
end

function wgpuTextureGetSampleCount(texture)
    @ccall libwgpu_native.wgpuTextureGetSampleCount(texture::WGPUTexture)::UInt32
end

function wgpuTextureGetTextureBindingViewDimension(texture)
    @ccall libwgpu_native.wgpuTextureGetTextureBindingViewDimension(texture::WGPUTexture)::WGPUTextureViewDimension
end

function wgpuTextureGetUsage(texture)
    @ccall libwgpu_native.wgpuTextureGetUsage(texture::WGPUTexture)::WGPUTextureUsage
end

function wgpuTextureGetWidth(texture)
    @ccall libwgpu_native.wgpuTextureGetWidth(texture::WGPUTexture)::UInt32
end

function wgpuTextureSetLabel(texture, label)
    @ccall libwgpu_native.wgpuTextureSetLabel(texture::WGPUTexture, label::WGPUStringView)::Cvoid
end

function wgpuTextureAddRef(texture)
    @ccall libwgpu_native.wgpuTextureAddRef(texture::WGPUTexture)::Cvoid
end

function wgpuTextureRelease(texture)
    @ccall libwgpu_native.wgpuTextureRelease(texture::WGPUTexture)::Cvoid
end

"""
    wgpuTextureViewSetLabel(textureView, label)

` WGPUTextureViewMethods WGPUTextureView methods`

Functions whose first argument has type [`WGPUTextureView`](@ref).

@{
"""
function wgpuTextureViewSetLabel(textureView, label)
    @ccall libwgpu_native.wgpuTextureViewSetLabel(textureView::WGPUTextureView, label::WGPUStringView)::Cvoid
end

function wgpuTextureViewAddRef(textureView)
    @ccall libwgpu_native.wgpuTextureViewAddRef(textureView::WGPUTextureView)::Cvoid
end

function wgpuTextureViewRelease(textureView)
    @ccall libwgpu_native.wgpuTextureViewRelease(textureView::WGPUTextureView)::Cvoid
end

struct WGPUNativeLimits
    chain::WGPUChainedStruct
    maxNonSamplerBindings::UInt32
    maxBindingArrayElementsPerShaderStage::UInt32
    maxBindingArraySamplerElementsPerShaderStage::UInt32
    maxMultiviewViewCount::UInt32
end

@cenum WGPUNativeSType::UInt32 begin
    WGPUSType_DeviceExtras = 196609
    WGPUSType_NativeLimits = 196610
    WGPUSType_ShaderSourceGLSL = 196611
    WGPUSType_InstanceExtras = 196612
    WGPUSType_BindGroupEntryExtras = 196613
    WGPUSType_BindGroupLayoutEntryExtras = 196614
    WGPUSType_QuerySetDescriptorExtras = 196615
    WGPUSType_SurfaceConfigurationExtras = 196616
    WGPUSType_SurfaceSourceSwapChainPanel = 196617
    WGPUSType_PrimitiveStateExtras = 196618
    WGPUSType_SamplerDescriptorExtras = 196619
    WGPUNativeSType_Force32 = 2147483647
end

"""
    WGPUNativeSurfaceGetCurrentTextureStatus

Additional surface-get-current-texture status codes defined by wgpu-native.

These extend the standard [`WGPUSurfaceGetCurrentTextureStatus`](@ref) values.
"""
@cenum WGPUNativeSurfaceGetCurrentTextureStatus::UInt32 begin
    WGPUSurfaceGetCurrentTextureStatus_Occluded = 196609
    WGPUNativeSurfaceGetCurrentTextureStatus_Force32 = 2147483647
end

"""
    WGPUNativeFeature

Native-only device features.

These extend the standard [`WGPUFeatureName`](@ref) values and can be passed to [`WGPUDeviceDescriptor`](@ref)::requiredFeatures to request additional capabilities when creating a device.
"""
@cenum WGPUNativeFeature::UInt32 begin
    WGPUNativeFeature_Immediates = 196609
    WGPUNativeFeature_TextureAdapterSpecificFormatFeatures = 196610
    WGPUNativeFeature_MultiDrawIndirectCount = 196612
    WGPUNativeFeature_VertexWritableStorage = 196613
    WGPUNativeFeature_TextureBindingArray = 196614
    WGPUNativeFeature_SampledTextureAndStorageBufferArrayNonUniformIndexing = 196615
    WGPUNativeFeature_PipelineStatisticsQuery = 196616
    WGPUNativeFeature_StorageResourceBindingArray = 196617
    WGPUNativeFeature_PartiallyBoundBindingArray = 196618
    WGPUNativeFeature_TextureFormat16bitNorm = 196619
    WGPUNativeFeature_TextureCompressionAstcHdr = 196620
    WGPUNativeFeature_MappablePrimaryBuffers = 196622
    WGPUNativeFeature_BufferBindingArray = 196623
    WGPUNativeFeature_StorageTextureArrayNonUniformIndexing = 196624
    WGPUNativeFeature_AddressModeClampToZero = 196625
    WGPUNativeFeature_AddressModeClampToBorder = 196626
    WGPUNativeFeature_PolygonModeLine = 196627
    WGPUNativeFeature_PolygonModePoint = 196628
    WGPUNativeFeature_ConservativeRasterization = 196629
    WGPUNativeFeature_ClearTexture = 196630
    WGPUNativeFeature_Multiview = 196632
    WGPUNativeFeature_VertexAttribute64bit = 196633
    WGPUNativeFeature_TextureFormatNv12 = 196634
    WGPUNativeFeature_RayQuery = 196636
    WGPUNativeFeature_ShaderF64 = 196637
    WGPUNativeFeature_ShaderI16 = 196638
    WGPUNativeFeature_ShaderEarlyDepthTest = 196640
    WGPUNativeFeature_Subgroup = 196641
    WGPUNativeFeature_SubgroupVertex = 196642
    WGPUNativeFeature_SubgroupBarrier = 196643
    WGPUNativeFeature_TimestampQueryInsideEncoders = 196644
    WGPUNativeFeature_TimestampQueryInsidePasses = 196645
    WGPUNativeFeature_ShaderInt64 = 196646
    WGPUNativeFeature_ShaderFloat32Atomic = 196647
    WGPUNativeFeature_TextureAtomic = 196648
    WGPUNativeFeature_TextureFormatP010 = 196649
    WGPUNativeFeature_PipelineCache = 196651
    WGPUNativeFeature_ShaderInt64AtomicMinMax = 196652
    WGPUNativeFeature_ShaderInt64AtomicAllOps = 196653
    WGPUNativeFeature_TextureInt64Atomic = 196656
    WGPUNativeFeature_ShaderBarycentrics = 196663
    WGPUNativeFeature_SelectiveMultiview = 196664
    WGPUNativeFeature_MultisampleArray = 196666
    WGPUNativeFeature_CooperativeMatrix = 196667
    WGPUNativeFeature_ShaderPerVertex = 196668
    WGPUNativeFeature_ShaderDrawIndex = 196669
    WGPUNativeFeature_AccelerationStructureBindingArray = 196670
    WGPUNativeFeature_MemoryDecorationCoherent = 196671
    WGPUNativeFeature_MemoryDecorationVolatile = 196672
    WGPUNativeFeature_Force32 = 2147483647
end

@cenum WGPULogLevel::UInt32 begin
    WGPULogLevel_Off = 0
    WGPULogLevel_Error = 1
    WGPULogLevel_Warn = 2
    WGPULogLevel_Info = 3
    WGPULogLevel_Debug = 4
    WGPULogLevel_Trace = 5
    WGPULogLevel_Force32 = 2147483647
end

"""
Bitflags selecting which graphics backends the WGPUInstance should enable.

Pass in the `backends` field of WGPUInstanceExtras.
"""
const WGPUInstanceBackend = WGPUFlags

"""
Bitflags controlling instance debugging and validation behavior.

These are not part of the WebGPU standard.

Pass in the `flags` field of WGPUInstanceExtras.
"""
const WGPUInstanceFlag = WGPUFlags

@cenum WGPUDx12Compiler::UInt32 begin
    WGPUDx12Compiler_Undefined = 0
    WGPUDx12Compiler_Fxc = 1
    WGPUDx12Compiler_Dxc = 2
    WGPUDx12Compiler_Force32 = 2147483647
end

@cenum WGPUGles3MinorVersion::UInt32 begin
    WGPUGles3MinorVersion_Automatic = 0
    WGPUGles3MinorVersion_Version0 = 1
    WGPUGles3MinorVersion_Version1 = 2
    WGPUGles3MinorVersion_Version2 = 3
    WGPUGles3MinorVersion_Force32 = 2147483647
end

@cenum WGPUPipelineStatisticName::UInt32 begin
    WGPUPipelineStatisticName_VertexShaderInvocations = 0
    WGPUPipelineStatisticName_ClipperInvocations = 1
    WGPUPipelineStatisticName_ClipperPrimitivesOut = 2
    WGPUPipelineStatisticName_FragmentShaderInvocations = 3
    WGPUPipelineStatisticName_ComputeShaderInvocations = 4
    WGPUPipelineStatisticName_Force32 = 2147483647
end

@cenum WGPUNativeQueryType::UInt32 begin
    WGPUNativeQueryType_PipelineStatistics = 196608
    WGPUNativeQueryType_Force32 = 2147483647
end

@cenum WGPUDxcMaxShaderModel::UInt32 begin
    WGPUDxcMaxShaderModel_V6_0 = 0
    WGPUDxcMaxShaderModel_V6_1 = 1
    WGPUDxcMaxShaderModel_V6_2 = 2
    WGPUDxcMaxShaderModel_V6_3 = 3
    WGPUDxcMaxShaderModel_V6_4 = 4
    WGPUDxcMaxShaderModel_V6_5 = 5
    WGPUDxcMaxShaderModel_V6_6 = 6
    WGPUDxcMaxShaderModel_V6_7 = 7
    WGPUDxcMaxShaderModel_Force32 = 2147483647
end

@cenum WGPUGLFenceBehaviour::UInt32 begin
    WGPUGLFenceBehaviour_Normal = 0
    WGPUGLFenceBehaviour_AutoFinish = 1
    WGPUGLFenceBehaviour_Force32 = 2147483647
end

@cenum WGPUDx12SwapchainKind::UInt32 begin
    WGPUDx12SwapchainKind_Undefined = 0
    WGPUDx12SwapchainKind_DxgiFromHwnd = 1
    WGPUDx12SwapchainKind_DxgiFromVisual = 2
    WGPUDx12SwapchainKind_Force32 = 2147483647
end

"""
    WGPUNativeDisplayHandleType

Discriminant for WGPUNativeDisplayHandle.

Identifies which platform's display connection is stored in the tagged union. Use WGPUNativeDisplayHandleType_None (the default when zero-initialized) when no display handle is needed. Platforms with no display connection data (Windows, macOS, iOS, Android) should use WGPUNativeDisplayHandleType_None.
"""
@cenum WGPUNativeDisplayHandleType::UInt32 begin
    WGPUNativeDisplayHandleType_None = 0
    WGPUNativeDisplayHandleType_Xlib = 1
    WGPUNativeDisplayHandleType_Xcb = 2
    WGPUNativeDisplayHandleType_Wayland = 3
    WGPUNativeDisplayHandleType_Force32 = 2147483647
end

"""
    WGPUXlibDisplayHandle

Xlib display connection data for WGPUNativeDisplayHandle.
"""
struct WGPUXlibDisplayHandle
    display::Ptr{Cvoid}
    screen::Cint
end

"""
    WGPUXcbDisplayHandle

XCB display connection data for WGPUNativeDisplayHandle.
"""
struct WGPUXcbDisplayHandle
    connection::Ptr{Cvoid}
    screen::Cint
end

"""
    WGPUWaylandDisplayHandle

Wayland display connection data for WGPUNativeDisplayHandle.
"""
struct WGPUWaylandDisplayHandle
    display::Ptr{Cvoid}
end

struct __JL_Ctag_3
    data::NTuple{16, UInt8}
end

function Base.getproperty(x::Ptr{__JL_Ctag_3}, f::Symbol)
    f === :xlib && return Ptr{WGPUXlibDisplayHandle}(x + 0)
    f === :xcb && return Ptr{WGPUXcbDisplayHandle}(x + 0)
    f === :wayland && return Ptr{WGPUWaylandDisplayHandle}(x + 0)
    return getfield(x, f)
end

function Base.getproperty(x::__JL_Ctag_3, f::Symbol)
    r = Ref{__JL_Ctag_3}(x)
    ptr = Base.unsafe_convert(Ptr{__JL_Ctag_3}, r)
    fptr = getproperty(ptr, f)
    GC.@preserve r unsafe_load(fptr)
end

function Base.setproperty!(x::Ptr{__JL_Ctag_3}, f::Symbol, v)
    unsafe_store!(getproperty(x, f), v)
end

function Base.propertynames(x::__JL_Ctag_3, private::Bool = false)
    (:xlib, :xcb, :wayland, if private
            fieldnames(typeof(x))
        else
            ()
        end...)
end

"""
    WGPUNativeDisplayHandle

Platform display connection, passed as a field of WGPUInstanceExtras.

This is a tagged union. Set `type` to indicate which variant is active, then populate the corresponding field in `data`. Zero-initialization yields WGPUNativeDisplayHandleType_None, meaning no display handle is provided.

Currently required by the GLES backend when presenting on Wayland. Other backends ignore this field. If the instance is created with a display handle, all surfaces created from it must use the same display connection.
"""
struct WGPUNativeDisplayHandle
    data::NTuple{24, UInt8}
end

function Base.getproperty(x::Ptr{WGPUNativeDisplayHandle}, f::Symbol)
    f === :type && return Ptr{WGPUNativeDisplayHandleType}(x + 0)
    f === :data && return Ptr{__JL_Ctag_3}(x + 8)
    return getfield(x, f)
end

function Base.getproperty(x::WGPUNativeDisplayHandle, f::Symbol)
    r = Ref{WGPUNativeDisplayHandle}(x)
    ptr = Base.unsafe_convert(Ptr{WGPUNativeDisplayHandle}, r)
    fptr = getproperty(ptr, f)
    GC.@preserve r unsafe_load(fptr)
end

function Base.setproperty!(x::Ptr{WGPUNativeDisplayHandle}, f::Symbol, v)
    unsafe_store!(getproperty(x, f), v)
end

function Base.propertynames(x::WGPUNativeDisplayHandle, private::Bool = false)
    (:type, :data, if private
            fieldnames(typeof(x))
        else
            ()
        end...)
end

struct WGPUInstanceExtras
    data::NTuple{112, UInt8}
end

function Base.getproperty(x::Ptr{WGPUInstanceExtras}, f::Symbol)
    f === :chain && return Ptr{WGPUChainedStruct}(x + 0)
    f === :backends && return Ptr{WGPUInstanceBackend}(x + 16)
    f === :flags && return Ptr{WGPUInstanceFlag}(x + 24)
    f === :dx12ShaderCompiler && return Ptr{WGPUDx12Compiler}(x + 32)
    f === :gles3MinorVersion && return Ptr{WGPUGles3MinorVersion}(x + 36)
    f === :glFenceBehaviour && return Ptr{WGPUGLFenceBehaviour}(x + 40)
    f === :dxcPath && return Ptr{WGPUStringView}(x + 48)
    f === :dxcMaxShaderModel && return Ptr{WGPUDxcMaxShaderModel}(x + 64)
    f === :dx12PresentationSystem && return Ptr{WGPUDx12SwapchainKind}(x + 68)
    f === :budgetForDeviceCreation && return Ptr{Ptr{UInt8}}(x + 72)
    f === :budgetForDeviceLoss && return Ptr{Ptr{UInt8}}(x + 80)
    f === :displayHandle && return Ptr{WGPUNativeDisplayHandle}(x + 88)
    return getfield(x, f)
end

function Base.getproperty(x::WGPUInstanceExtras, f::Symbol)
    r = Ref{WGPUInstanceExtras}(x)
    ptr = Base.unsafe_convert(Ptr{WGPUInstanceExtras}, r)
    fptr = getproperty(ptr, f)
    GC.@preserve r unsafe_load(fptr)
end

function Base.setproperty!(x::Ptr{WGPUInstanceExtras}, f::Symbol, v)
    unsafe_store!(getproperty(x, f), v)
end

function Base.propertynames(x::WGPUInstanceExtras, private::Bool = false)
    (:chain, :backends, :flags, :dx12ShaderCompiler, :gles3MinorVersion, :glFenceBehaviour, :dxcPath, :dxcMaxShaderModel, :dx12PresentationSystem, :budgetForDeviceCreation, :budgetForDeviceLoss, :displayHandle, if private
            fieldnames(typeof(x))
        else
            ()
        end...)
end

struct WGPUDeviceExtras
    chain::WGPUChainedStruct
    tracePath::WGPUStringView
end

"""
Identifier for a particular call to wgpuQueueSubmitForIndex.

Can be passed to wgpuDevicePoll to block until a particular submission has finished execution.

This type is unique to wgpu-native; there is no analogue in the WebGPU specification.
"""
const WGPUSubmissionIndex = UInt64

struct WGPUShaderDefine
    name::WGPUStringView
    value::WGPUStringView
end

struct WGPUShaderSourceGLSL
    chain::WGPUChainedStruct
    stage::WGPUShaderStage
    code::WGPUStringView
    defineCount::UInt32
    defines::Ptr{WGPUShaderDefine}
end

struct WGPUShaderModuleDescriptorSpirV
    label::WGPUStringView
    sourceSize::UInt32
    source::Ptr{UInt32}
end

struct WGPURegistryReport
    numAllocated::Csize_t
    numKeptFromUser::Csize_t
    numReleasedFromUser::Csize_t
    elementSize::Csize_t
end

struct WGPUHubReport
    adapters::WGPURegistryReport
    devices::WGPURegistryReport
    queues::WGPURegistryReport
    pipelineLayouts::WGPURegistryReport
    shaderModules::WGPURegistryReport
    bindGroupLayouts::WGPURegistryReport
    bindGroups::WGPURegistryReport
    commandBuffers::WGPURegistryReport
    renderBundles::WGPURegistryReport
    renderPipelines::WGPURegistryReport
    computePipelines::WGPURegistryReport
    pipelineCaches::WGPURegistryReport
    querySets::WGPURegistryReport
    buffers::WGPURegistryReport
    textures::WGPURegistryReport
    textureViews::WGPURegistryReport
    samplers::WGPURegistryReport
end

struct WGPUGlobalReport
    surfaces::WGPURegistryReport
    hub::WGPUHubReport
end

struct WGPUInstanceEnumerateAdapterOptions
    nextInChain::Ptr{WGPUChainedStruct}
    backends::WGPUInstanceBackend
end

struct WGPUBindGroupEntryExtras
    chain::WGPUChainedStruct
    buffers::Ptr{WGPUBuffer}
    bufferCount::Csize_t
    samplers::Ptr{WGPUSampler}
    samplerCount::Csize_t
    textureViews::Ptr{WGPUTextureView}
    textureViewCount::Csize_t
end

struct WGPUBindGroupLayoutEntryExtras
    chain::WGPUChainedStruct
    count::UInt32
end

struct WGPUQuerySetDescriptorExtras
    chain::WGPUChainedStruct
    pipelineStatistics::Ptr{WGPUPipelineStatisticName}
    pipelineStatisticCount::Csize_t
end

struct WGPUSurfaceConfigurationExtras
    chain::WGPUChainedStruct
    desiredMaximumFrameLatency::UInt32
end

"""
    WGPUSurfaceSourceSwapChainPanel

Chained in WGPUSurfaceDescriptor to make a WGPUSurface wrapping a WinUI [`SwapChainPanel`](https://learn.microsoft.com/en-us/windows/windows-app-sdk/api/winrt/microsoft.ui.xaml.controls.swapchainpanel).
"""
struct WGPUSurfaceSourceSwapChainPanel
    chain::WGPUChainedStruct
    panelNative::Ptr{Cvoid}
end

@cenum WGPUPolygonMode::UInt32 begin
    WGPUPolygonMode_Fill = 0
    WGPUPolygonMode_Line = 1
    WGPUPolygonMode_Point = 2
end

struct WGPUPrimitiveStateExtras
    chain::WGPUChainedStruct
    polygonMode::WGPUPolygonMode
    conservative::WGPUBool
end

# typedef void ( * WGPULogCallback ) ( WGPULogLevel level , WGPUStringView message , void * userdata )
const WGPULogCallback = Ptr{Cvoid}

@cenum WGPUNativeTextureFormat::UInt32 begin
    WGPUNativeTextureFormat_NV12 = 196615
    WGPUNativeTextureFormat_P010 = 196616
end

struct WGPUImageSubresourceRange
    aspect::WGPUTextureAspect
    baseMipLevel::UInt32
    mipLevelCount::UInt32
    baseArrayLayer::UInt32
    arrayLayerCount::UInt32
end

"""
Describes how shader bound checks should be performed.
"""
const WGPUShaderRuntimeChecks = WGPUFlags

@cenum WGPUNativeAddressMode::UInt32 begin
    WGPUNativeAddressMode_ClampToBorder = 4
    WGPUNativeAddressMode_Force32 = 2147483647
end

@cenum WGPUSamplerBorderColor::UInt32 begin
    WGPUSamplerBorderColor_Undefined = 0
    WGPUSamplerBorderColor_TransparentBlack = 1
    WGPUSamplerBorderColor_OpaqueBlack = 2
    WGPUSamplerBorderColor_OpaqueWhite = 3
    WGPUSamplerBorderColor_Zero = 4
    WGPUSamplerBorderColor_Force32 = 2147483647
end

struct WGPUSamplerDescriptorExtras
    chain::WGPUChainedStruct
    samplerBorderColor::WGPUSamplerBorderColor
end

function wgpuGenerateReport(instance, report)
    @ccall libwgpu_native.wgpuGenerateReport(instance::WGPUInstance, report::Ptr{WGPUGlobalReport})::Cvoid
end

function wgpuInstanceEnumerateAdapters(instance, options, adapters)
    @ccall libwgpu_native.wgpuInstanceEnumerateAdapters(instance::WGPUInstance, options::Ptr{WGPUInstanceEnumerateAdapterOptions}, adapters::Ptr{WGPUAdapter})::Csize_t
end

function wgpuQueueSubmitForIndex(queue, commandCount, commands)
    @ccall libwgpu_native.wgpuQueueSubmitForIndex(queue::WGPUQueue, commandCount::Csize_t, commands::Ptr{WGPUCommandBuffer})::WGPUSubmissionIndex
end

function wgpuQueueGetTimestampPeriod(queue)
    @ccall libwgpu_native.wgpuQueueGetTimestampPeriod(queue::WGPUQueue)::Cfloat
end

function wgpuDevicePoll(device, wait, submissionIndex)
    @ccall libwgpu_native.wgpuDevicePoll(device::WGPUDevice, wait::WGPUBool, submissionIndex::Ptr{WGPUSubmissionIndex})::WGPUBool
end

function wgpuDeviceCreateShaderModuleSpirV(device, descriptor)
    @ccall libwgpu_native.wgpuDeviceCreateShaderModuleSpirV(device::WGPUDevice, descriptor::Ptr{WGPUShaderModuleDescriptorSpirV})::WGPUShaderModule
end

function wgpuSetLogCallback(callback, userdata)
    @ccall libwgpu_native.wgpuSetLogCallback(callback::WGPULogCallback, userdata::Ptr{Cvoid})::Cvoid
end

function wgpuSetLogLevel(level)
    @ccall libwgpu_native.wgpuSetLogLevel(level::WGPULogLevel)::Cvoid
end

function wgpuGetVersion()
    @ccall libwgpu_native.wgpuGetVersion()::UInt32
end

"""
    wgpuDeviceGetNativeMetalDevice(device)

Returns the backend-native `id<MTLDevice>` as an opaque pointer.

The returned pointer is borrowed and remains valid only while `device` is alive. Ownership is retained by wgpu-native; callers must not release or destroy it. Returns NULL when the active backend is not Metal or when the handle is unavailable.
"""
function wgpuDeviceGetNativeMetalDevice(device)
    @ccall libwgpu_native.wgpuDeviceGetNativeMetalDevice(device::WGPUDevice)::Ptr{Cvoid}
end

"""
    wgpuQueueGetNativeMetalCommandQueue(queue)

Returns the backend-native `id<MTLCommandQueue>` as an opaque pointer.

The returned pointer is borrowed and remains valid only while `queue` is alive. Ownership is retained by wgpu-native; callers must not release or destroy it. Returns NULL when the active backend is not Metal or when the handle is unavailable.
"""
function wgpuQueueGetNativeMetalCommandQueue(queue)
    @ccall libwgpu_native.wgpuQueueGetNativeMetalCommandQueue(queue::WGPUQueue)::Ptr{Cvoid}
end

"""
    wgpuTextureGetNativeMetalTexture(texture)

Returns the backend-native `id<MTLTexture>` as an opaque pointer.

The returned pointer is borrowed and remains valid only while `texture` is alive. Ownership is retained by wgpu-native; callers must not release or destroy it. Returns NULL when the active backend is not Metal or when the handle is unavailable.
"""
function wgpuTextureGetNativeMetalTexture(texture)
    @ccall libwgpu_native.wgpuTextureGetNativeMetalTexture(texture::WGPUTexture)::Ptr{Cvoid}
end

function wgpuRenderPassEncoderMultiDrawIndirect(encoder, buffer, offset, count)
    @ccall libwgpu_native.wgpuRenderPassEncoderMultiDrawIndirect(encoder::WGPURenderPassEncoder, buffer::WGPUBuffer, offset::UInt64, count::UInt32)::Cvoid
end

function wgpuRenderPassEncoderMultiDrawIndexedIndirect(encoder, buffer, offset, count)
    @ccall libwgpu_native.wgpuRenderPassEncoderMultiDrawIndexedIndirect(encoder::WGPURenderPassEncoder, buffer::WGPUBuffer, offset::UInt64, count::UInt32)::Cvoid
end

function wgpuRenderPassEncoderMultiDrawIndirectCount(encoder, buffer, offset, count_buffer, count_buffer_offset, max_count)
    @ccall libwgpu_native.wgpuRenderPassEncoderMultiDrawIndirectCount(encoder::WGPURenderPassEncoder, buffer::WGPUBuffer, offset::UInt64, count_buffer::WGPUBuffer, count_buffer_offset::UInt64, max_count::UInt32)::Cvoid
end

function wgpuRenderPassEncoderMultiDrawIndexedIndirectCount(encoder, buffer, offset, count_buffer, count_buffer_offset, max_count)
    @ccall libwgpu_native.wgpuRenderPassEncoderMultiDrawIndexedIndirectCount(encoder::WGPURenderPassEncoder, buffer::WGPUBuffer, offset::UInt64, count_buffer::WGPUBuffer, count_buffer_offset::UInt64, max_count::UInt32)::Cvoid
end

function wgpuComputePassEncoderBeginPipelineStatisticsQuery(computePassEncoder, querySet, queryIndex)
    @ccall libwgpu_native.wgpuComputePassEncoderBeginPipelineStatisticsQuery(computePassEncoder::WGPUComputePassEncoder, querySet::WGPUQuerySet, queryIndex::UInt32)::Cvoid
end

function wgpuComputePassEncoderEndPipelineStatisticsQuery(computePassEncoder)
    @ccall libwgpu_native.wgpuComputePassEncoderEndPipelineStatisticsQuery(computePassEncoder::WGPUComputePassEncoder)::Cvoid
end

function wgpuRenderPassEncoderBeginPipelineStatisticsQuery(renderPassEncoder, querySet, queryIndex)
    @ccall libwgpu_native.wgpuRenderPassEncoderBeginPipelineStatisticsQuery(renderPassEncoder::WGPURenderPassEncoder, querySet::WGPUQuerySet, queryIndex::UInt32)::Cvoid
end

function wgpuRenderPassEncoderEndPipelineStatisticsQuery(renderPassEncoder)
    @ccall libwgpu_native.wgpuRenderPassEncoderEndPipelineStatisticsQuery(renderPassEncoder::WGPURenderPassEncoder)::Cvoid
end

function wgpuComputePassEncoderWriteTimestamp(computePassEncoder, querySet, queryIndex)
    @ccall libwgpu_native.wgpuComputePassEncoderWriteTimestamp(computePassEncoder::WGPUComputePassEncoder, querySet::WGPUQuerySet, queryIndex::UInt32)::Cvoid
end

function wgpuRenderPassEncoderWriteTimestamp(renderPassEncoder, querySet, queryIndex)
    @ccall libwgpu_native.wgpuRenderPassEncoderWriteTimestamp(renderPassEncoder::WGPURenderPassEncoder, querySet::WGPUQuerySet, queryIndex::UInt32)::Cvoid
end

function wgpuDeviceStartGraphicsDebuggerCapture(device)
    @ccall libwgpu_native.wgpuDeviceStartGraphicsDebuggerCapture(device::WGPUDevice)::WGPUBool
end

function wgpuDeviceStopGraphicsDebuggerCapture(device)
    @ccall libwgpu_native.wgpuDeviceStopGraphicsDebuggerCapture(device::WGPUDevice)::Cvoid
end

function wgpuCommandEncoderClearTexture(commandEncoder, texture, range)
    @ccall libwgpu_native.wgpuCommandEncoderClearTexture(commandEncoder::WGPUCommandEncoder, texture::WGPUTexture, range::Ptr{WGPUImageSubresourceRange})::Cvoid
end

function wgpuDeviceCreateShaderModuleTrusted(device, descriptor, runtimeChecks)
    @ccall libwgpu_native.wgpuDeviceCreateShaderModuleTrusted(device::WGPUDevice, descriptor::Ptr{WGPUShaderModuleDescriptor}, runtimeChecks::WGPUShaderRuntimeChecks)::WGPUShaderModule
end

const WGPU_TRUE = UINT32_C(1)

const WGPU_FALSE = UINT32_C(0)

const WGPU_ARRAY_LAYER_COUNT_UNDEFINED = UINT32_MAX

const WGPU_COPY_STRIDE_UNDEFINED = UINT32_MAX

const WGPU_DEPTH_CLEAR_VALUE_UNDEFINED = NAN

const WGPU_DEPTH_SLICE_UNDEFINED = UINT32_MAX

const WGPU_LIMIT_U32_UNDEFINED = UINT32_MAX

const WGPU_LIMIT_U64_UNDEFINED = UINT64_MAX

const WGPU_MIP_LEVEL_COUNT_UNDEFINED = UINT32_MAX

const WGPU_QUERY_SET_INDEX_UNDEFINED = UINT32_MAX

const WGPU_WHOLE_SIZE = UINT64_MAX

end # module
