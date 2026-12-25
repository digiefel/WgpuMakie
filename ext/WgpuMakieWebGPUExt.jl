# Turn a function of an animation or of a transition into a shader: see `shaders.jl` in WgpuMakie. The compiler of WebGPU.jl
# translates the function from Julia to WGSL, the language of shaders. This file only says how the function gets its
# arrays and parameters, and where its result goes:
#
#     drift(now, i)                          in the shader
#     now.positions[i]                       now1[2 * i - 2], now1[2 * i - 1]
#     now.speed                              parameters[0].x
#     returns (; positions = …)              next1[2 * i - 2] = …
module WgpuMakieWebGPUExt

using WgpuMakie: WgpuMakie, Add, CardArray, Each, Program, count_words, @compile_workload
using WgpuMakie.Makie: Makie, Mat4f, Point, Point2f, Point3f, Point4f, Vec, Vec2f, Vec3f, Vec4f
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

# ## What has been translated
#
# A figure can have many plots with the same function, and `play!` looks at them before and after the change. So each shader is translated once, until
# Julia gets a new method, which can change what a function does.

const TRANSLATED, TRANSLATED_IN = Dict{Any, Any}(), Ref(UInt(0))
function once(translate, key)
    return @lock WgpuMakie.FIGURE_LOCK begin
        world = Base.get_world_counter()
        world == TRANSLATED_IN[] || empty!(TRANSLATED)
        TRANSLATED_IN[] = world
        get!(translate, TRANSLATED, key)
    end
end

check_function(f) = Base.issingletontype(typeof(f)) || throw(ArgumentError("`$f` uses variables from around it. Give them to it as `parameters`."))

# The type of what a function returns. If it can't be known because the function uses an array that the plot lacks, the error names the array.
function returned_type(f, Arguments, world)
    returned = device_return_type(typeof(f), Arguments, world)
    returned === Union{} || return returned
    for code in code_lowered(f, Arguments), line in code.code
        line isa Expr && line.head === :call && length(line.args) == 3 || continue
        called, value, name = line.args
        called isa GlobalRef && called.name === :getproperty && value isa Core.SlotNumber && name isa QuoteNode || continue
        value.id - 1 in 1:length(Arguments.parameters) || continue
        type = fieldtype(Arguments, value.id - 1)
        type <: NamedTuple && !hasfield(type, name.value) &&
            throw(ArgumentError("`$f` uses `$(name.value)`, which this plot lacks. It has $(join(fieldnames(type), ", ", " and "))."))
    end
    throw(ArgumentError("`$f` always fails. It gets the arguments $(join(Arguments.parameters, ", "))."))
end
# The same for a function that computes arrays. `known` are the names of those that it can return.
function returned_arrays(f, Arguments, known, world)
    returned = returned_type(f, Arguments, world)
    returned <: NamedTuple && isconcretetype(returned) && fieldcount(returned) > 0 ||
        throw(ArgumentError("`$f` has to return new values by the names of their arrays, such as `(; positions = …)`, always with the same types. It returns $returned."))
    for name in fieldnames(returned)
        name in known || throw(ArgumentError("`$f` returns `$name`, but it can give this plot only $(join(known, ", ", " and "))."))
    end
    return returned
end

# How many pieces the graphics card computes together, as `TOGETHER_PIECES` in `animate.jl` of the core says.
const TOGETHER = 64
# How many arrays a shader can use on every graphics card, as WebGPU guarantees.
const MOST_ARRAYS = 8

# Write the shader that computes arrays with a function `compute`, which calls `f` for one piece. `words` is the length of its uniform, `slots` are the
# places of the arrays that it can read, and `writes` and `adds` those that it computes. Returns the text and the slots that it reads.
function compute_shader(f, compute, Arguments, words, slots, writes, adds, world)
    body, others = translate(compute, Arguments, world)
    ## The core gives the shader the arrays of each kind in the order of their places.
    reads = filter(slot -> contains(body, "now$slot["), slots)
    arrays = [["read> now$slot: array<u32>" for slot in reads]; ["read_write> next$slot: array<u32>" for slot in sort(writes)]; ["read_write> sum$slot: array<atomic<u32>>" for slot in sort(adds)]]
    length(arrays) <= MOST_ARRAYS || throw(ArgumentError("`$f` uses $(length(arrays)) arrays, and browsers allow $MOST_ARRAYS. The new values of an array count as another one."))
    lines = [
        others
        ## A uniform buffer has at least one row of 4 words.
        "@group(0) @binding(0) var<uniform> parameters: array<vec4<u32>, $(max(cld(words, 4), 1))>;"
        ["@group(0) @binding($binding) var<storage, $array;" for (binding, array) in enumerate(arrays)]
        "@compute @workgroup_size($TOGETHER)"
        "fn main(@builtin(global_invocation_id) id: vec3<u32>, @builtin(num_workgroups) groups: vec3<u32>) {"
        "  let piece = id.x + id.y * groups.x * $(TOGETHER)u;"
        body * "}"
    ]
    return join(lines, "\n"), reads
end

# The body of a function in WGSL, and the lines that belong before it.
function translate(compute, Arguments, world)
    source = GPUCompiler.methodinstance(typeof(compute), Arguments, world)
    return GPUCompiler.JuliaContext() do _
        unit = Unit{WGSL}()
        body, _ = emit_body(unit, compile_llvm(source, world)[2])
        ## WebGPU.jl notes an error of Julia in the first word of its own memory, which these shaders lack.
        (replace(body, "heap[0] = 1u;" => ""), [unit.structdecls; helpercode(unit)])
    end
end

# ## Animations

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

"""
    program(f, Arrays, Parameters) -> Program

The shader of a function for `now` with these types of its arrays and parameters: see `card_types`.
"""
program(f, Arrays, Parameters) = once(() -> make_program(f, Arrays, Parameters), (:program, f, Arrays, Parameters))
make_program(each::Each, Arrays, Parameters) = make_program(each.step, Arrays, Parameters, each.over)
function make_program(@nospecialize(f), Arrays, Parameters, over = nothing)
    world = Base.get_world_counter()
    check_function(f)
    names, sums = written_names(f, over, Arrays, Parameters, world)
    slots(names) = Int[Base.fieldindex(Arrays, name) for name in names]
    words = count_words(Parameters) + sum(ndims, fieldtypes(Arrays); init = 0)
    Arguments = Tuple{Type{typeof(f)}, Type{Arrays}, Type{Parameters}, Val{something(over, first(names, 1)...)}}
    text, reads = compute_shader(f, compute, Arguments, words, 1:fieldcount(Arrays), slots(names), slots(sums), world)
    return Program(text, [fieldname(Arrays, slot) for slot in reads], collect(names), collect(sums), over)
end

# The names of the arrays whose values the function returns, and of those to which it adds.
function written_names(f, over, Arrays, Parameters, world)
    Now = NamedTuple{(fieldnames(Arrays)..., fieldnames(Parameters)...), Tuple{fieldtypes(Arrays)..., fieldtypes(Parameters)...}}
    arguments = [Tuple{Now, ntuple(_ -> Int32, sides)...} for sides in sort(unique(map(ndims, fieldtypes(Arrays))))]
    isnothing(over) || hasfield(Arrays, over) || throw(ArgumentError("The animation has no array `$over`."))
    isnothing(over) || filter!(types -> length(types.parameters) == 1 + ndims(fieldtype(Arrays, over)), arguments)
    fitting = filter(types -> hasmethod(f, types; world), arguments)
    isempty(fitting) && throw(ArgumentError("`$f` needs a method `$f(now, i)`, or `$f(now, x, y)` for the entries of a matrix."))
    returned = returned_arrays(f, first(fitting), fieldnames(Arrays), world)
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
# The arrays of the first figure come first, and then those of the second one:
#
#     bend(before, after, moment, i)         in the shader, for a plot with 4 arrays
#     before.presence[i]                     now2[…]
#     after.presence[i]                      now6[…]
#     moment                                 parameters[8].x
#     returns (; positions = …)              next1[…] = …

# Where the moment, the number of points, the sizes of the arrays and the parameters begin in the uniform, in words, as `between.jl` of the core says.
const MOMENT_WORD, COUNT_WORD, SIZES_WORD, STEP_WORDS = 32, 33, 34, 58

# An array of one of the two figures. `Stored` is the type of its values on the graphics card, where a `UInt32` is a color of 4 bytes, and `T` that for
# the function. The uniform has the number of its values and how many words each has, from `Place` on.
struct StateArray{T, Stored, Slot, Place} <: AbstractVector{T} end
seen(Stored) = Stored === UInt32 ? Vec4f : Stored
function StateArray(Types, name, state)
    slot, Stored = Base.fieldindex(Types, name), fieldtype(Types, name)
    return StateArray{seen(Stored), Stored, slot + (state - 1) * fieldcount(Types), SIZES_WORD + 4 * (slot - 1) + 2 * (state - 1)}()
end
Base.size(::StateArray) = (parameter_word(UInt32(COUNT_WORD)) % Int32,)
# If the array has another number of values than the result, this gives the value that lies as far along it, as in `mix.wgsl`.
@inline function Base.getindex(array::StateArray{T, Stored, Slot, Place}, i::Integer) where {T, Stored, Slot, Place}
    place, count, points = i % UInt32 - 0x00000001, parameter_word(UInt32(Place)), parameter_word(UInt32(COUNT_WORD))
    low, share = place, 0.0f0
    if count != points
        at = Float32(place) * Float32(count - 0x00000001) / Float32(points - 0x00000001)
        low = min(unsafe_trunc(UInt32, at), count - 0x00000001)
        share = at - Float32(low)
    end
    value = stored(array, low)
    return share > 0 ? (1 - share) * value + share * stored(array, min(low + 0x00000001, count - 0x00000001)) : value
end
# A value with fewer numbers than its type has zeros for the others, as points on a plane do.
@generated function stored(::StateArray{T, Stored, Slot, Place}, place::UInt32) where {T, Stored, Slot, Place}
    Stored === UInt32 && return :(unpack(now_word($(UInt32(Slot)), place)))
    word(offset, P) = :(reinterpret($P, $(UInt32(offset ÷ 4)) < width ? now_word($(UInt32(Slot)), width * place + $(UInt32(offset ÷ 4))) : 0x00000000))
    return :(width = parameter_word($(UInt32(Place + 1))); $(construct(T, 0, word)))
end
@inline unpack(color::UInt32) = Vec4f(ntuple(k -> Float32((color >> (8k - 8)) & 0x000000ff) / 255, Val(4)))
@inline pack(color) = reduce(|, ntuple(k -> unsafe_trunc(UInt32, 255 * clamp(Float32(color[k]), 0.0f0, 1.0f0) + 0.5f0) << (8k - 8), Val(4)))

# The points as places in the picture.
struct Places{A, C}
    points::A
    camera::C
end
Base.length(places::Places) = length(places.points)
Base.size(places::Places) = size(places.points)
# What is behind the camera gets a place outside of the picture.
@inline function Base.getindex(places::Places, i::Integer)
    point = places.points[i]
    x, y, z, w = places.camera * Point4f(point[1], point[2], point[3], 1)
    return w > 0 ? Point3f(x / w, y / w, z / w) : Point3f(3, 3, 0)
end

# What the function gets for each figure: `Types` has the names and the types of the arrays. `corner` is only for the shader.
@generated function state(::Type{Types}, ::Type{Parameters}, ::Val{Number}) where {Types, Parameters, Number}
    word(first) = (offset, P) -> :(reinterpret($P, parameter_word($(UInt32(first + offset ÷ 4)))))
    names = filter(!=(:corner), fieldnames(Types))
    arrays = [StateArray(Types, name, Number) for name in names]
    return quote
        camera = $(construct(Mat4f, 0, word(16 * (Number - 1))))
        arrays = NamedTuple{$names}(($(arrays...),))
        merge(arrays, (; positions = Places(arrays.positions, camera), data_positions = arrays.positions, camera), $(construct(Parameters, 0, word(STEP_WORDS))))
    end
end
function compute_step(::Type{F}, ::Type{Types}, ::Type{Parameters}) where {F, Types, Parameters}
    piece = piece_number()
    piece < parameter_word(UInt32(COUNT_WORD)) || return
    i = Int32(1) + piece % Int32
    values = F.instance(state(Types, Parameters, Val(1)), state(Types, Parameters, Val(2)), reinterpret(Float32, parameter_word(UInt32(MOMENT_WORD))), i)
    set_results!(Types, piece, with_corner(Types, i, values))
    return
end
# A marker has its lower left corner at `corner` from its point, which grows with its size.
with_corner(Types, i, values) = values
@inline function with_corner(::Type{Types}, i, values::NamedTuple{Names}) where {Types, Names}
    :markersize in Names || return values
    size, corner = StateArray(Types, :markersize, 2)[i], StateArray(Types, :corner, 2)[i]
    share(k) = size[k] == 0 ? 0.0f0 : corner[k] / size[k]
    new = convert(Vec2f, values.markersize)
    return (; values..., corner = Vec2f(new[1] * share(1), new[2] * share(2)))
end
@generated function set_results!(::Type{Types}, piece, values::NamedTuple{Names}) where {Types, Names}
    writes = map(Names) do name
        Stored = fieldtype(Types, name)
        value = Stored === UInt32 ? :(pack(values.$name)) : :(convert($Stored, values.$name))
        :(set_entry!($(CardArray{Stored, 1, Base.fieldindex(Types, name), 0}()), piece, $value))
    end
    return :($(writes...); nothing)
end

"""
    step_program(f, Types, Parameters) -> (; text, first, second, writes)

The shader of a function between two figures, see `Transition`, with the numbers of the arrays that it reads in each figure and that it computes. `Types`
is the type of a named tuple with a value of each array as the graphics card has it.
"""
step_program(f, Types, Parameters) = once(() -> make_step_program(f, Types, Parameters), (:step, f, Types, Parameters))
function make_step_program(@nospecialize(f), Types, Parameters)
    world = Base.get_world_counter()
    check_function(f)
    hasmethod(f, Tuple{Any, Any, Float32, Int32}; world) || throw(ArgumentError("`$f` needs a method `$f(before, after, moment, i)`."))
    States = [device_return_type(typeof(state), Tuple{Type{Types}, Type{Parameters}, Val{number}}, world) for number in 1:2]
    results = fieldnames(returned_arrays(f, Tuple{States..., Float32, Int32}, filter(!=(:corner), fieldnames(Types)), world))
    writes = Int[Base.fieldindex(Types, name) for name in results]
    :markersize in results && push!(writes, Base.fieldindex(Types, :corner))
    count = fieldcount(Types)
    text, reads = compute_shader(f, compute_step, Tuple{Type{typeof(f)}, Type{Types}, Type{Parameters}}, STEP_WORDS + count_words(Parameters), 1:(2count), writes, Int[], world)
    return (; text, first = filter(<=(count), reads), second = filter(>(count), reads) .- count, writes)
end

# ## Colors of pixels
#
#     glow(now, i), flash(now, moment, i)    in the shader of the plot
#     now.color                              the argument `color` of `painted`
#     now.time, moment                       parameters[0].x
#     returns a color                        painted_color = …

@intrinsic pixel_number(place::UInt32)::Float32 "memory(none) speculatable"
@intrinsic give_color(red::Float32, green::Float32, blue::Float32, opacity::Float32)::Nothing "memory(inaccessiblemem: write)"
const PIXEL_NUMBERS = ("color.x", "color.y", "color.z", "color.w", "place.x", "place.y", "within.x", "within.y")
Compiler.intrinsic!(E::Emitter{WGSL}, inst, ::Val{:pixel_number}, a) = def!(E, inst, PIXEL_NUMBERS[slot(inst)])
Compiler.intrinsic!(E::Emitter{WGSL}, inst, ::Val{:give_color}, a) = line!(E, "painted_color = vec4f($(join(a, ", ")));")

# What the function gets as `now`. Only in an animation, it has the `time`.
@generated function pixel(::Val{Time}, ::Val{HasWithin}, ::Type{Parameters}) where {Time, HasWithin, Parameters}
    number(k) = :(pixel_number($(UInt32(k))))
    word(offset, P) = :(reinterpret($P, parameter_word($(UInt32(1 + offset ÷ 4)))))
    fields = Any[:color => :(Vec4f($(number(1)), $(number(2)), $(number(3)), $(number(4)))), :place => :(Vec2f($(number(5)), $(number(6))))]
    HasWithin && push!(fields, :within => :(Vec2f($(number(7)), $(number(8)))))
    Time === :time && push!(fields, :time => :(painter_time()))
    now = :(NamedTuple{$(Tuple(first.(fields)))}(($(last.(fields)...),)))
    return :(merge($now, $(construct(Parameters, 0, word))))
end
@inline painter_time() = reinterpret(Float32, parameter_word(0x00000000))
@inline paint(f, now, ::Val{:time}, i) = f(now, i)
@inline paint(f, now, ::Val{:moment}, i) = f(now, painter_time(), i)
function paint_pixel(::Type{F}, time::Val, has_within::Val, ::Type{Parameters}) where {F, Parameters}
    color = paint(F.instance, pixel(time, has_within, Parameters), time, Int32(1) + piece_number() % Int32)
    give_color(Float32(color[1]), Float32(color[2]), Float32(color[3]), Float32(color[4]))
    return
end

"""
    pixel_shader(f, Time, has_within, Parameters) -> String

The part of a plot's shader that gives each pixel the color that `f` returns: see `paint.jl` of the core, which writes the start of the first line. `Time`
is `:time` in an animation and `:moment` in a transition, and `has_within` says whether `f` gets the place within a marker or line.
"""
pixel_shader(@nospecialize(f), Time, has_within, Parameters) = once(() -> make_pixel_shader(f, Time, has_within, Parameters), (:pixels, f, Time, has_within, Parameters))
function make_pixel_shader(@nospecialize(f), Time, has_within, Parameters)
    world = Base.get_world_counter()
    check_function(f)
    rest, arguments = Time === :time ? ((Int32,), "now, i") : ((Float32, Int32), "now, moment, i")
    hasmethod(f, Tuple{Any, rest...}; world) || throw(ArgumentError("`$f` needs a method `$f($arguments)`."))
    Now = device_return_type(typeof(pixel), Tuple{Val{Time}, Val{has_within}, Type{Parameters}}, world)
    returned = returned_type(f, Tuple{Now, rest...}, world)
    returned <: Union{Vec{4}, Point{4}, NTuple{4, Any}} && isconcretetype(returned) ||
        throw(ArgumentError("`$f` has to return a color as `Vec4f(red, green, blue, opacity)`. It returns $returned."))
    body, others = translate(paint_pixel, Tuple{Type{typeof(f)}, Val{Time}, Val{has_within}, Type{Parameters}}, world)
    return join(["parameters: array<vec4<u32>, $(cld(1 + count_words(Parameters), 4))>;"; others
        "var<private> painted_color: vec4f;"
        "fn paint_pixel(color: vec4f, place: vec2f, within: vec2f, piece: u32) {"; body * "}"
        "fn painted(color: vec4f, place: vec2f, within: vec2f, piece: u32) -> vec4f {"
        "  paint_pixel(color, place, within, piece);"
        "  return painted_color;"; "}\n"], "\n")
end

# ## Precompilation

# The compiler itself is most of the time that the first function takes, so compile it with the package.
shift(now, i) = (; positions = now.positions[i] + Point2f(now.speed * sin(now.positions[i][1]), 0))
lift(before, after, moment, i) = (; positions = (1 - moment) * before.positions[i] + moment * after.positions[i] + Vec3f(0, sinpi(moment), 0))
shine(now, i) = Vec4f(now.color[1], now.color[2] * sin(now.time), now.color[3], now.color[4])
@compile_workload begin
    figure, _, plot = Makie.scatter([Point2f(0), Point2f(1)]; color = [0.0f0, 1.0f0])
    close(WgpuMakie.play!(figure, WgpuMakie.Animation(elements = shift, pixels = shine, parameters = (; speed = 1))))
    WgpuMakie.set_transitions!(figure, WgpuMakie.Shader(plot => WgpuMakie.Transition(elements = lift)))
    WgpuMakie.clear_transitions!(figure)
    empty!(TRANSLATED)
end

end
