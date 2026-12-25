# # Addresses of 8 bytes in a page
#
# Julia compiles for a computer whose addresses have 8 bytes, and in a page they have 4. Values that lie in memory keep the layout
# of the computer, because the code has the places of fields as numbers. So an address is written with 8 bytes and read with 8:
#
#     load ptr, ptr %field   ──▶   %word = load i64, ptr %field
#                                  %address = inttoptr i64 %word to ptr

has_pointer(T::LLVM.PointerType) = true
has_pointer(T::LLVM.LLVMType) = false
has_pointer(T::LLVM.StructType) = any(has_pointer, T.elements)
has_pointer(T::Union{LLVM.ArrayType, LLVM.VectorType}) = has_pointer(T.element_type)

# The type with a 64-bit number in place of each address.
stored(T::LLVM.LLVMType) = T
stored(::LLVM.PointerType) = LLVM.IntType(64)
stored(T::LLVM.StructType) = has_pointer(T) ? LLVM.StructType([stored(E) for E in T.elements]; packed = LLVM.ispacked(T)) : T
stored(T::LLVM.ArrayType) = has_pointer(T) ? LLVM.ArrayType(stored(T.element_type), T.length) : T
stored(T::LLVM.VectorType) = has_pointer(T) ? LLVM.VectorType(stored(T.element_type), T.length) : T

# `value` in the type in which it is stored, and back.
function converted!(builder, value, T)
    value.value_type == T && return value
    value.value_type isa LLVM.PointerType && return ptrtoint!(builder, value, T)
    if value.value_type isa LLVM.IntegerType
        return inttoptr!(builder, value, T)
    elseif value.value_type isa LLVM.VectorType
        return T.element_type isa LLVM.PointerType ? inttoptr!(builder, value, T) : ptrtoint!(builder, value, T)
    end
    result = LLVM.UndefValue(T)
    parts = T isa LLVM.StructType ? T.elements : fill(T.element_type, T.length)
    for (i, part) in enumerate(parts)
        result = insert_value!(builder, result, converted!(builder, extract_value!(builder, value, i - 1), part), i - 1)
    end
    return result
end

function widen_pointers!(program::LLVM.Module)
    @dispose builder = IRBuilder() begin
        for f in program.functions, block in f.blocks, inst in collect(block.instructions)
            widen!(builder, inst)
        end
    end
    return
end
widen!(builder, inst) = nothing
function widen!(builder, inst::LLVM.LoadInst)
    T = inst.value_type
    has_pointer(T) || return
    position!(builder, LLVM.before(inst))
    replace_uses!(inst, converted!(builder, load!(builder, stored(T), inst.pointer_operand; align = 8), T))
    erase!(inst)
end
function widen!(builder, inst::LLVM.StoreInst)
    T = inst.value_operand.value_type
    has_pointer(T) || return
    position!(builder, LLVM.before(inst))
    store!(builder, converted!(builder, inst.value_operand, stored(T)), inst.pointer_operand; align = 8)
    erase!(inst)
end
function widen!(builder, inst::LLVM.AllocaInst)
    has_pointer(inst.allocated_type) || return
    position!(builder, LLVM.before(inst))
    replace_uses!(inst, alloca!(builder, stored(inst.allocated_type); align = 16))
    erase!(inst)
end
function widen!(builder, inst::LLVM.GetElementPtrInst)
    has_pointer(inst.source_element_type) || return
    position!(builder, LLVM.before(inst))
    indices = LLVM.Value[inst.operands[i] for i in 2:length(inst.operands)]
    replace_uses!(inst, gep!(builder, stored(inst.source_element_type), inst.pointer_operand, indices))
    erase!(inst)
end
widen!(builder, inst::Union{LLVM.AtomicRMWInst, LLVM.AtomicCmpXchgInst}) =
    has_pointer(inst.operands[2].value_type) && error("An atomic change of an address is not supported: ", inst)

# ## Variables
#
# The contents of a variable become a list of parts without gaps, so that each part lies where Julia's layout has it.
const LAYOUT = "e-p:64:64-i64:64-i128:128-n8:16:32:64-S128"

function parts(objects, constant::LLVM.Constant, layout)
    T = constant.value_type
    size = LLVM.abi_size(layout, T)
    if LLVM.isnull(constant)
        return data(zeros(UInt8, size))
    elseif T isa LLVM.PointerType
        return wide(something(moved(objects, constant), constant))
    elseif constant isa ConstantInt
        new = size == 8 ? place(objects, convert(UInt, constant)) : nothing
        return isnothing(new) ? LLVM.Constant[constant] : wide(new)
    elseif constant isa Union{ConstantStruct, LLVM.ConstantArray}
        contents, done = LLVM.Constant[], 0
        for i in 1:length(constant.operands)
            part = constant.operands[i]
            offset = T isa LLVM.StructType ? Int(LLVM.offsetof(layout, T, i)) : done
            append!(contents, data(zeros(UInt8, offset - done)))
            append!(contents, parts(objects, part, layout))
            done = offset + Int(LLVM.abi_size(layout, part.value_type))
        end
        return append!(contents, data(zeros(UInt8, size - done)))
    end
    return LLVM.Constant[constant]
end

function move_variables!(objects::Objects)
    layout = LLVM.DataLayout(LAYOUT)
    known = Set(values(objects.globals))
    for variable in collect(objects.program.globals)
        variable in known && continue
        variable.name == "next_free" && continue
        (startswith(variable.name, "object") || startswith(variable.name, "list") || variable.name in ("type_lists", "type_names", "jl_small_typeof")) && continue
        initializer = variable.initializer
        ## A variable of Julia itself, such as the handle of its library, is only passed on.
        known_object = variable.name in ("jl_nothing", "jl_true", "jl_false", "jl_emptytuple", "jl_emptysvec")
        contents = isnothing(initializer) && known_object ? wide(object!(objects, unsafe_load(dlsym_julia(variable.name)))) :
            isnothing(initializer) ? LLVM.Constant[int(0)] : parts(objects, initializer, layout)
        length(contents) == 1 && contents[1] == initializer && continue
        new = constant!(objects.program, "variable", contents)
        replace_uses!(variable, new)
        name = variable.name
        erase!(variable)
        new.name = name
    end
    return
end

dlsym_julia(name) = Ptr{UInt}(Libdl.dlsym(Libdl.dlopen("libjulia-internal"), name))
