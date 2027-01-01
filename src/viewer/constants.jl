# # The tables of the core
#
# The core has tables that never change: the kinds of plots with their attributes, and the texts of the shaders. Julia makes them
# as ordinary vectors while it compiles the core. A program without Julia can't have such vectors, so this file packs them into
# one row of bytes, which is a constant of the program, as a text in a program in C is:
#
#     kinds:  │ "lines", 21 attributes from byte 5200 on, … │ "shapes", … │ …
#                                          │
#                      ┌───────────────────┘
#                      ▼
#     byte 5200:       │ "model", 16 numbers, … │ "space", 1 number, … │ …
#
# An entry has the same bytes here as in the memory of the core, so that the core reads both in the same way.

"A list in the table: `length` entries, of which the first one is `start` bytes after the beginning of the table."
primitive type Constants{T} 64 end
Constants{T}(start, length) where {T} = reinterpret(Constants{T}, UInt64(length) << 32 | UInt64(start))
Base.eltype(::Type{Constants{T}}) where {T} = T
@inline Base.length(list::Constants) = (reinterpret(UInt64, list) >> 32) % Int
@inline Base.lastindex(list::Constants) = length(list)
@inline place_of(list::Constants{T}, i::Int) where {T} = after(table(), (reinterpret(UInt64, list) % UInt32) % Int + (i - 1) * sizeof(T))
@inline Base.getindex(list::Constants{T}, i::Integer) where {T} = entry(T, checked_place(reinterpret(Constants{UInt8}, list), i % Int, sizeof(T)))
# Where entry `i` is, if the list has it. One function finds it for lists of all types.
@noinline function checked_place(list::Constants{UInt8}, i::Int, size::Int)
    1 <= i <= length(list) || fault()
    return place_of(list, (i - 1) * size + 1)
end
@inline Base.iterate(list::Constants{T}, i::Int = 1) where {T} = i <= length(list) ? (entry(T, place_of(list, i)), i + 1) : nothing

# ## Packing
#
# These functions run while Julia compiles the core.

# Add vectors to the table, and return where they are.
function pack!(table::Vector{UInt8}, items::Vector{T}) where {T}
    isbitstype(T) || return pack!(table, [pack!(table, item) for item in items])
    append!(table, zeros(UInt8, -length(table) & (Base.datatype_alignment(T) - 1)))
    start = length(table)
    append!(table, zeros(UInt8, sizeof(T) * length(items)))
    for (i, item) in enumerate(items)
        write_bytes!(table, start + (i - 1) * sizeof(T), item)
    end
    return Constants{T}(start, length(items))
end
pack!(table::Vector{UInt8}, text::String) = pack!(table, Vector{UInt8}(text))
pack!(table::Vector{UInt8}, item) = item

# Write the bytes of `value` from the byte `start` on. The bytes between its fields stay 0.
function write_bytes!(table::Vector{UInt8}, start::Int, value::T) where {T}
    if isprimitivetype(T)
        table[start .+ (1:sizeof(T))] = reinterpret(UInt8, [value])
    else
        for i in 1:fieldcount(T)
            write_bytes!(table, start + Int(fieldoffset(T, i)), getfield(value, i))
        end
    end
    return
end

# The code that returns the address of a table or a text: a constant in the language of LLVM, the compiler that Julia uses.
function table_code(table::Vector{UInt8}, align::Int = 16)
    bytes = join("\\" * uppercase(string(byte; base = 16, pad = 2)) for byte in table)
    address = "i$(8sizeof(Address))"
    code = """
    @table = private unnamed_addr constant [$(length(table)) x i8] c"$bytes", align $align
    define $address @entry() #0 {
      %address = ptrtoint ptr @table to $address
      ret $address %address
    }
    attributes #0 = { alwaysinline }
    """
    return :(Base.llvmcall(($code, "entry"), Address, Tuple{}))
end
