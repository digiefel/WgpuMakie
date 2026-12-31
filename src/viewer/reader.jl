# # Reading the figure description
#
# The description comes in MessagePack, a format like JSON whose values are bytes: each value starts with a byte that says
# its type. The core reads it byte by byte.

# Where the core is in a message that begins and ends at two addresses of memory.
struct Reader <: Record
    start::Address
    at::Address
    stop::Address
end
is_done(r::At{Reader}) = r.at >= r.stop
@inline peek(r::At{Reader}) = (r.at < r.stop || fault(); load(UInt8, r.at))
@inline next!(r::At{Reader}) = (b = peek(r); r.at += 1; b)
# A whole number of `count` bytes, the highest first.
function next!(r::At{Reader}, count::Int)
    value = UInt64(0)
    for _ in 1:count
        value = value << 8 | next!(r)
    end
    return value
end

# The number of entries of a list or a map, or of bytes in a text or an array of bytes.
function list!(r::At{Reader})
    b = next!(r)
    b & 0xf0 == 0x90 && return Int(b & 0x0f)
    b == 0xdc && return next!(r, 2) % Int
    b == 0xdd && return next!(r, 4) % Int
    return 0
end
is_list(b::UInt8) = b & 0xf0 == 0x90 || b == 0xdc || b == 0xdd
function map!(r::At{Reader})
    b = next!(r)
    b & 0xf0 == 0x80 && return Int(b & 0x0f)
    b == 0xde && return next!(r, 2) % Int
    b == 0xdf && return next!(r, 4) % Int
    return 0
end
is_map(b::UInt8) = b & 0xf0 == 0x80 || b == 0xde || b == 0xdf
function bytes!(r::At{Reader})
    b = next!(r)
    b & 0xe0 == 0xa0 && return Int(b & 0x1f)
    (b == 0xd9 || b == 0xc4) && return next!(r, 1) % Int
    (b == 0xda || b == 0xc5) && return next!(r, 2) % Int
    (b == 0xdb || b == 0xc6) && return next!(r, 4) % Int
    return 0
end

function number!(r::At{Reader})
    b = next!(r)
    b < 0x80 && return Float64(b)
    b >= 0xe0 && return Float64(b) - 256
    b == 0xca && return Float64(reinterpret(Float32, next!(r, 4) % UInt32))
    b == 0xcb && return reinterpret(Float64, next!(r, 8))
    b == 0xc3 && return 1.0
    0xcc <= b <= 0xcf && return Float64(next!(r, 1 << (b - 0xcc)))
    b == 0xd0 && return Float64(next!(r, 1) % Int8)
    b == 0xd1 && return Float64(next!(r, 2) % Int16)
    b == 0xd2 && return Float64(next!(r, 4) % Int32)
    b == 0xd3 && return Float64(next!(r, 8) % Int64)
    return 0.0
end
whole!(r::At{Reader}) = unsafe_trunc(Int, round(number!(r)))
is_true!(r::At{Reader}) = number!(r) != 0

# Pass over a value.
function skip!(r::At{Reader})
    left = 1
    while left > 0
        left -= 1
        b = peek(r)
        if is_map(b)
            left += 2 * map!(r)
        elseif is_list(b)
            left += list!(r)
        elseif b & 0xe0 == 0xa0 || 0xc4 <= b <= 0xc6 || 0xd9 <= b <= 0xdb
            pass!(r, bytes!(r))
        else
            number!(r)
        end
    end
    return nothing
end

# Pass over `count` bytes.
pass!(r::At{Reader}, count::Int) = (count % Address <= r.stop - r.at || fault(); r.at += count; nothing)

# Read a number, or a list of numbers, into `values` from the place `first` on, and return how many there were.
function numbers!(r::At{Reader}, values::List{Float32}, first::Int, most::Int)
    is_list(peek(r)) || (values[first] = Float32(number!(r)); return 1)
    count = list!(r)
    for i in 1:count
        value = Float32(number!(r))
        i <= most && (values[first + i - 1] = value)
    end
    return count
end

# The number of a text: see `name"scene"` in `memory.jl`.
function name!(r::At{Reader})
    name = NO_LETTERS
    for _ in 1:bytes!(r)
        name = add_letter(name, next!(r))
    end
    return name
end
function long_name!(r::At{Reader})
    name = TEXT_SEED
    for _ in 1:bytes!(r)
        name = add_letter(name, next!(r))
    end
    return name
end
