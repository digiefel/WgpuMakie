# Wire protocol encoders and decoders shared with the Rust `wgpu-makie` viewer.
#
# Every dictionary key sent to `MsgPack.pack` is a `String` matching the
# `rmp_serde` schema in `crates/wgpu-makie-proto/src/lib.rs`, and every
# binary payload is a `Binary`.

const PROTOCOL_VERSION = UInt32(1)

# Bytes that MessagePack sends as one binary value. MsgPack.jl sends a plain `Vector{UInt8}` as an
# array with one integer for each byte, which takes ~90 ms for a line of 1M points. The bytes belong
# to the message: no other code keeps or changes them.
struct Binary
    bytes::Vector{UInt8}
end

# The viewer library runs in Julia's process, so it can read a large array where Julia keeps it.
# While `SHARES[]` is a vector, as when a message goes to that library, each `Binary` of at least
# `MIN_SHARED_BYTES` goes as a MessagePack extension with the address, the length and a *share*,
# the number by which `SHARED` keeps the bytes until the viewer releases them. The shares of the
# message go into the vector, so that the sender can release them if the viewer refuses it.
const SHARES = Base.ScopedValues.ScopedValue{Union{Nothing, Vector{UInt64}}}(nothing)
const SHARED = Dict{UInt64, Vector{UInt8}}()
const SHARED_LOCK = ReentrantLock()
const NEXT_SHARE = Threads.Atomic{UInt64}(1)
const SHARED_EXT_TYPE = Int8(42)
const MIN_SHARED_BYTES = 4096

struct BinaryOrShared <: MsgPack.AbstractMsgPackType end
MsgPack.msgpack_type(::Type{Binary}) = BinaryOrShared()

function MsgPack.pack_type(io, ::BinaryOrShared, b::Binary)
    shares = SHARES[]
    if isnothing(shares) || length(b.bytes) < MIN_SHARED_BYTES
        return MsgPack.pack_type(io, MsgPack.BinaryType(), b.bytes)
    end
    share = keep_shared!(b.bytes)
    push!(shares, share)
    data = reinterpret(UInt8, htol.(UInt64[UInt64(pointer(b.bytes)), length(b.bytes), share]))
    return MsgPack.pack_type(io, MsgPack.ExtensionType(), MsgPack.Extension(SHARED_EXT_TYPE, collect(data)))
end

# Keep `bytes` until the viewer releases them. Returns their share.
function keep_shared!(bytes::Vector{UInt8})
    share = Threads.atomic_add!(NEXT_SHARE, UInt64(1))
    @lock SHARED_LOCK SHARED[share] = bytes
    return share
end

# Let the arrays of `shares` go, once the viewer no longer reads them.
function release_shares!(shares)
    @lock SHARED_LOCK foreach(share -> delete!(SHARED, share), shares)
    return nothing
end

"""
    shared_bytes() -> Int

The number of bytes of the arrays that Julia keeps for the viewer library, which reads them in
place instead of a copy of its own.
"""
shared_bytes() = @lock SHARED_LOCK sum(length, values(SHARED); init = 0)

"""
    write_frame(io::IO, msg)

Write a 4-byte little-endian length-prefixed MessagePack frame to `io`.
"""
function write_frame(io::IO, msg)
    # The buffer starts at the size of the binary values: growing it on the way to the 12 MB of a
    # 1M-point line costs ~9 ms, packing ~1 ms.
    buffer = IOBuffer(sizehint = _binary_size(msg) + 4096)
    MsgPack.pack(buffer, msg)
    payload = take!(buffer)
    write(io, Ref(htol(UInt32(length(payload)))))
    write(io, payload)
    flush(io)
    return nothing
end

_binary_size(x) = 0
_binary_size(b::Binary) = isnothing(SHARES[]) || length(b.bytes) < MIN_SHARED_BYTES ? length(b.bytes) : 0
_binary_size(d::AbstractDict) = sum(_binary_size, values(d); init = 0)
_binary_size(v::AbstractVector) = eltype(v) <: Number ? 0 : sum(_binary_size, v; init = 0)

"""
    read_frame(io::IO)

Read one 4-byte little-endian length-prefixed MessagePack frame from `io`.
Return `nothing` when `io` reaches end-of-file cleanly at a frame boundary.
"""
function read_frame(io::IO)
    len_bytes = Vector{UInt8}(undef, 4)
    n = readbytes!(io, len_bytes, 4)
    if n == 0
        return nothing
    elseif n < 4
        error("Truncated frame length header: expected 4 bytes, got $n")
    end
    len = ltoh(reinterpret(UInt32, len_bytes)[1])
    payload = Vector{UInt8}(undef, len)
    n_body = readbytes!(io, payload, len)
    if n_body < len
        error("Truncated frame payload: expected $len bytes, got $n_body")
    end
    return MsgPack.unpack(payload)
end

function pack_f16_buf(xs::AbstractArray{Float16})
    arr = vec(collect(Float16, xs))
    return Dict{String, Any}(
        "dtype" => "f16",
        "len" => UInt32(length(arr)),
        "bytes" => Binary(collect(reinterpret(UInt8, arr))),
    )
end

"""
    rgbaf(color)

The value of an attribute, such as `:red`, as an `RGBAf`.

`inferencebarrier` hides that the type of `color` is unknown. Otherwise Julia compiles every caller
again after a package such as Dictionaries adds a method to `Base.Broadcast.materialize`.
"""
rgbaf(color) = Base.inferencebarrier(Colors.RGBA{Float32})(Makie.to_color(color))::Colors.RGBA{Float32}
rgbaf(color::Colors.RGBA{Float32}) = color

pack_vec2(v) = Float32[Float32(v[1]), Float32(v[2])]
pack_vec4(v) = Float32[Float32(v[1]), Float32(v[2]), Float32(v[3]), Float32(v[4])]

function pack_coord_space(s)
    sym = Symbol(s)
    sym === :data && return "data"
    sym === :pixel && return "pixel"
    sym === :relative && return "relative"
    sym === :clip && return "clip"
    return "data"
end

function pack_axis_scale(s)
    s === identity && return "linear"
    s === log10 && return "log10"
    s === log2 && return "log2"
    s === log && return "ln"
    return "other"
end
