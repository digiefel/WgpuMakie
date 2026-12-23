# The messages of one update of a figure, written in MessagePack one after the other into one buffer. A
# zoom sends such an update in every frame. The screen therefore keeps the batch, and an update writes
# over the bytes of the last one, so that it allocates nothing:
#
#     first update    │ 4 bytes: length │ "op" "batch" │ "messages" │ a plot │ a plot │ an axis │
#     next update     │ 4 bytes: length │ "op" "batch" │ "messages" │ a plot │         ◀ `used`
#                       └──────────── written once ───────────────┘
#
# Write a message from `open!` to `close!`, one field after the other. This writes
# `Dict("op" => "remove_plot", "id" => 7)`:
#
#     message = open_message!(batch, "remove_plot")
#     field!(batch, "id", UInt64(7))
#     close!(batch, message)
mutable struct Batch
    bytes::Vector{UInt8}
    used::Int
    # The number of messages, and of the fields of the map that is open.
    messages::Int
    fields::Int
    # Whether the viewer reads large arrays where Julia keeps them, and the shares of those in the batch:
    # see `SHARES`.
    shares_arrays::Bool
    shares::Vector{UInt64}
    # What the viewer has once it got the batch: the id of the points of each plot, by the id of the
    # plot, and which plots are gone.
    points::Vector{Pair{UInt64, UInt64}}
    removed::Vector{UInt64}
    # The ids of the scenes, axes and plots with a message in this update.
    scenes_sent::Set{UInt64}
    axes_sent::Set{UInt64}
    plots_sent::Set{UInt64}
end
function Batch(; shares_arrays = false)
    batch = Batch(UInt8[], 0, 0, 0, shares_arrays, UInt64[], Pair{UInt64, UInt64}[], UInt64[], Set{UInt64}(), Set{UInt64}(), Set{UInt64}())
    for part in (UInt8[0, 0, 0, 0, 0x82], MsgPack.pack("op"), MsgPack.pack("batch"), MsgPack.pack("messages"), UInt8[0xdd, 0, 0, 0, 0])
        append!(batch.bytes, part)
    end
    batch.used = START_OF_MESSAGES
    return batch
end
const START_OF_MESSAGES = 4 + 1 + 3 + 6 + 9 + 5

# Start the next update in `batch`.
function Base.empty!(batch::Batch)
    ## An update that failed never reached the viewer.
    release_shares!(batch.shares)
    foreach(empty!, (batch.shares, batch.points, batch.removed, batch.scenes_sent, batch.axes_sent, batch.plots_sent))
    batch.used, batch.messages, batch.fields = START_OF_MESSAGES, 0, 0
    return batch
end
Base.isempty(batch::Batch) = batch.messages == 0

# The frame of `batch`, which stays valid until its next change: see `write_frame`.
function frame(batch::Batch)
    GC.@preserve batch begin
        unsafe_store!(Ptr{UInt32}(pointer(batch.bytes)), htol(UInt32(batch.used - 4)))
        unsafe_store!(Ptr{UInt32}(pointer(batch.bytes, START_OF_MESSAGES - 3)), hton(UInt32(batch.messages)))
    end
    return view(batch.bytes, 1:batch.used)
end
write_frame(io::IO, batch::Batch) = (write(io, frame(batch)); nothing)

"""
    messages(batch)

The messages of `batch` as dictionaries, for a test or a look at what the viewer gets.
"""
messages(batch::Batch) = MsgPack.unpack(frame(batch)[5:end])["messages"]

# ## Bytes

# Make room for `count` more bytes.
function room!(batch::Batch, count::Int)
    needed = batch.used + count
    needed > length(batch.bytes) && resize!(batch.bytes, max(needed, 2length(batch.bytes), 4096))
    return
end

function store!(batch::Batch, value::T) where {T}
    room!(batch, sizeof(T))
    GC.@preserve batch unsafe_store!(Ptr{T}(pointer(batch.bytes, batch.used + 1)), value)
    batch.used += sizeof(T)
    return
end

# MessagePack marks the type of each value with a byte before it.
tagged!(batch, tag::UInt8, value) = (store!(batch, tag); store!(batch, hton(value)))

value!(batch::Batch, ::Nothing) = store!(batch, 0xc0)
value!(batch::Batch, value::Bool) = store!(batch, value ? 0xc3 : 0xc2)
value!(batch::Batch, value::UInt8) = tagged!(batch, 0xcc, value)
value!(batch::Batch, value::UInt32) = tagged!(batch, 0xce, value)
value!(batch::Batch, value::UInt64) = tagged!(batch, 0xcf, value)
value!(batch::Batch, value::Int32) = tagged!(batch, 0xd2, value)
value!(batch::Batch, value::Float32) = tagged!(batch, 0xca, value)
value!(batch::Batch, value::Float64) = tagged!(batch, 0xcb, value)
function value!(batch::Batch, text::String)
    count = sizeof(text)
    count < 32 ? store!(batch, 0xa0 | count % UInt8) : tagged!(batch, 0xdb, UInt32(count))
    room!(batch, count)
    GC.@preserve batch text unsafe_copyto!(pointer(batch.bytes, batch.used + 1), pointer(text), count)
    batch.used += count
    return
end

list!(batch::Batch, count) = tagged!(batch, 0xdd, UInt32(count))
value!(batch::Batch, values::NTuple{N, Union{Float32, Float64}}) where {N} = (list!(batch, N); foreach(value -> value!(batch, value), values))

# ## Messages and their fields

# A map starts with the number of its fields, which `close!` fills in. `outer` is that number so far for
# the map around it.
struct OpenMap
    start::Int
    outer::Int
end
function open!(batch::Batch)
    map = OpenMap(batch.used, batch.fields)
    tagged!(batch, 0xdf, UInt32(0))
    batch.fields = 0
    return map
end
function close!(batch::Batch, map::OpenMap)
    GC.@preserve batch unsafe_store!(Ptr{UInt32}(pointer(batch.bytes, map.start + 2)), hton(UInt32(batch.fields)))
    batch.fields = map.outer
    return
end
open!(batch::Batch, name::String) = (name!(batch, name); open!(batch))

name!(batch::Batch, name::String) = (batch.fields += 1; value!(batch, name))
field!(batch::Batch, name::String, value) = (name!(batch, name); value!(batch, value))

function open_message!(batch::Batch, op::String)
    batch.messages += 1
    message = open!(batch)
    field!(batch, "op", op)
    return message
end

# The bytes that MsgPack.jl writes go into the batch.
struct BatchIO <: IO
    batch::Batch
end
Base.write(io::BatchIO, byte::UInt8) = (store!(io.batch, byte); 1)
function Base.unsafe_write(io::BatchIO, bytes::Ptr{UInt8}, count::UInt)
    room!(io.batch, Int(count))
    GC.@preserve io unsafe_copyto!(pointer(io.batch.bytes, io.batch.used + 1), bytes, count)
    io.batch.used += count
    return Int(count)
end

# Add a message made as a dictionary, for one that is seldom sent, such as the layout of the figure.
function Base.push!(batch::Batch, message::Dict{String, Any})
    batch.messages += 1
    Base.ScopedValues.with(() -> MsgPack.pack(BatchIO(batch), message), SHARES => batch.shares_arrays ? batch.shares : nothing)
    return batch
end

function push_removed_plot!(batch::Batch, id::UInt64)
    message = open_message!(batch, "remove_plot")
    field!(batch, "id", id)
    close!(batch, message)
    push!(batch.removed, id)
    return
end

# ## Numbers from Makie

# The number `i` of a point, a color or a rotation as the viewer gets it, with 0 for one that it lacks.
part(value::Number, i) = Float32(value)
part(value, i) = i <= length(value) ? Float32(value[i])::Float32 : 0.0f0
part(rotation::Makie.Quaternion, i) = Float32(rotation.data[i])
function part(color::Colorant, i)
    rgba = Colors.RGBA{Float32}(color)
    return i == 1 ? rgba.r : i == 2 ? rgba.g : i == 3 ? rgba.b : rgba.alpha
end

# `count` numbers of `value` as a list, such as the 16 of a matrix.
function floats!(batch::Batch, name::String, value, count::Int)
    name!(batch, name)
    list!(batch, count)
    for i in 1:count
        value!(batch, part(value, i))
    end
    return
end

color!(batch::Batch, name::String, color, count = 4) = floats!(batch, name, rgbaf(color), count)

# ## Arrays

# Arrays go as bytes, with the type and the number of their values. `width` is how many numbers the
# viewer gets of each element, such as 3 for a point. The viewer keeps the array under `id`, if it has
# one, and an array that the viewer `has` goes without its bytes.
function array!(batch::Batch, name::String, values::AbstractArray, width::Int; id::UInt64 = UInt64(0), has::Bool = false)
    return array_of!(batch, name, Float32, values, width, id, has)
end

type_name(::Type{Float32}) = "f32"
type_name(::Type{UInt32}) = "u32"
type_name(::Type{UInt8}) = "u8"

function array_of!(batch::Batch, name::String, ::Type{T}, values::AbstractArray, width::Int, id = UInt64(0), has = false) where {T}
    array = open!(batch, name)
    field!(batch, "dtype", type_name(T))
    field!(batch, "len", UInt32(width * length(values)))
    name!(batch, "bytes")
    count = has ? 0 : sizeof(T) * width * length(values)
    if batch.shares_arrays && count >= MIN_SHARED_BYTES
        bytes = Vector{UInt8}(undef, count)
        GC.@preserve bytes copy_parts!(Ptr{T}(pointer(bytes)), values, width)
        share = keep_shared!(bytes)
        push!(batch.shares, share)
        store!(batch, 0xc7)
        store!(batch, UInt8(24))
        store!(batch, SHARED_EXT_TYPE)
        foreach(number -> store!(batch, htol(number)), (UInt64(pointer(bytes)), UInt64(count), share))
    else
        tagged!(batch, 0xc6, UInt32(count))
        room!(batch, count)
        has || GC.@preserve batch copy_parts!(Ptr{T}(pointer(batch.bytes, batch.used + 1)), values, width)
        batch.used += count
    end
    id == 0 || field!(batch, "id", id)
    close!(batch, array)
    return
end

# Copy values to `to`, `width` numbers of type `T` each.
function copy_parts!(to::Ptr{T}, values, width) where {T}
    from = plain_memory(T, values, width)
    from == C_NULL && return convert_parts!(to, values, width)
    GC.@preserve values unsafe_copyto!(Ptr{UInt8}(to), from, sizeof(T) * width * length(values))
    return
end
function convert_parts!(to::Ptr{Float32}, values, width)
    i = 0
    for value in values, k in 1:width
        unsafe_store!(to, part(value, k), i += 1)
    end
    return
end
# The colors of an image, as 8 bits for each of red, green, blue and opacity.
function convert_parts!(to::Ptr{UInt8}, colors::AbstractArray{<:Colorant}, width)
    i = 0
    for color in colors, k in 1:width
        unsafe_store!(to, round(UInt8, clamp(part(color, k), 0.0f0, 1.0f0) * 255.0f0), i += 1)
    end
    return
end

# Where Julia keeps the values as the viewer reads them, one number of type `T` after the other, or null if it doesn't. A face of
# a triangle holds the numbers of its corners as the viewer counts them, from 0.
const PlainValue{T} = Union{T, GeometryBasics.StaticVector{N, T} where N, RGBA{T}, GeometryBasics.NgonFace{3, GeometryBasics.OffsetInteger{-1, T}}}
const InMemory{V} = Union{Array{V}, Base.FastContiguousSubArray{V, 1, <:Array}}
plain_memory(::Type, values, width) = Ptr{UInt8}(C_NULL)
plain_memory(::Type{T}, values::InMemory{<:PlainValue{T}}, width) where {T} =
    sizeof(eltype(values)) == sizeof(T) * width ? Ptr{UInt8}(pointer(values)) : Ptr{UInt8}(C_NULL)

# An attribute that has one value for the whole plot, or one for each point. Of a single value, the
# viewer gets `width` numbers.
function each_or_all!(batch::Batch, name::String, value, width::Int)
    attribute = open!(batch, name)
    if value isa AbstractVector && !Makie.is_scalar_attribute(value)
        stride = isempty(value) ? width : min(width, element_width(first(value)))
        field!(batch, "kind", "buffer")
        buffer = open!(batch, "value")
        field!(batch, "stride", UInt8(stride))
        array!(batch, "data", value, stride)
        close!(batch, buffer)
    else
        field!(batch, "kind", SCALAR_KINDS[width])
        width == 1 ? field!(batch, "value", part(first(value), 1)) : floats!(batch, "value", value, width)
    end
    close!(batch, attribute)
    return
end
const SCALAR_KINDS = ("scalar1", "scalar2", "scalar3", "scalar4")
element_width(::Makie.Quaternion) = 4
element_width(value) = length(value)
