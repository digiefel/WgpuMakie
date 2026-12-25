# # The runtime
#
# Compiled Julia code calls functions of Julia's runtime, which is written in C: to get memory for a vector, to make a text, to stop
# with an error. This file has the few that ordinary functions call, under the same names, so that the linker puts them in their place.
# A function that is missing here ends the calculation when it is called (see `end_missing!` in compile.jl).
#
# All memory comes from one place, which a page empties after each calculation. So nothing is collected in between:
#
#     static data │ vector │ text │ vector │ ...            free
#                 ▲                        ▲
#                 start                    next
module Runtime

const Address = Ptr{UInt8}

end_calculation() = Base.llvmcall(("""
    declare void @llvm.trap()
    define void @entry() #0 {
      call void @llvm.trap()
      unreachable
    }
    attributes #0 = { alwaysinline noreturn }""", "entry"), Union{}, Tuple{})

# The address of a variable in `VARIABLES` of compile.jl.
address_of(name) = :(Base.llvmcall(($("""
    @$name = external global i64
    define ptr @entry() #0 { ret ptr @$name }
    attributes #0 = { alwaysinline }"""), "entry"), Ptr{Int64}, Tuple{}))
macro variable(name)
    return address_of(name)
end

# ## Memory

const PAGE = 1 << 16

"A new object with `bytes` bytes. The 8 bytes before it have its type, as in Julia. Its address is a multiple of 16."
@noinline function new_object(bytes::Int64, type::Address)
    next = @variable(next_free)
    object = (unsafe_load(next) + 8 + 15) & -16
    stop = object + bytes
    pages = ccall("extern memory_pages", llvmcall, Int32, ()) % UInt32 % Int64
    if stop > pages * PAGE
        grown = ccall("extern grow_memory", llvmcall, Int32, (Int32,), ((stop - pages * PAGE + PAGE - 1) >> 16) % Int32)
        grown == -1 % Int32 && end_calculation()
    end
    unsafe_store!(next, stop)
    pointer = Ptr{UInt8}(object)
    unsafe_store!(Ptr{UInt64}(pointer - 8), UInt64(UInt(type)))
    return pointer
end

"Take `bytes` bytes for the arguments of a call. A page calls this before the call."
take_memory(bytes::Int32) = new_object(bytes % Int64, Address(0))

"Give back all memory. A page calls this after it has read the result."
function free_all()
    unsafe_store!(@variable(next_free), Int64(UInt(ccall("extern heap_start", llvmcall, Ptr{UInt8}, ()))))
    ## A type is only a number, but `x isa GridContent` reads the name of the type at that place.
    names = @variable(type_names)
    for i in 1:unsafe_load(names)
        unsafe_store!(Ptr{Int64}(1024 + 16i), unsafe_load(names, i + 1))
    end
    return nothing
end

# A `Memory` has its length, the address of its entries, and then the entries.
function jl_alloc_genericmemory_unchecked(task::Address, bytes::Int64, type::Address)
    memory = new_object(16 + bytes, type)
    unsafe_store!(Ptr{UInt64}(memory + 8), UInt64(UInt(memory + 16)))
    return memory
end

"The list of the type of `object` (see objects.jl)."
function type_list(object::Address)
    number = (unsafe_load(Ptr{Int64}(object - 8)) & -16 - 1024) >> 4
    number < 0 && end_calculation()
    list = Ptr{Int64}(unsafe_load(@variable(type_lists), number + 1))
    list == C_NULL && end_calculation()
    return list
end

# Julia copies numbers without the runtime. This is for entries with addresses, such as those of a vector of texts.
function jl_genericmemory_copyto(to::Address, first_to::Address, from::Address, first_from::Address, entries::Int64)
    memmove(first_to, first_from, unsafe_load(type_list(to)) * entries)
    return nothing
end
memmove(to, from, bytes) = Base.memmove(to, from, bytes % UInt)

# ## Texts
#
# A `String` has its length, its bytes, and a zero.

"The address of a type in Julia, for which objects.jl puts a number."
@generated type_address(::Type{T}) where {T} = :(Ptr{UInt8}($(UInt(pointer_from_objref(T)))))
# Julia has small numbers for the types that occur most.
for value in Any["", 'a', Int64(0), Int32(0), UInt64(0), UInt32(0)]
    number = unsafe_load(Ptr{UInt}(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), value) - 8)) & ~UInt(15)
    @eval tag(::Type{$(typeof(value))}) = Address($number)
end

function ijl_alloc_string(length::Int64)
    text = new_object(8 + length + 1, tag(String))
    unsafe_store!(Ptr{Int64}(text), length)
    unsafe_store!(text + 8 + length, 0x00)
    return text
end

# Julia lets a text and a vector share their bytes. Here each has its own.
function jl_string_to_genericmemory(text::Address)
    length = unsafe_load(Ptr{Int64}(text))
    memory = jl_alloc_genericmemory_unchecked(text, length, type_address(Memory{UInt8}))
    unsafe_store!(Ptr{Int64}(memory), length)
    copy_bytes(memory + 16, text + 8, length)
    return memory
end
function jl_genericmemory_to_string(memory::Address, length::Int64)
    text = ijl_alloc_string(length)
    copy_bytes(text + 8, entries(memory), length)
    return text
end
function ijl_pchar_to_string(bytes::Address, length::Int64)
    text = ijl_alloc_string(length)
    copy_bytes(text + 8, bytes, length)
    return text
end
entries(memory::Address) = Ptr{UInt8}(unsafe_load(Ptr{UInt64}(memory + 8)))
copy_bytes(to, from, bytes) = (unsafe_copyto!(to, from, bytes); nothing)

function memcmp(a::Address, b::Address, bytes::UInt64)
    for i in 1:(bytes % Int64)
        x, y = unsafe_load(a, i), unsafe_load(b, i)
        x == y || return x < y ? -1 % Int32 : 1 % Int32
    end
    return 0 % Int32
end
# Whether two objects of the same type are the same value. This knows texts, and ends the calculation for any other type.
function jl_egal__unboxed(a::Address, b::Address, type::UInt64)
    a == b && return 1 % Int32
    type == UInt(tag(String)) || end_calculation()
    bytes = unsafe_load(Ptr{UInt64}(a))
    return (bytes == unsafe_load(Ptr{UInt64}(b)) && memcmp(a + 8, b + 8, bytes) == 0) % Int32
end

# ## Boxes
#
# A number that lies on its own in memory, for a place that can have values of several types.

box(value::T) where {T} = (object = new_object(sizeof(T), tag(T)); unsafe_store!(Ptr{T}(object), value); object)
ijl_box_int64(value::Int64) = box(value)
ijl_box_int32(value::Int32) = box(value)
ijl_box_uint64(value::UInt64) = box(value)
ijl_box_uint32(value::UInt32) = box(value)
ijl_box_float32(value::Float32) = (object = new_object(4, type_address(Float32)); unsafe_store!(Ptr{Float32}(object), value); object)
ijl_box_float64(value::Float64) = (object = new_object(8, type_address(Float64)); unsafe_store!(Ptr{Float64}(object), value); object)
ijl_box_char(value::UInt32) = box(reinterpret(Char, value))

# ## Tuples

"Entry `i` of a tuple, counted from 0, as an object."
function ijl_get_nth_field_checked(tuple::Address, i::Int64)
    list = type_list(tuple)
    0 <= i < unsafe_load(list) || end_calculation()
    offset, bytes, entry_type = unsafe_load(list, 3i + 2), unsafe_load(list, 3i + 3), unsafe_load(list, 3i + 4)
    bytes == -1 && return Address(entry_type)
    bytes == 0 && return Address(unsafe_load(Ptr{Int64}(tuple + offset)))
    entry_type == 0 && end_calculation()
    object = new_object(bytes, Address(entry_type))
    memmove(object, tuple + offset, bytes)
    return object
end

# StaticCompiler wants a function without arguments first.
const LIBRARY = [
    (free_all, Tuple{}), (take_memory, Tuple{Int32}), (new_object, Tuple{Int64, Address}),
    (jl_alloc_genericmemory_unchecked, Tuple{Address, Int64, Address}),
    (jl_genericmemory_copyto, Tuple{Address, Address, Address, Address, Int64}),
    (ijl_get_nth_field_checked, Tuple{Address, Int64}),
    (ijl_alloc_string, Tuple{Int64}), (jl_string_to_genericmemory, Tuple{Address}), (jl_genericmemory_to_string, Tuple{Address, Int64}),
    (ijl_pchar_to_string, Tuple{Address, Int64}),
    (memcmp, Tuple{Address, Address, UInt64}), (jl_egal__unboxed, Tuple{Address, Address, UInt64}),
    (ijl_box_int64, Tuple{Int64}), (ijl_box_int32, Tuple{Int32}), (ijl_box_uint64, Tuple{UInt64}), (ijl_box_uint32, Tuple{UInt32}), (ijl_box_char, Tuple{UInt32}), (ijl_box_float32, Tuple{Float32}), (ijl_box_float64, Tuple{Float64}),
]
end
