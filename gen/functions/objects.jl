# # The objects of Julia that the code refers to
#
# Compiled code has the addresses of objects in the running Julia: types, texts, tables of digits. A file for a page has to bring
# those objects along. This file writes each of them into the program, with the layout that it has in Julia:
#
#     Julia:    … 140366078171728 …        ──▶  "exact"
#     program:  … @object + 16 …           ──▶  type │ 5 │ e x a c t
#
# Compiled code mostly compares types with each other. So a type is only a number here, and so is any other object without contents,
# such as `nothing`. The numbers lie where a page has no memory, so code that wants to look inside of a type ends the calculation.
# The runtime looks inside of two kinds of types, so these have lists: a tuple's type has its entries, for code that takes entry `i`
# while it doesn't know the type, and the type of a `Memory` has the bytes of one entry, for a copy:
#
#     Tuple{Int64, String}  ──▶  2 │ 0, 8 bytes, Int64 │ 8, address, 0
#     Memory{String}        ──▶  8

mutable struct Objects
    program::LLVM.Module
    "Every object whose address the compiler wrote into the code."
    values::Dict{UInt, Any}
    "The same addresses in order, to find the object of an address inside of it."
    order::Vector{UInt}
    globals::Dict{UInt, LLVM.GlobalVariable}
    "The objects that are only a number, in the order of their numbers."
    numbered::Vector{UInt}
end
Objects(program, values) = Objects(program, values, sort!(collect(keys(values))), Dict(), [])

const FIRST_NUMBER = 1024 # smaller numbers are Julia's own for the types that occur most
function number!(objects::Objects, address)
    i = findfirst(==(address), objects.numbered)
    isnothing(i) && (push!(objects.numbered, address); i = length(objects.numbered))
    return Int(FIRST_NUMBER) + 16i
end

const HEAD = 16
object_at(address::UInt) = unsafe_pointer_to_objref(Ptr{Cvoid}(address))
header(address) = unsafe_load(Ptr{UInt}(address - 8)) & ~UInt(15)

int(value, bits = 64) = ConstantInt(LLVM.IntType(bits), value)
at(variable, offset) = const_gep(LLVM.IntType(8), variable, LLVM.Constant[int(offset)])
# An address has 4 bytes in a page and 8 in the layout of the objects.
wide(pointer) = LLVM.Constant[pointer, int(0, 32)]
function wide(pointer::LLVM.ConstantExpr)
    pointer.opcode == LLVM.Opcode.IntToPtr && return LLVM.Constant[pointer.operands[1]]
    return LLVM.Constant[pointer, int(0, 32)]
end

"The place in the program of the object that Julia has at `address`."
function object!(objects::Objects, address::UInt)
    is_opaque(object_at(address)) && return const_inttoptr(int(number!(objects, address)), LLVM.PointerType())
    if !haskey(objects.globals, address)
        ## Objects may refer to each other, so there is a place before there are contents.
        placeholder = objects.globals[address] = LLVM.GlobalVariable(objects.program, LLVM.IntType(8), "object")
        contents = [int(0); type_word(objects, address); payload(objects, object_at(address), address)]
        variable = objects.globals[address] = constant!(objects.program, "object", contents)
        replace_uses!(placeholder, variable)
        erase!(placeholder)
    end
    return at(objects.globals[address], HEAD)
end

# What the word before an object of type `T` has: a number for the types that occur most, and else the type's address.
type_word(objects, T::DataType) = haskey(SMALL, T) ? [int(SMALL[T])] : wide(object!(objects, UInt(pointer_from_objref(T))))
const SMALL = Dict{Any, UInt}()
for value in Any[true, 'a', "", :a, Int8(0), Int16(0), Int32(0), Int64(0), UInt8(0), UInt16(0), UInt32(0), UInt64(0)]
    word = header(UInt(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), value)))
    word < 64 << 4 && (SMALL[typeof(value)] = word)
end
is_opaque(value) = value isa Union{Type, Core.TypeName, Module, Method, Core.MethodInstance, Core.CodeInstance, Core.Binding, Core.SimpleVector, Task}
type_word(objects, address::UInt) = header(address) < 64 << 4 ? LLVM.Constant[int(header(address))] : wide(object!(objects, header(address)))

data(bytes) = isempty(bytes) ? LLVM.Constant[] : LLVM.Constant[ConstantDataArray(LLVM.IntType(8), collect(UInt8, bytes))]
bytes_at(address, count) = data(unsafe_load(Ptr{UInt8}(address), i) for i in 1:count)

payload(objects, value, address) = fields(objects, typeof(value), address)
payload(objects, text::String, address) = [int(sizeof(text)); data([codeunits(text); 0x00])]
payload(objects, name::Symbol, address) = [int(0); int(0); int(0); data([codeunits(String(name)); 0x00])]
function payload(objects, memory::GenericMemory{K, T}, address) where {K, T}
    entries = LLVM.Constant[]
    for i in 1:length(memory)
        place = UInt(pointer(memory)) + (i - 1) * Base.elsize(memory)
        append!(entries, field(objects, T, place, Base.elsize(memory)))
    end
    ## After such entries, one byte for each says which of the types it has.
    if T isa Union && Base.allocatedinline(T)
        append!(entries, bytes_at(UInt(pointer(memory)) + length(memory) * Base.elsize(memory), length(memory)))
    end
    return [int(length(memory)); wide(at(objects.globals[address], HEAD + 16)); entries]
end

# The bytes of a struct at `place`, field by field, with the unused bytes between them.
function fields(objects, T::DataType, place)
    Base.datatype_pointerfree(T) && return bytes_at(place, sizeof(T))
    T <: GenericMemoryRef && return reference(objects, place)
    contents, done = LLVM.Constant[], 0
    for i in 1:fieldcount(T)
        offset = Int(fieldoffset(T, i))
        append!(contents, data(zeros(UInt8, offset - done)))
        size = Base.allocatedinline(fieldtype(T, i)) ? sizeof_inline(fieldtype(T, i)) : 8
        append!(contents, field(objects, fieldtype(T, i), place + offset, size))
        done = offset + size
    end
    return append!(contents, data(zeros(UInt8, sizeof(T) - done)))
end
sizeof_inline(T) = T isa Union ? Base.aligned_sizeof(T) + 1 : sizeof(T)
function field(objects, T, place, size)
    if Base.allocatedinline(T)
        return T isa Union ? bytes_at(place, size) : fields(objects, T, place)
    end
    inner = unsafe_load(Ptr{UInt}(place))
    return inner == 0 ? LLVM.Constant[int(0)] : wide(object!(objects, inner))
end
function reference(objects, place)
    entry, memory = unsafe_load(Ptr{UInt}(place), 1), unsafe_load(Ptr{UInt}(place), 2)
    start = object!(objects, memory)
    ## Entries that are one of several types, or have no bytes, are found by their number.
    counted = entry < UInt(1) << 32
    counted && return [int(entry); wide(start)]
    return [wide(at(start, 16 + Int(entry - UInt(pointer(object_at(memory)))))); wide(start)]
end

# ## The lists of types

entry_list(objects, type) = nothing
entry_list(objects, ::Type{Union{}}) = nothing
function entry_list(objects, type::Type{<:GenericMemory})
    T = eltype(type)
    return isconcretetype(type) && !(T isa Union && Base.allocatedinline(T)) ? [int(Base.elsize(type))] : nothing
end
function entry_list(objects, type::Type{<:Tuple})
    isconcretetype(type) && fieldcount(type) > 0 || return nothing
    entries = LLVM.Constant[int(fieldcount(type))]
    for i in 1:fieldcount(type)
        T = fieldtype(type, i)
        if Base.issingletontype(T) # The entry has no bytes: the list gives the object itself.
            append!(entries, [int(0); int(-1); wide(object!(objects, UInt(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), T.instance))))])
            continue
        end
        inline = Base.allocatedinline(T)
        append!(entries, [int(fieldoffset(type, i)); int(inline ? sizeof_inline(T) : 0)])
        append!(entries, inline && T isa DataType ? type_word(objects, T) : [int(0)])
    end
    return entries
end

"Write the variable `type_lists`, with the address of a list for each number. An object without a list has 0."
function write_lists!(objects::Objects)
    if haskey(objects.program.globals, "jl_small_typeof")
        small = LLVM.Constant[]
        for i in 1:128
            type = unsafe_load(cglobal(:jl_small_typeof, UInt), i)
            append!(small, type == 0 ? [int(0)] : wide(object!(objects, type)))
        end
        constant!(objects.program, "jl_small_typeof", small)
    end
    contents, i, names = LLVM.Constant[int(0)], 0, LLVM.Constant[]
    while (i += 1) <= length(objects.numbered) # A list can bring in more types.
        value = object_at(objects.numbered[i])
        push!(names, int(value isa DataType ? number!(objects, UInt(pointer_from_objref(value.name))) : 0))
        list = entry_list(objects, object_at(objects.numbered[i]))
        append!(contents, isnothing(list) ? [int(0)] : wide(constant!(objects.program, "list", list)))
    end
    constant!(objects.program, "type_lists", contents).linkage = LLVM.Linkage.External
    length(names) < 4032 || error("The code refers to too many types: ", length(names))
    constant!(objects.program, "type_names", [int(length(names)); names]).linkage = LLVM.Linkage.External
    return
end
function constant!(program, name, contents)
    constant = ConstantStruct(convert(Vector{LLVM.Constant}, contents); packed = true)
    variable = LLVM.GlobalVariable(program, constant.value_type, "")
    haskey(program.globals, name) && name in ("type_lists", "type_names", "jl_small_typeof") && (old = program.globals[name]; replace_uses!(old, variable); erase!(old))
    variable.name = name
    variable.initializer = constant
    variable.linkage = LLVM.Linkage.Internal
    variable.alignment = 16
    return variable
end

# ## The addresses in the code

"What stands for the number `word` in the program: a place in an object, or nothing if it is no address of one."
function place(objects::Objects, word::UInt; inside = false)
    haskey(objects.values, word) && return object!(objects, word)
    inside || return nothing
    ## The word before an object, with its type.
    haskey(objects.values, word + 8) && !is_opaque(objects.values[word + 8]) && return at(object!(objects, word + 8), -8)
    i = searchsortedlast(objects.order, word)
    i == 0 && return nothing
    start = objects.order[i]
    value = objects.values[start]
    ## Code that chooses between two kinds of objects first adds an offset for each kind, and that place can lie behind the object.
    word - start >= size_of(value) + 32 && return nothing
    is_opaque(value) && return const_inttoptr(int(number!(objects, start) + word - start), LLVM.PointerType())
    return at(object!(objects, start), Int(word - start))
end
size_of(value) = sizeof(typeof(value))
size_of(value::String) = 9 + sizeof(value)
size_of(value::Symbol) = 25 + sizeof(String(value))
size_of(value::Core.SimpleVector) = 8 + 8 * length(value)
size_of(value::GenericMemory) = 16 + sizeof(value)

moved(objects, value) = nothing
function moved(objects, constant::ConstantInt)
    constant.value_type.width == 64 || return nothing
    found = place(objects, convert(UInt, constant))
    isnothing(found) && return nothing
    is_opaque(object_at(convert(UInt, constant))) && return int(number!(objects, convert(UInt, constant)))
    return const_ptrtoint(found, LLVM.IntType(64))
end
function moved(objects, constant::LLVM.ConstantExpr)
    if constant.opcode == LLVM.Opcode.IntToPtr
        inner = constant.operands[1]
        inner isa ConstantInt || return nothing
        word = convert(UInt, inner)
        (word < 1 << 20 || word == typemax(UInt)) && return nothing
        found = place(objects, word; inside = true)
        isnothing(found) && (push!(UNKNOWN, word); return nothing)
        return found
    elseif constant.opcode == LLVM.Opcode.GetElementPtr
        base = moved(objects, constant.operands[1])
        isnothing(base) && return nothing
        return const_gep(constant.source_element_type, base, LLVM.Constant[constant.operands[i] for i in 2:length(constant.operands)])
    end
    return nothing
end
const UNKNOWN = Set{UInt}()

# Code also reads what a type says about itself, for example how many entries a tuple has. A type never changes, so what Julia has at
# that place now takes the place of the reading. Returns whether it found any.
function read_types!(program::LLVM.Module, values)
    changed = false
    for f in program.functions, block in f.blocks, load in collect(block.instructions)
        load isa LLVM.LoadInst && load.pointer_operand isa LLVM.ConstantExpr && load.pointer_operand.opcode == LLVM.Opcode.IntToPtr || continue
        load.pointer_operand.operands[1] isa ConstantInt || continue
        word = convert(UInt, load.pointer_operand.operands[1])
        in_type(values, word) || continue
        T = load.value_type
        if T isa LLVM.PointerType
            found = unsafe_load(Ptr{UInt}(word))
            owner = type_at(values, word)
            if owner isa DataType && word - UInt(pointer_from_objref(owner)) == fieldoffset(DataType, Base.fieldindex(DataType, :layout))
                push!(LAYOUTS, found)
            elseif found != 0
                values[found] = object_at(found)
            end
            new = const_inttoptr(int(found), T)
        elseif T isa LLVM.IntegerType && T.width in (8, 16, 32, 64)
            new = int(unsafe_load(Ptr{Dict(8 => UInt8, 16 => UInt16, 32 => UInt32, 64 => UInt64)[Int(T.width)]}(word)), T.width)
        else
            continue
        end
        replace_uses!(load, new)
        erase!(load)
        changed = true
    end
    return changed
end
# Where Julia describes the memory of a type's values, in 24 bytes.
const LAYOUTS = Set{UInt}()
in_type(values, word) = !isnothing(type_at(values, word)) || any(start -> start <= word < start + 24, LAYOUTS)
function type_at(values, word)
    for (start, value) in values
        value isa Union{DataType, Core.SimpleVector} && start <= word < start + size_of(value) && return value
    end
    return nothing
end

# A `switch` needs numbers that are known now, but the linker chooses the places of the objects. So each object in it gets a number that
# no address has, and a comparison before the `switch` finds that number.
function number_cases!(objects, switch)
    compared = switch.operands[1]
    @dispose builder = IRBuilder() begin
        position!(builder, LLVM.before(switch))
        for i in 3:2:length(switch.operands) # The value of a case, and then the block to go to.
            object = moved(objects, switch.operands[i])
            isnothing(object) && continue
            number = int(1 << 40 + i)
            compared = select!(builder, icmp!(builder, LLVM.IntPredicate.EQ, switch.operands[1], object), number, compared)
            LLVM.API.LLVMSetOperand(switch, i - 1, number)
        end
    end
    LLVM.API.LLVMSetOperand(switch, 0, compared)
    return
end

"Replace each address of an object in the code by its place in the program."
function move_objects!(program::LLVM.Module, values)
    objects = Objects(program, values)
    empty!(UNKNOWN)
    for f in collect(program.functions), block in f.blocks, inst in collect(block.instructions)
        inst isa LLVM.SwitchInst && number_cases!(objects, inst)
    end
    for f in collect(program.functions), block in f.blocks, inst in collect(block.instructions), i in 1:length(inst.operands)
        operand = inst.operands[i]
        operand isa LLVM.Constant || continue
        new = moved(objects, operand)
        isnothing(new) || LLVM.API.LLVMSetOperand(inst, i - 1, new)
    end
    return objects
end
