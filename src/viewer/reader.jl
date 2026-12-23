# # Reading the figure description
#
# The description comes in MessagePack, a format like JSON whose values are bytes: each value starts with a byte that says
# its type. The core reads it byte by byte with `byte(source, i)`, because in a web page the bytes stay in the page.

"The byte `i` of a message, counted from 1. A host in a web page adds a method that asks the page."
byte(bytes::Vector{UInt8}, i::Int) = bytes[i]

mutable struct Reader{S}
    const source::S
    at::Int
end
peek(r::Reader) = byte(r.source, r.at)
next!(r::Reader) = (b = peek(r); r.at += 1; b)
# A whole number of `count` bytes, the highest first.
function next!(r::Reader, count::Int)
    value = UInt64(0)
    for _ in 1:count
        value = value << 8 | next!(r)
    end
    return value
end

# The number of entries of a list or a map, or of bytes in a text or an array of bytes.
function list!(r::Reader)
    b = next!(r)
    b & 0xf0 == 0x90 && return Int(b & 0x0f)
    b == 0xdc && return Int(next!(r, 2))
    b == 0xdd && return Int(next!(r, 4))
    return 0
end
is_list(b::UInt8) = b & 0xf0 == 0x90 || b == 0xdc || b == 0xdd
function map!(r::Reader)
    b = next!(r)
    b & 0xf0 == 0x80 && return Int(b & 0x0f)
    b == 0xde && return Int(next!(r, 2))
    b == 0xdf && return Int(next!(r, 4))
    return 0
end
is_map(b::UInt8) = b & 0xf0 == 0x80 || b == 0xde || b == 0xdf
function bytes!(r::Reader)
    b = next!(r)
    b & 0xe0 == 0xa0 && return Int(b & 0x1f)
    (b == 0xd9 || b == 0xc4) && return Int(next!(r, 1))
    (b == 0xda || b == 0xc5) && return Int(next!(r, 2))
    (b == 0xdb || b == 0xc6) && return Int(next!(r, 4))
    return 0
end

function number!(r::Reader)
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
whole!(r::Reader) = Int(round(number!(r)))
is_true!(r::Reader) = number!(r) != 0

# Pass over a value.
function skip!(r::Reader)
    left = 1
    while left > 0
        left -= 1
        b = peek(r)
        if is_map(b)
            left += 2 * map!(r)
        elseif is_list(b)
            left += list!(r)
        elseif b & 0xe0 == 0xa0 || 0xc4 <= b <= 0xc6 || 0xd9 <= b <= 0xdb
            r.at += bytes!(r)
        else
            number!(r)
        end
    end
    return nothing
end

# Read a number, or a list of numbers, into `values` from the place `first` on, and return how many there were.
function numbers!(r::Reader, values::Vector{Float32}, first::Int, most::Int)
    is_list(peek(r)) || (values[first] = Float32(number!(r)); return 1)
    count = list!(r)
    for i in 1:count
        value = Float32(number!(r))
        i <= most && (values[first + i - 1] = value)
    end
    return count
end

# A text in the message, which stays there: its first byte and its length.
struct Text
    first::Int
    count::Int
end
function text!(r::Reader)
    count = bytes!(r)
    text = Text(r.at, count)
    r.at += count
    return text
end
function is(r::Reader, text::Text, name::String)
    text.count == ncodeunits(name) || return false
    for i in 1:text.count
        byte(r.source, text.first + i - 1) == codeunit(name, i) || return false
    end
    return true
end
