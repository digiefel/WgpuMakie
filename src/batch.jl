# The messages about a figure, written in MessagePack one after the other into one buffer. A zoom sends such an update in every frame. The
# description of the figure therefore keeps the batch, and an update writes over the bytes of the last one, so that it allocates nothing:
#
#     first update    │ 4 bytes: length │ "op" "batch" │ "messages" │ a plot │ a plot │ a scene │
#     next update     │ 4 bytes: length │ "op" "batch" │ "messages" │ a plot │         ◀ `used`
#                       └──────────── written once ───────────────┘
#
# Write a message from `open!` to `close!`, one field after the other. This writes
# `Dict("op" => "remove_plot", "number" => 7)`:
#
#     message = open_message!(batch, "remove_plot")
#     field!(batch, "number", UInt32(7))
#     close!(batch, message)
mutable struct Batch
    bytes::Vector{UInt8}
    used::Int
    # The number of messages, and of the fields of the map that is open.
    messages::Int
    fields::Int
end
function Batch()
    batch = Batch(UInt8[], 0, 0, 0)
    store!(batch, UInt32(0))
    ## A map with two fields. The second is a list, whose length `frame` fills in.
    store!(batch, 0x82)
    foreach(text -> value!(batch, text), ("op", "batch", "messages"))
    list!(batch, 0)
    @assert batch.used == START_OF_MESSAGES
    return batch
end
const START_OF_MESSAGES = 4 + 1 + 3 + 6 + 9 + 5

# Start the next update in `batch`.
Base.empty!(batch::Batch) = (batch.used = START_OF_MESSAGES; batch.messages = batch.fields = 0; batch)
Base.isempty(batch::Batch) = batch.messages == 0

# The frame of `batch`, which stays valid until its next change.
function frame(batch::Batch)
    GC.@preserve batch begin
        unsafe_store!(Ptr{UInt32}(pointer(batch.bytes)), htol(UInt32(batch.used - 4)))
        unsafe_store!(Ptr{UInt32}(pointer(batch.bytes, START_OF_MESSAGES - 3)), hton(UInt32(batch.messages)))
    end
    return view(batch.bytes, 1:batch.used)
end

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

type_name(::Type{Float32}) = "f32"
type_name(::Type{UInt32}) = "u32"
type_name(::Type{UInt8}) = "u8"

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

element_width(::Makie.Quaternion) = 4
element_width(value) = length(value)
