# Turn a function of an animation into a shader: see `animations.jl` in WgpuMakie. The compiler of WebGPU.jl translates the function from Julia to WGSL,
# the language of shaders. This file only says how the function gets its arrays and parameters, and where its result goes:
#
#     drift(now, i)                          in the shader
#     now.positions[i]                       now1[2 * i - 2], now1[2 * i - 1]
#     now.speed                              parameters[0].x
#     returns (; positions = …)              next1[2 * i - 2] = …
module WgpuMakieWebGPUExt

using WgpuMakie: WgpuMakie, Add, CardArray, Each, Shader, count_words
using WebGPU: WebGPU
using WebGPU.Compiler: Compiler, @intrinsic, Emitter, WGSL, Unit, def!, line!, operands, leaves, construct, fieldpaths, helpercode, emit_body, compile_llvm,
    device_return_type
using WebGPU.GPUCompiler: GPUCompiler

# ## What a shader reads and writes, in words of 32 bits

# Nothing writes the arrays that a shader reads while it runs, so the compiler may join equal reads and leave out those that nothing needs.
@intrinsic now_word(slot::UInt32, place::UInt32)::UInt32 "memory(none) speculatable"
@intrinsic parameter_word(place::UInt32)::UInt32 "memory(none) speculatable"
@intrinsic piece_number()::UInt32 "memory(none) speculatable"
@intrinsic next_word(slot::UInt32, place::UInt32, value::UInt32)::Nothing "memory(inaccessiblemem: write)"
@intrinsic add_word(slot::UInt32, place::UInt32, value::UInt32)::Nothing "memory(inaccessiblemem: readwrite)"
slot(inst) = convert(Int, operands(inst)[1])
Compiler.intrinsic!(E::Emitter{WGSL}, inst, ::Val{:now_word}, a) = def!(E, inst, "now$(slot(inst))[$(a[2])]")
Compiler.intrinsic!(E::Emitter{WGSL}, inst, ::Val{:parameter_word}, a) = def!(E, inst, "parameters[$(a[1]) >> 2u][$(a[1]) & 3u]")
Compiler.intrinsic!(E::Emitter{WGSL}, inst, ::Val{:piece_number}, a) = def!(E, inst, "piece")
Compiler.intrinsic!(E::Emitter{WGSL}, inst, ::Val{:next_word}, a) = line!(E, "next$(slot(inst))[$(a[2])] = $(a[3]);")
Compiler.intrinsic!(E::Emitter{WGSL}, inst, ::Val{:add_word}, a) = line!(E, "atomicAdd(&sum$(slot(inst))[$(a[2])], $(a[3]));")

# ## Arrays

# The number of entries along each side.
@inline sides(::CardArray{T, N, Slot, Place}) where {T, N, Slot, Place} = ntuple(k -> parameter_word(UInt32(Place + k - 1)), Val(N))
# In whole numbers of 32 bits, as the numbers of the entries: those of 64 bits take several operations each.
@inline Base.size(array::CardArray) = map(side -> side % Int32, sides(array))
# The place of an entry, counted from 0.
@inline place(array::CardArray{T, N}, i::Vararg{Integer, N}) where {T, N} =
    foldr(((k, side), rest) -> k % UInt32 - 0x00000001 + side * rest, map(tuple, i, sides(array)); init = 0x00000000)
@inline Base.getindex(array::CardArray{T, N}, i::Vararg{Integer, N}) where {T, N} = entry(array, place(array, i...))
@inline Base.getindex(array::CardArray{T, 1}, i::Integer) where {T} = entry(array, i % UInt32 - 0x00000001)

@generated function entry(::CardArray{T, N, Slot}, place::UInt32) where {T, N, Slot}
    word(offset, P) = :(reinterpret($P, now_word($(UInt32(Slot)), first + $(UInt32(offset ÷ 4)))))
    return :(first = place * $(UInt32(count_words(T))); $(construct(T, 0, word)))
end
@generated function set_entry!(::CardArray{T, N, Slot}, place::UInt32, value::T) where {T, N, Slot}
    writes = [:(next_word($(UInt32(Slot)), first + $(UInt32(offset ÷ 4)), reinterpret(UInt32, $part))) for (offset, _, part) in fieldpaths(T, :value)]
    return :(first = place * $(UInt32(count_words(T))); $(writes...); nothing)
end
@generated function add_entry!(::CardArray{T, N, Slot}, place::UInt32, value::T) where {T, N, Slot}
    adds = [:(add_word($(UInt32(Slot)), first + $(UInt32(offset ÷ 4)), reinterpret(UInt32, $part))) for (offset, _, part) in fieldpaths(T, :value)]
    return :(first = place * $(UInt32(count_words(T))); $(adds...); nothing)
end

# ## The shader

# What the function gets as `now`.
@generated function present(::Type{Arrays}, ::Type{Parameters}) where {Arrays, Parameters}
    word(offset, P) = :(reinterpret($P, parameter_word($(UInt32(offset ÷ 4)))))
    arrays = Expr(:call, Arrays, Expr(:tuple, (type.instance for type in fieldtypes(Arrays))...))
    return :(merge($arrays, $(construct(Parameters, 0, word))))
end

# The numbers of the entry with this place, counted from 1.
@inline numbers_of(place, sides::Tuple{UInt32}) = (Int32(1) + place % Int32,)
@inline numbers_of(place, sides::Tuple) = (Int32(1) + (place % first(sides)) % Int32, numbers_of(place ÷ first(sides), Base.tail(sides))...)

function compute(::Type{F}, ::Type{Arrays}, ::Type{Parameters}, ::Val{Over}) where {F, Arrays, Parameters, Over}
    now, piece = present(Arrays, Parameters), piece_number()
    sizes = sides(getfield(now, Over))
    piece < prod(sizes) || return
    set_entries!(now, piece, F.instance(now, numbers_of(piece, sizes)...))
    return
end
@generated function set_entries!(now, piece, values::NamedTuple{Names}) where {Names}
    writes = [:(put!(now.$name, piece, values.$name)) for name in Names]
    return :($(writes...); nothing)
end
# A value for the entry of this piece, or something to add to other entries.
@inline put!(array, piece, value) = set_entry!(array, piece, convert(eltype(array), value))
@inline put!(array, piece, add::Add) = add_entry!(array, place(array, add.entry...), convert(eltype(array), add.value))
@inline put!(array, piece, adds::Tuple{Vararg{Add}}) = foreach(add -> put!(array, piece, add), adds)

# How many pieces the graphics card computes together, as `TOGETHER_PIECES` in `animate.jl` of the core says.
const TOGETHER = 64
# How many arrays a shader can use on every graphics card, as WebGPU guarantees.
const MOST_ARRAYS = 8

"""
    shader(f, Arrays, Parameters) -> Shader

The shader of a function for `now` with these types of its arrays and parameters: see `card_types`.
"""
shader(@nospecialize(f), Arrays, Parameters) = shader(f, nothing, Arrays, Parameters)
shader(each::Each, Arrays, Parameters) = shader(each.step, each.over, Arrays, Parameters)
function shader(@nospecialize(f), over, Arrays, Parameters)
    F, world = typeof(f), Base.get_world_counter()
    Base.issingletontype(F) || throw(ArgumentError("`$f` uses variables from around it. Give them to the animation as parameters."))
    names, sums = written_names(f, over, Arrays, Parameters, world)
    source = GPUCompiler.methodinstance(typeof(compute), Tuple{Type{F}, Type{Arrays}, Type{Parameters}, Val{isnothing(over) ? first(names) : over}}, world)
    body, others = GPUCompiler.JuliaContext() do _
        unit = Unit{WGSL}()
        body, _ = emit_body(unit, compile_llvm(source, world)[2])
        (body, [unit.structdecls; helpercode(unit)])
    end
    slots = [name => slot for (slot, name) in enumerate(fieldnames(Arrays))]
    reads = filter(((_, slot),) -> contains(body, "now$slot["), slots)
    writes = filter(((name, _),) -> name in names, slots)
    adds = filter(((name, _),) -> name in sums, slots)
    used = length(reads) + length(writes) + length(adds)
    used <= MOST_ARRAYS || throw(ArgumentError("`$f` uses $used arrays, counting those that it reads and writes twice. Browsers allow $MOST_ARRAYS: split it into two steps."))
    ## A uniform buffer has at least one row of 4 words.
    rows = max(cld(count_words(Parameters) + sum(ndims, fieldtypes(Arrays); init = 0), 4), 1)
    lines = [
        others
        "@group(0) @binding(0) var<uniform> parameters: array<vec4<u32>, $rows>;"
        ["@group(0) @binding($binding) var<storage, read> now$slot: array<u32>;" for (binding, (_, slot)) in enumerate(reads)]
        ["@group(0) @binding($(length(reads) + binding)) var<storage, read_write> next$slot: array<u32>;" for (binding, (_, slot)) in enumerate(writes)]
        ["@group(0) @binding($(length(reads) + length(writes) + binding)) var<storage, read_write> sum$slot: array<atomic<u32>>;" for (binding, (_, slot)) in enumerate(adds)]
        "@compute @workgroup_size($TOGETHER)"
        "fn main(@builtin(global_invocation_id) id: vec3<u32>, @builtin(num_workgroups) groups: vec3<u32>) {"
        "  let piece = id.x + id.y * groups.x * $(TOGETHER)u;"
        ## WebGPU.jl notes an error of Julia in the first word of its own memory, which this shader lacks.
        replace(body, "heap[0] = 1u;" => "") * "}"
    ]
    return Shader(join(lines, "\n"), first.(reads), first.(writes), first.(adds), over)
end

# The names of the arrays whose values the function returns, and of those to which it adds.
function written_names(f, over, Arrays, Parameters, world)
    Now = NamedTuple{(fieldnames(Arrays)..., fieldnames(Parameters)...), Tuple{fieldtypes(Arrays)..., fieldtypes(Parameters)...}}
    arguments = [Tuple{Now, ntuple(_ -> Int32, sides)...} for sides in sort(unique(map(ndims, fieldtypes(Arrays))))]
    isnothing(over) || hasfield(Arrays, over) || throw(ArgumentError("The animation has no array `$over`."))
    isnothing(over) || filter!(types -> length(types.parameters) == 1 + ndims(fieldtype(Arrays, over)), arguments)
    fitting = filter(types -> hasmethod(f, types; world), arguments)
    isempty(fitting) && throw(ArgumentError("`$f` needs a method `$f(now, i)`, or `$f(now, x, y)` for the entries of a matrix."))
    returned = device_return_type(typeof(f), first(fitting), world)
    returned <: NamedTuple && isconcretetype(returned) && fieldcount(returned) > 0 ||
        throw(ArgumentError("`$f` has to return new values by the names of their arrays, such as `(; positions = …)`, always with the same types. It returns $returned."))
    for name in fieldnames(returned)
        hasfield(Arrays, name) || throw(ArgumentError("`$f` returns `$name`, but the animation has no such array."))
    end
    is_sum(name) = fieldtype(returned, name) <: Union{Add, Tuple{Add, Vararg{Add}}}
    sums, names = filter(is_sum, fieldnames(returned)), filter(!is_sum, fieldnames(returned))
    isempty(sums) || !isnothing(over) || throw(ArgumentError("`$f` returns an `Add`. Say for each entry of which array it runs, with `Each`."))
    all(name -> all(((_, type),) -> type in (Int32, UInt32), leaves(eltype(fieldtype(Arrays, name)))), sums) ||
        throw(ArgumentError("`$f` can add only to arrays with whole numbers of 32 bits."))
    written = [fieldtype(Arrays, name) for name in names]
    all(array -> ndims(array) == length(first(fitting).parameters) - 1, written) ||
        throw(ArgumentError("`$f` gets the numbers of an entry for another kind of array than those that it returns values for."))
    return names, sums
end

end
