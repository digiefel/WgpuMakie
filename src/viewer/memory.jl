# # Memory
#
# The core manages its memory itself. Julia's garbage collector, which stops all code from time to time to find memory that
# nothing uses any more, never has anything to do for it. So a frame is never interrupted, and the core also runs where there
# is no garbage collector: in a library for programs without Julia, and in a web page.
#
# The host gives memory in large *blocks*. A *region* cuts them into pieces, and gets all its pieces back at once when it is
# emptied:
#
#     host ── take(65536) ──▶ block ──▶ │ plot 1 │ values of plot 1 │ plot 2 │      free      │
#
# Two types refer to what lies in a piece:
#
#     At{Plot}         a plot.               `plot.height` reads it, and `plot.height = 2` writes it
#     List{Float32}    a list that grows.    `list[3]`, `push!(list, 0.5f0)`, `empty!(list)`
#
# Both are only an address, so copying one doesn't copy the plot or the list.

# An address has 64 bits, but only 32 in a browser, whose memory for WebAssembly has at most 4 GB. The build for browsers says so with an `ADDRESS` of its own, which makes the
# code shorter: WebAssembly wants each address with 32 bits, so it had to shorten all others.
const Address = isdefined(parentmodule(@__MODULE__), :ADDRESS) ? parentmodule(@__MODULE__).ADDRESS : UInt64

"Ask the host for `bytes` bytes of memory, at an address that is a multiple of 16. A web page has its own method."
take(bytes::Int) = Address(Libc.malloc(bytes))
"Give a block back to the host."
let_go(block::Address) = Libc.free(Ptr{Cvoid}(block))

# Stop, because the core would read or write outside of its memory. In a Julia session this is an error like any other. A
# program without Julia has no errors, so its build has another method, which ends the program, or in a browser the core.
@noinline fault() = throw(ErrorException("The viewer core has read outside of a list or a message."))

# The address `bytes` bytes further on.
@inline after(address::Address, bytes::Int) = address + bytes % Address
@inline load(::Type{T}, address::Address) where {T} = unsafe_load(Ptr{T}(address % UInt))
@inline store!(address::Address, value::T) where {T} = (unsafe_store!(Ptr{T}(address % UInt), value); nothing)

# `value` as the type of the place that it goes to. Whole numbers keep their lowest bits, so this never fails.
@inline as(::Type{T}, value) where {T} = convert(T, value)
@inline as(::Type{T}, value::Integer) where {T <: Integer} = value % T

# ## Records

"What lies at one address and changes there, such as a plot. The fields of a record are numbers, lists or other records."
abstract type Record end

# A type of its own with the bits of an address, because a function gets a struct through a place in memory, even a struct with a single number.
primitive type At{T <: Record} 8sizeof(Address) end
@inline At{T}(address::Integer) where {T} = reinterpret(At{T}, address % Address)
@inline address(at::At) = reinterpret(Address, at)

# What a field or an entry of the type `T` gives: a record inside a record stays where it is, and all else is read.
@inline entry(::Type{T}, address::Address) where {T} = load(T, address)
@inline entry(::Type{T}, address::Address) where {T <: Record} = At{T}(address)

"A whole number that takes the bytes of a `T` in a record, and reads as an `Int`."
struct Small{T <: Integer}
    value::T
end
Base.convert(::Type{Small{T}}, number::Integer) where {T} = Small{T}(number)
@inline entry(::Type{Small{T}}, address::Address) where {T} = load(T, address) % Int

Base.@constprop :aggressive @inline Base.getproperty(at::At, name::Symbol) = field(at, Val(name))
Base.@constprop :aggressive @inline Base.setproperty!(at::At, name::Symbol, value) = set_field!(at, Val(name), value)
@inline @generated function field(at::At{T}, ::Val{name}) where {T, name}
    i = Base.fieldindex(T, name)
    return :(entry($(fieldtype(T, i)), address(at) + $(fieldoffset(T, i) % Address)))
end
@inline @generated function set_field!(at::At{T}, ::Val{name}, value) where {T, name}
    i = Base.fieldindex(T, name)
    return :(store!(address(at) + $(fieldoffset(T, i) % Address), as($(fieldtype(T, i)), value)))
end
Base.propertynames(::At{T}) where {T} = fieldnames(T)

# ## Regions

# A piece has a size of 2^4, 2^5, … bytes. `free` has the first piece of each size that was given back, and each such piece
# begins with the address of the next one. `block` is the newest block, whose free part goes from `next` to `stop`. `spare` are
# blocks from before the region was emptied. A block begins with the address of the one before it, and its own size.
struct Region <: Record
    block::Address
    spare::Address
    next::Address
    stop::Address
    free::NTuple{48, Address}
end
Region() = Region(0, 0, 0, 0, ntuple(_ -> Address(0), Val(48)))

const BLOCK_BYTES, BLOCK_HEAD = 1 << 16, 16

# The number of the size of a piece with room for `bytes`: 4 for 2^4.
size_number(bytes::Int) = max(64 - leading_zeros(bytes - 1), 4)
@inline free_pieces(region::At{Region}, number::Int) = after(address(region) + fieldoffset(Region, 5) % Address, 8 * (number - 1))

function piece!(region::At{Region}, bytes::Int)
    number = size_number(bytes)
    free = free_pieces(region, number)
    piece = load(Address, free)
    if piece != 0
        store!(free, load(Address, piece))
        return piece
    end
    size = 1 << number
    region.stop - region.next < size % Address && add_block!(region, size)
    piece = region.next
    region.next = after(piece, size)
    return piece
end
function give_back!(region::At{Region}, piece::Address, bytes::Int)
    free = free_pieces(region, size_number(bytes))
    store!(piece, load(Address, free))
    store!(free, piece)
    return nothing
end

@noinline function add_block!(region::At{Region}, bytes::Int)
    block = spare_block!(region, bytes + BLOCK_HEAD)
    if block == 0
        size = max(BLOCK_BYTES, bytes + BLOCK_HEAD)
        block = take(size)
        block == 0 && fault()
        store!(after(block, 8), size)
    end
    store!(block, region.block)
    region.block = block
    region.next = block + BLOCK_HEAD % Address
    region.stop = block + load(Address, after(block, 8))
    return nothing
end
# Take a block with at least `bytes` bytes from the spare ones, or return 0.
function spare_block!(region::At{Region}, bytes::Int)
    before, block = Address(0), region.spare
    while block != 0
        next = load(Address, block)
        if load(Int, after(block, 8)) >= bytes
            before == 0 ? (region.spare = next) : store!(before, next)
            return block
        end
        before, block = block, next
    end
    return Address(0)
end

"Take all pieces of a region back. What refers to them must not be used any more."
function Base.empty!(region::At{Region})
    block = region.block
    while block != 0
        next = load(Address, block)
        store!(block, region.spare)
        region.spare = block
        block = next
    end
    spare = region.spare
    zero_bytes!(address(region), sizeof(Region))
    region.spare = spare
    return region
end

# Give all blocks of a region back to the host.
function let_go!(region::At{Region})
    empty!(region)
    block = region.spare
    while block != 0
        next = load(Address, block)
        let_go(block)
        block = next
    end
    return nothing
end

@noinline function zero_bytes!(to::Address, count::Int)
    whole = count & ~7
    for k in 0:8:(whole - 1)
        store!(after(to, k), UInt64(0))
    end
    for k in whole:(count - 1)
        store!(after(to, k), UInt8(0))
    end
    return nothing
end
@inline function zero_new!(region::At{Region}, ::Type{T}) where {T <: Record}
    at = piece!(region, sizeof(T))
    zero_bytes!(at, sizeof(T))
    return At{T}(at)
end

"Put a record into a piece of the region."
function new!(region::At{Region}, record::T) where {T <: Record}
    at = At{T}(piece!(region, sizeof(T)))
    store!(address(at), record)
    return at
end
give_back!(region::At{Region}, at::At{T}) where {T} = give_back!(region, address(at), sizeof(T))

"Put any value into a piece of the region, and return where it is."
function given!(region::At{Region}, value::T) where {T}
    place = piece!(region, sizeof(T))
    store!(place, value)
    return Ptr{T}(place % UInt)
end

# ## Lists

# The field of a record that holds a list: where its entries are, how many there are, for how many there is room, and the
# region that gives it more room. `Items{Int}(region)` is an empty list.
struct Items{T} <: Record
    first::Address
    length::Int
    room::Int
    region::At{Region}
end
Items{T}(region::At{Region}) where {T} = Items{T}(0, 0, 0, region)

"A list in the memory of the core. `Vector` copies it into a vector of Julia."
primitive type List{T} 8sizeof(Address) end
@inline List{T}(items::At{Items{T}}) where {T} = reinterpret(List{T}, address(items))
@inline Base.getproperty(list::List{T}, name::Symbol) where {T} = name === :items ? At{Items{T}}(reinterpret(Address, list)) : getfield(list, name)
@inline entry(::Type{Items{T}}, address::Address) where {T} = List{T}(At{Items{T}}(address))
@inline set_region!(list::List, region::At{Region}) = (list.items.region = region; nothing)

"An empty list in a piece of its own."
new_list!(::Type{T}, region::At{Region}) where {T} = List{T}(new!(region, Items{T}(region)))

Base.eltype(::Type{List{T}}) where {T} = T
@inline Base.length(list::List) = list.items.length
@inline Base.isempty(list::List) = length(list) == 0
@inline Base.lastindex(list::List) = length(list)
@inline place_of(list::List{T}, i::Int) where {T} = after(list.items.first, (i - 1) * sizeof(T))
@inline Base.getindex(list::List{T}, i::Integer) where {T} = load(T, checked_place(list, i))
@inline Base.setindex!(list::List{T}, value, i::Integer) where {T} = (store!(checked_place(list, i), as(T, value)); nothing)
# Where entry `i` is, if the list has it. One function finds it for lists of all types.
@inline checked_place(list::List{T}, i::Integer) where {T} = checked_place(At{Items{UInt8}}(address(list.items)), i % Int, sizeof(T))
@noinline function checked_place(items::At{Items{UInt8}}, i::Int, size::Int)
    1 <= i <= items.length || fault()
    return after(items.first, (i - 1) * size)
end
@inline Base.iterate(list::List{T}, i::Int = 1) where {T} = i <= length(list) ? (load(T, place_of(list, i)), i + 1) : nothing
@inline Base.empty!(list::List) = (list.items.length = 0; list)

@noinline function give_back_items!(items::At{Items{UInt8}}, size::Int)
    items.room == 0 || give_back!(items.region, items.first, items.room * size)
    items.first, items.length, items.room = 0, 0, 0
    return nothing
end
@noinline function copy_items!(to::At{Items{UInt8}}, from::At{Items{UInt8}}, size::Int)
    count = from.length
    make_room!(to, count, size)
    to.length = count
    copy_bytes!(to.first, from.first, count * size)
    return nothing
end

@noinline function push_u8!(items::At{Items{UInt8}}, value::UInt8)
    count = items.length
    count == items.room && make_room!(items, count + 1, 1)
    store!(after(items.first, count), value)
    items.length = count + 1
    return nothing
end
@noinline function push_u32!(items::At{Items{UInt8}}, value::UInt32)
    count = items.length
    count == items.room && make_room!(items, count + 1, 4)
    store!(after(items.first, 4 * count), value)
    items.length = count + 1
    return nothing
end
@noinline function push_u64!(items::At{Items{UInt8}}, value::UInt64)
    count = items.length
    count == items.room && make_room!(items, count + 1, 8)
    store!(after(items.first, 8 * count), value)
    items.length = count + 1
    return nothing
end
@noinline function push_other!(list::List{T}, value) where {T}
    items = list.items
    count = items.length
    count == items.room && make_room!(list, count + 1)
    store!(after(items.first, count * sizeof(T)), as(T, value))
    items.length = count + 1
    return nothing
end
@inline push_by_size!(list::List{T}, value, ::Val{1}) where {T} = push_u8!(At{Items{UInt8}}(address(list.items)), reinterpret(UInt8, as(T, value)))
@inline push_by_size!(list::List{T}, value, ::Val{4}) where {T} = push_u32!(At{Items{UInt8}}(address(list.items)), reinterpret(UInt32, as(T, value)))
@inline push_by_size!(list::List{T}, value, ::Val{8}) where {T} = push_u64!(At{Items{UInt8}}(address(list.items)), reinterpret(UInt64, as(T, value)))
@inline push_by_size!(list::List{T}, value, ::Val) where {T} = push_other!(list, value)
@inline Base.push!(list::List{T}, value) where {T} = isprimitivetype(T) ? push_by_size!(list, value, Val(sizeof(T))) : push_other!(list, value)

"Add several entries at once."
function add!(list::List{T}, values::NTuple{N, T}) where {T, N}
    count = length(list)
    set_length!(list, count + N)
    store!(place_of(list, count + 1), values)
    return nothing
end
Base.push!(list::List{T}, first, second, rest...) where {T} = add!(list, map(value -> as(T, value), (first, second, rest...)))

# Give the list room for `count` entries, and twice as many as before, so that a list that grows moves only a few times. One
# function does it for lists of all types, because it needs only the size of an entry.
make_room!(list::List{T}, count::Int) where {T} = make_room!(At{Items{UInt8}}(address(list.items)), count, sizeof(T))
@noinline function make_room!(items::At{Items{UInt8}}, count::Int, size::Int)
    count <= items.room && return nothing
    bytes = 1 << size_number(max(count, 2 * items.room) * size)
    piece = piece!(items.region, bytes)
    copy_bytes!(piece, items.first, items.length * size)
    items.room == 0 || give_back!(items.region, items.first, items.room * size)
    items.first = piece
    items.room = bytes ÷ size
    return nothing
end
# Give the list `count` entries, whose values are not set.
function set_length!(list::List, count::Int)
    make_room!(list, count)
    list.items.length = count
    return list
end
function copy_bytes!(to::Address, from::Address, count::Int)
    whole = count & ~7
    for k in 0:8:(whole - 1)
        store!(after(to, k), load(UInt64, after(from, k)))
    end
    for k in whole:(count - 1)
        store!(after(to, k), load(UInt8, after(from, k)))
    end
    return nothing
end

"Give the memory of the list back, which is empty then."
@inline give_back!(list::List{T}) where {T} = give_back_items!(At{Items{UInt8}}(address(list.items)), sizeof(T))

"A number to sort by its rank, which is `first`, and `second` for those with the same `first`."
struct Ranked
    first::Float64
    second::Int
    number::Int
end
is_before(a::Ranked, b::Ranked) = (a.first, a.second) < (b.first, b.second)

"""
Sort numbers by their rank. Those with the same rank keep their order. `spare` is another list, whose entries are lost. What has
another type gets a number for this, so that the core has a single function that sorts.
"""
function sort_list!(list::List{Ranked}, spare::List{Ranked})
    count = length(list)
    is_sorted = true
    for i in 2:count
        is_before(list[i], list[i - 1]) && (is_sorted = false; break)
    end
    is_sorted && return nothing
    set_length!(spare, count)
    ## Merge sorted runs of 1 entry into runs of 2, those into runs of 4, and so on.
    width = 1
    while width < count
        first = 1
        while first <= count
            middle, stop = min(first + width, count + 1), min(first + 2width, count + 1)
            i, k = first, middle
            for n in first:(stop - 1)
                takes_second = k < stop && (i == middle || is_before(list[k], list[i]))
                spare[n] = takes_second ? list[k] : list[i]
                takes_second ? (k += 1) : (i += 1)
            end
            first = stop
        end
        copy_bytes!(place_of(list, 1), place_of(spare, 1), count * sizeof(Ranked))
        width *= 2
    end
    return nothing
end

# ## Finding by a key

# A key and its value. A value of 0 means that the place is empty.
struct Entry
    key::UInt64
    value::Int
end

"""
Whole numbers above 0 by their keys, as in a dictionary: `find(index, key)` returns the number, or 0 if there is none, and
`put!(index, key, value)` sets it.
"""
struct Index <: Record
    # Their number is a power of 2, and at least half of them are empty. An entry is at the place that its key gives, or at the
    # next empty one.
    entries::Items{Entry}
    count::Int
end
Index(region::At{Region}) = Index(Items{Entry}(region), 0)

# The place of a key, or the empty one where it would go.
function place_of(entries::List{Entry}, key::UInt64)
    last = length(entries) - 1
    k = mixed(key, UInt64(0)) % Int & last
    while true
        entry = entries[k + 1]
        (entry.value == 0 || entry.key == key) && return k + 1
        k = (k + 1) & last
    end
end
find(index::At{Index}, key::UInt64) = isempty(index.entries) ? 0 : (entries = index.entries; entries[place_of(entries, key)].value)
function put!(index::At{Index}, key::UInt64, value::Int)
    2 * (index.count + 1) > length(index.entries) && make_room!(index)
    entries = index.entries
    k = place_of(entries, key)
    entries[k].value == 0 && (index.count += 1)
    entries[k] = Entry(key, value)
    return nothing
end
"Take a key out of the index. Returns its number, or 0 if there was none."
function drop!(index::At{Index}, key::UInt64)
    value = find(index, key)
    value == 0 && return 0
    entries = index.entries
    last = length(entries) - 1
    empty = place_of(entries, key) - 1
    index.count -= 1
    ## An entry behind the empty place moves into it, unless its key gives a place in between.
    k = empty
    while true
        k = (k + 1) & last
        entry = entries[k + 1]
        entry.value == 0 && break
        own = mixed(entry.key, UInt64(0)) % Int & last
        (k - own) & last >= (k - empty) & last || continue
        entries[empty + 1] = entry
        empty = k
    end
    entries[empty + 1] = Entry(0, 0)
    return value
end
function make_room!(index::At{Index})
    old = load(Items{Entry}, address(index.entries.items))
    store!(address(index.entries.items), Items{Entry}(old.region))
    entries = set_length!(index.entries, max(16, 2 * old.length))
    for k in 1:length(entries)
        entries[k] = Entry(0, 0)
    end
    for k in 0:(old.length - 1)
        entry = load(Entry, after(old.first, k * sizeof(Entry)))
        entry.value == 0 || (entries[place_of(entries, entry.key)] = entry)
    end
    old.room == 0 || give_back!(old.region, old.first, old.room * sizeof(Entry))
    return nothing
end

# One number from two, which other pairs of numbers practically never give.
mixed(a::UInt64, b::UInt64) = (h = (a ⊻ b) * 0x9e3779b97f4a7c15; h ⊻ h >> 29)

# ## Names
#
# The core never compares texts. It makes a number from each name that it reads, which other names practically never give, and
# compares it with the number that Julia made from the same name when it compiled the core: `name!(reader) == name"scene"`.

const NO_LETTERS = 0x811c9dc5
add_letter(name::UInt32, letter::UInt8) = (name ⊻ letter) * 0x01000193
name_of(text::String) = foldl(add_letter, codeunits(text); init = NO_LETTERS)
@noinline function name_of(from::Address, count::Int)
    name = NO_LETTERS
    for k in 0:(count - 1)
        name = add_letter(name, load(UInt8, after(from, k)))
    end
    return name
end
macro name_str(text)
    return name_of(text)
end
const TEXT_SEED = 0xcbf29ce484222325
add_letter(name::UInt64, letter::UInt8) = (name ⊻ letter) * 0x00000100000001b3
