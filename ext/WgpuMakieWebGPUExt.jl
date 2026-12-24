# Turn a function of an animation or of a transition into a shader: see `animations.jl` and `transitions.jl` in WgpuMakie. The compiler of WebGPU.jl
# translates the function from Julia to WGSL, the language of shaders. This file only says how the function gets its
# arrays and parameters, and where its result goes:
#
#     drift(now, i)                          in the shader
#     now.positions[i]                       now1[2 * i - 2], now1[2 * i - 1]
#     now.speed                              parameters[0].x
#     returns (; positions = …)              next1[2 * i - 2] = …
module WgpuMakieWebGPUExt

using WgpuMakie: WgpuMakie, Add, CardArray, Each, Shader, StateArray, StepShader, count_words
using WgpuMakie.Makie: Mat4f, Vec2f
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
    body, others = translate(typeof(compute), Tuple{Type{F}, Type{Arrays}, Type{Parameters}, Val{isnothing(over) ? first(names) : over}}, world)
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
        body * "}"
    ]
    return Shader(join(lines, "\n"), first.(reads), first.(writes), first.(adds), over)
end

# The body of a function in WGSL, and the lines that belong before it.
function translate(F, Arguments, world)
    source = GPUCompiler.methodinstance(F, Arguments, world)
    return GPUCompiler.JuliaContext() do _
        unit = Unit{WGSL}()
        body, _ = emit_body(unit, compile_llvm(source, world)[2])
        ## WebGPU.jl notes an error of Julia in the first word of its own memory, which these shaders lack.
        (replace(body, "heap[0] = 1u;" => ""), [unit.structdecls; helpercode(unit)])
    end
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

# ## Steps between two figures
#
#     bend(now, i)                           in the shader
#     now.first.positions[i]                 first1(i - 1).xyz, and as another number of points has its value there
#     now.moment                             parameters[8].x
#     returns (; positions = …)              result1 = …

@intrinsic state_word(state::UInt32, slot::UInt32, place::UInt32, part::UInt32)::UInt32 "memory(none) speculatable"
@intrinsic result_word(slot::UInt32, part::UInt32, value::UInt32)::Nothing "memory(inaccessiblemem: write)"
const STATES = ("first", "second")
state_name(inst) = STATES[convert(Int, operands(inst)[1])] * string(convert(Int, operands(inst)[2]))
Compiler.intrinsic!(E::Emitter{WGSL}, inst, ::Val{:state_word}, a) = def!(E, inst, "bitcast<u32>($(state_name(inst))_at($(a[3]))[$(a[4])])")
Compiler.intrinsic!(E::Emitter{WGSL}, inst, ::Val{:result_word}, a) = line!(E, "result$(slot(inst))[$(a[2])] = bitcast<f32>($(a[3]));")

# Where the moment, the number of points, the sizes of the arrays and the parameters begin in the uniform, in words, as `between.jl` of the core says.
const MOMENT_WORD, COUNT_WORD, SIZES_WORD, STEP_WORDS = 32, 33, 34, 54
Base.size(::StateArray) = (parameter_word(UInt32(COUNT_WORD)) % Int32,)
@generated function Base.getindex(::StateArray{T, State, Slot}, i::Integer) where {T, State, Slot}
    word(offset, P) = :(reinterpret($P, state_word($(UInt32(State)), $(UInt32(Slot)), place, $(UInt32(offset ÷ 4)))))
    return :(place = i % UInt32 - 0x00000001; $(construct(T, 0, word)))
end

# What the function gets as `now`: `Types` has the names and the types of the arrays.
@generated function between(::Type{Types}, ::Type{Parameters}) where {Types, Parameters}
    names = fieldnames(Types)
    word(first) = (offset, P) -> :(reinterpret($P, parameter_word($(UInt32(first + offset ÷ 4)))))
    state(number) = :(NamedTuple{$((names..., :camera))}(($((StateArray{type, number, slot}() for (slot, type) in enumerate(fieldtypes(Types)))...),
        $(construct(Mat4f, 0, word(16 * (number - 1)))))))
    return :(merge((; first = $(state(1)), second = $(state(2)), moment = $(word(MOMENT_WORD)(0, Float32))), $(construct(Parameters, 0, word(STEP_WORDS)))))
end
function compute_step(::Type{F}, ::Type{Types}, ::Type{Parameters}) where {F, Types, Parameters}
    now, i = between(Types, Parameters), Int32(1) + piece_number() % Int32
    set_results!(Types, with_corner(now, i, F.instance(now, i)))
    return
end
# A marker has its lower left corner at `corner` from its point, which grows with its size.
with_corner(now, i, values) = values
function with_corner(now, i, values::NamedTuple{Names}) where {Names}
    :markersize in Names || return values
    size, corner = now.second.markersize[i], now.second.corner[i]
    share(k) = size[k] == 0 ? 0.0f0 : corner[k] / size[k]
    new = convert(Vec2f, values.markersize)
    return (; values..., corner = Vec2f(new[1] * share(1), new[2] * share(2)))
end
@generated function set_results!(::Type{Types}, values::NamedTuple{Names}) where {Types, Names}
    writes = Expr[]
    for name in Names
        type, number = fieldtype(Types, name), UInt32(Base.fieldindex(Types, name))
        push!(writes, :(value = convert($type, values.$name)))
        append!(writes, [:(result_word($number, $(UInt32(offset ÷ 4)), reinterpret(UInt32, $part))) for (offset, _, part) in fieldpaths(type, :value)])
    end
    return :($(writes...); nothing)
end

"""
    step_shader(f, Types, Parameters, colors) -> StepShader

The shader of a function between two figures: see `change_by!`. `Types` is the type of a named tuple with a value of each array, and `colors` the
names of the arrays with colors of 4 bytes.
"""
function step_shader(@nospecialize(f), Types, Parameters, colors)
    F, world = typeof(f), Base.get_world_counter()
    Base.issingletontype(F) || throw(ArgumentError("`$f` uses variables from around it. Give them to it as parameters."))
    hasmethod(f, Tuple{Any, Int32}; world) || throw(ArgumentError("`$f` needs a method `$f(now, i)`."))
    names = fieldnames(Types)
    returned = device_return_type(F, Tuple{device_return_type(typeof(between), Tuple{Type{Types}, Type{Parameters}}, world), Int32}, world)
    returned <: NamedTuple && isconcretetype(returned) && fieldcount(returned) > 0 ||
        throw(ArgumentError("`$f` has to return new values by the names of their arrays, such as `(; positions = …)`, always with the same types. It returns $returned."))
    results, known = fieldnames(returned), filter(!=(:corner), names)
    for name in results
        name in known || throw(ArgumentError("`$f` returns `$name`, but it can give this plot only $(join(known, ", ", " and "))."))
    end
    :markersize in results && (results = (results..., :corner))
    body, others = translate(typeof(compute_step), Tuple{Type{F}, Type{Types}, Type{Parameters}}, world)
    reads = [filter(slot -> contains(body, "$state$(slot)_at("), eachindex(names)) for state in STATES]
    writes = filter(slot -> names[slot] in results, eachindex(names))
    used = sum(length, reads) + length(writes)
    used <= MOST_ARRAYS || throw(ArgumentError("`$f` uses $used arrays, counting those of the first figure, of the second one, and the new ones. Browsers allow $MOST_ARRAYS."))
    binding = 0
    lines = [others; "@group(0) @binding(0) var<uniform> parameters: array<vec4<u32>, $(cld(STEP_WORDS + count_words(Parameters), 4))>;"
        "var<private> piece: u32;"; STEP_START]
    for (state, slots) in zip(STATES, reads), slot in slots
        push!(lines, "@group(0) @binding($(binding += 1)) var<storage, read> $state$slot: array<u32>;")
        push!(lines, read_state(state, slot, SIZES_WORD + 4 * (slot - 1) + (state == "first" ? 0 : 2), names[slot] in colors))
    end
    for slot in writes
        push!(lines, "@group(0) @binding($(binding += 1)) var<storage, read_write> next$slot: array<u32>;", "var<private> result$slot: vec4f;")
    end
    stores = map(writes) do slot
        names[slot] in colors && return "  next$slot[piece] = pack4x8unorm(result$slot);"
        width = count_words(fieldtype(Types, slot))
        join(("  next$slot[$(width)u * piece + $(k)u] = bitcast<u32>(result$slot[$k]);" for k in 0:(width - 1)), "\n")
    end
    append!(lines, ["fn step() {"; body * "}"
        "@compute @workgroup_size($TOGETHER) fn main(@builtin(global_invocation_id) id: vec3<u32>, @builtin(num_workgroups) groups: vec3<u32>) {"
        "  piece = id.x + id.y * groups.x * $(TOGETHER)u;"
        "  if (piece >= word($COUNT_WORD)) { return; }"
        "  step();"; stores; "}"])
    return StepShader(join(lines, "\n"), reads..., writes)
end

# An array with another number of values than the result has gives the value that lies as far along it, as in `mix.wgsl`.
const STEP_START = """
fn word(place: u32) -> u32 { return parameters[place >> 2u][place & 3u]; }
fn along(i: u32, count: u32) -> f32 { return f32(i) * f32(count - 1u) / f32(word($COUNT_WORD) - 1u); }"""
function read_state(state, slot, sizes, is_color)
    name = "$state$slot"
    value = is_color ? "return unpack4x8unorm($name[i]);" : """
        let width = word($(sizes + 1));
          var value = vec4f(bitcast<f32>($name[width * i]), 0, 0, 0);
          if (width > 1u) { value.y = bitcast<f32>($name[width * i + 1u]); }
          if (width > 2u) { value.z = bitcast<f32>($name[width * i + 2u]); }
          if (width > 3u) { value.w = bitcast<f32>($name[width * i + 3u]); }
          return value;"""
    return """
        fn $(name)_value(i: u32) -> vec4f {
          $value
        }
        fn $(name)_at(i: u32) -> vec4f {
          let count = word($sizes);
          if (count == word($COUNT_WORD)) { return $(name)_value(i); }
          let at = along(i, count);
          let low = min(u32(at), count - 1u);
          let share = at - f32(low);
          let value = $(name)_value(low);
          if (share <= 0) { return value; }
          return mix(value, $(name)_value(min(low + 1u, count - 1u)), share);
        }"""
end

end
