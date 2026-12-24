# # Animations
#
# An animation is a shader that computes arrays of a plot on the graphics card, at each refresh of the screen. One can write it as a function of
# Julia:
#
#     drift(now, i) = …                               a function of Julia
#          │ WebGPU.jl: Julia ──▶ LLVM ──▶ WGSL
#          ▼
#     text of a shader                                a part of the figure's description, beside the plots and arrays
#          │ window, picture or web page
#          ▼
#     positions ──▶ next positions ──▶ …              on the graphics card. Julia does nothing any more
#
# `animate.jl` of the core runs it, and the extension `WgpuMakieWebGPUExt` writes the shaders.

# TODO: These functions are internal. How a user writes and plays such an animation is still to be decided.
#
# `animate!(plot, steps...)` lets the graphics card run `steps`, `rate` times per second, for as long as the figure shows. They compute arrays of
# the plot from what those are at present. The points of this plot move to the right, and come back at the left:
#
#     drift(now, i) = (; positions = Point2f(mod(now.positions[i][1] + now.speed, 1), now.positions[i][2]))
#
#     figure, axis, plot = scatter(rand(Point2f, 1_000_000); markersize = 1)
#     playing = animate!(plot, drift; parameters = (; speed = 0.001))
#     change_parameters!(playing; speed = 0.002)
#     stop!(playing)                                     # the plot shows its arrays in Julia again
#
# Each step is a function of Julia, or a `Shader`. The function computes the next value of one entry of an array. It gets `now`, which has all
# arrays and parameters as they are at present, and the number of the entry, `i`. For the entries of a matrix it gets two numbers, as in
# `step(now, x, y)`. It returns the new values by the names of their arrays. Each step sees what those before it have computed, and a step can come
# more than once: `animate!(plot, fluid, fluid, drift)`.
#
# `now` has the arrays of the plot by their names in Makie, the arrays in `state`, which only the animation uses, and the `parameters`: numbers,
# points and vectors, or tuples of them. On an axis with a scale, the positions are those after the scale: on a `log10` axis, a point at x = 100
# has the position 2. Colors have to be numbers that take their color from a colormap.
#
# A step can also add to entries of arrays with whole numbers, many pieces to the same entry. `Each(:positions, count_particles)` calls
# `count_particles(now, i)` for each entry of `positions`, and the function returns where and what to add, one or a tuple of `Add`s for an array:
#
#     empty_cells(now, x, y) = (; count = Int32(0))
#     count_particles(now, i) = (; count = Add(cell_of(now.positions[i]), Int32(1)))
#
# The first values are those of the arrays. The steps in `start` compute them instead, once and in the same way. Then the values never leave the
# graphics card, and a web page doesn't have to load them. They can run more than once before the first step, so they may not read what they write
# themselves. Julia keeps the first values: `plot.positions` does not change. After a change of the
# number of points, call `animate!` again. The viewer in Rust shows only the first values.
#
# The graphics card has only decimal numbers of 32 bits: `0.5f0` and not `0.5`. A function has to be defined with a name, and can't use variables
# from around it. An index outside of an array gives some other value, and no error.
function animate!(plot::AbstractPlot, steps...; start = (), state = (;), parameters = (;), rate = 60)
    isempty(steps) && throw(ArgumentError("An animation needs at least one step."))
    parameters = map(for_card, NamedTuple(parameters))
    starts = start isa Tuple ? start : (start,)
    arrays = merge(plot_arrays(plot), NamedTuple(state))
    for (name, array) in pairs(arrays)
        array isa AbstractArray || throw(ArgumentError("`$name` in the state is no array. Give a single value as a parameter."))
        has_words(eltype(array)) || throw(ArgumentError("The graphics card can't have an array of $(eltype(array)). `$name` needs entries of numbers with 32 bits."))
    end
    both = intersect(keys(arrays), keys(parameters))
    isempty(both) || throw(ArgumentError("`$(first(both))` is the name of an array and of a parameter."))
    functions = unique((starts..., steps...))
    shaders = Shader[shader(step, arrays, parameters) for step in functions]
    playing = Playing(WeakRef(plot), arrays, parameters, shaders, indexin(collect(starts), functions), indexin(collect(steps), functions), Float64(rate), next_version(), next_version())
    @lock FIGURE_LOCK begin
        ANIMATED[plot] = playing
        notify(plot.attributes.onchange)
    end
    return playing
end

# A step in WGSL, the language for shaders of web browsers. `reads` and `writes` have the names of its arrays, in the order of its buffers, each
# an `array<u32>`. Buffer 0 is a uniform `array<vec4<u32>, n>` with the parameters, one after the other, and then the lengths of the sides of all
# arrays. The shader computes 64 entries together. Beyond 65,536 of them, the number of the entry is `id.x + 65536 * id.y`.
#
# The arrays in `adds` come last, each an `array<atomic<u32>>`. The shader gets them as they are, and not a second buffer. `over` is the array that
# it runs for each entry of, if it writes none.
struct Shader
    text::String
    reads::Vector{Symbol}
    writes::Vector{Symbol}
    adds::Vector{Symbol}
    over::Union{Symbol, Nothing}
end
Shader(text, reads, writes) = Shader(text, reads, writes, Symbol[], nothing)

# A step that adds: see `animate!`. `entry` has the numbers of an entry of an array, and `value` is what to add to it.
struct Each{F}
    over::Symbol
    step::F
end
struct Add{I <: Tuple, T}
    entry::I
    value::T
end
Add(entry::Integer, value) = Add((entry,), value)

# An animation that plays with a plot.
mutable struct Playing
    # The plot. `ANIMATED` holds the animation for as long as its plot exists, so a strong reference from here would keep both forever.
    const plot::WeakRef
    # All arrays, with their first values.
    const arrays::NamedTuple
    parameters::NamedTuple
    const shaders::Vector{Shader}
    # The places in `shaders` of those that run once at the start, and of those of each step.
    const start::Vector{Int}
    const steps::Vector{Int}
    const rate::Float64
    # These change with the animation and with its parameters.
    const version::UInt64
    parameters_version::UInt64
end
const ANIMATED = WeakKeyDict{AbstractPlot, Playing}()
animation_of(plot) = get(ANIMATED, plot, nothing)
next_version() = Threads.atomic_add!(VERSION, UInt64(1))

# The function of Makie that makes such a plot, for example `scatter`.
kind_name(plot) = nameof(Makie.plotfunc(plot))

function Base.show(io::IO, ::MIME"text/plain", playing::Playing)
    plot = playing.plot.value
    println(io, "Animation of a $(isnothing(plot) ? "deleted" : kind_name(plot)) plot, $(playing.rate) times per second")
    for (name, array) in pairs(playing.arrays)
        println(io, "  ", name, ": ", join(size(array), " x "), " ", eltype(array))
    end
    print(io, "  parameters: ", playing.parameters)
    return
end

# Give parameters of an animation other values while it plays. The arrays go on from what they are.
function change_parameters!(playing::Playing; parameters...)
    changed = change(playing.parameters, NamedTuple(parameters))
    @lock FIGURE_LOCK begin
        playing.parameters = changed
        playing.parameters_version = next_version()
        plot = playing.plot.value
        isnothing(plot) || notify(plot.attributes.onchange)
    end
    return playing
end

# The parameters with the other values that are given. The shader is for their types, so these stay.
function change(parameters::NamedTuple, given::NamedTuple)
    given = map(for_card, given)
    for (name, value) in pairs(given)
        old = get(parameters, name, nothing)
        typeof(old) == typeof(value) || throw(ArgumentError(isnothing(old) ? "There is no parameter `$name`." : "`$name` has to be a $(typeof(old))."))
    end
    return merge(parameters, given)
end

# End an animation. The plot shows again what its arrays in Julia have. In a transition, it moves there from where the animation has brought it:
# `play!(() -> stop!(playing), figure)`.
function stop!(playing::Playing)
    @lock FIGURE_LOCK begin
        plot = playing.plot.value
        (isnothing(plot) || animation_of(plot) !== playing) && return
        delete!(ANIMATED, plot)
        notify(plot.attributes.onchange)
    end
    return
end

# ## Values for the graphics card

# A parameter with numbers of 32 bits.
for_card(value::AbstractFloat) = Float32(value)
for_card(value::Integer) = Int32(value)
for_card(value::Union{Float32, Int32, UInt32}) = value
for_card(value::Tuple) = map(for_card, value)
for_card(value::Union{Point{N, <:AbstractFloat}, Vec{N, <:AbstractFloat}}) where {N} = Base.typename(typeof(value)).wrapper{N, Float32}(value)
for_card(value) = has_words(typeof(value)) ? value : throw(ArgumentError("The graphics card can't have a parameter of the type $(typeof(value))."))

# Whether a value consists of numbers with 32 bits.
has_words(::Type{<:Union{Float32, Int32, UInt32}}) = true
has_words(type::DataType) = isbitstype(type) && fieldcount(type) > 0 && all(has_words, fieldtypes(type))
has_words(::Type) = false

# The names that Makie and the description of the figure have for the arrays of a plot.
const ARRAY_NAMES = (positions = "position", color = "color", markersize = "size", linewidth = "width", rotation = "rotation")
function plot_arrays(plot)
    drawn_by_viewer(plot) || throw(ArgumentError("The viewer draws a $(kind_name(plot)) plot as other plots. Animate one of `plot.plots`."))
    scene, attr = Makie.parent_scene(plot), plot.attributes
    @lock FIGURE_LOCK begin
        add_computations!(scene, plot, attr)
        attributes = Dict(plot_attributes(Description(), scene, plot, attr)[2])
        arrays = (name => attributes[given].values for (name, given) in pairs(ARRAY_NAMES) if get(attributes, given, nothing) isa Many{Float32})
        return (; (name => array for (name, array) in arrays if has_words(eltype(array)))...)
    end
end

# How an array of an animation reads in one of its functions. `Slot` is its place among the arrays, and `Place` that of its size among the
# parameters. It has methods only on the graphics card: see `WgpuMakieWebGPUExt`.
struct CardArray{T, N, Slot, Place} <: AbstractArray{T, N} end

# The type of `now` for an animation: that of its arrays, and that of its parameters. The sizes of the arrays follow the parameters.
function card_types(arrays, parameters)
    place, types = count_words(typeof(parameters)), DataType[]
    for (slot, array) in enumerate(arrays)
        push!(types, CardArray{eltype(array), ndims(array), slot, place})
        place += ndims(array)
    end
    return NamedTuple{keys(arrays), Tuple{types...}}, typeof(parameters)
end
count_words(type) = sizeof(type) ÷ 4
words(value) = isempty(value) ? UInt32[] : collect(reinterpret(UInt32, [value]))
parameter_words(playing) = [words(playing.parameters); [UInt32(count) for array in playing.arrays for count in size(array)]]

# Where the parameter `name` begins among the parameters on the graphics card, counted from 0 in numbers of 32 bits. A web page without Julia
# changes one with `figure.set(1, place, value)`, where 1 is the number of the animation in the figure.
parameter_place(playing::Playing, name::Symbol) = parameter_place(playing.parameters, name)
parameter_place(parameters::NamedTuple, name::Symbol) = Int(fieldoffset(typeof(parameters), Base.fieldindex(typeof(parameters), name))) ÷ 4

shader(step::Shader, arrays, parameters) = step
shader(step, arrays, parameters) = Base.invokelatest(compiler().shader, step, card_types(arrays, parameters)...)
# The extension that turns functions into shaders.
function compiler()
    extension = Base.get_extension(@__MODULE__, :WgpuMakieWebGPUExt)
    isnothing(extension) && error("WgpuMakie needs WebGPU.jl to turn a function of Julia into a shader. Add it with `Pkg.add(\"WebGPU\")`, and load it with `using WebGPU`.")
    return extension
end

# ## Description

# In place of the values of an array that the graphics card computes from the start. The viewer gets only their number.
struct NoValues{T} <: AbstractVector{T}
    count::Int
end
Base.size(values::NoValues) = (values.count,)
Base.getindex(::NoValues{T}, ::Int) where {T} = reinterpret(T, ntuple(_ -> 0.0f0, count_words(T)))
has_values(::Many{T, <:NoValues}) where {T} = false

# An array of an animation as the viewer gets it: as decimal numbers, which the shaders read as what they are.
function card_array(playing::Playing, name::Symbol)
    values = playing.arrays[name]
    width = count_words(eltype(values))
    is_computed = name in written_names(playing, playing.start)
    return Many{Float32}(is_computed ? NoValues{eltype(values)}(length(values)) : collect(reinterpret(Vec{width, Float32}, vec(values))), width, playing.version)
end
written_names(playing, places) = Set{Symbol}(name for place in places for name in playing.shaders[place].writes)

# The attributes of a plot with an animation. The arrays that a function writes belong to the animation, so the viewer gets them once and not
# again when Makie computes them anew, for example after a zoom.
function animated(playing::Playing, attributes)
    written = Dict(ARRAY_NAMES[name] => name for name in written_names(playing, [playing.start; playing.steps]) if haskey(ARRAY_NAMES, name))
    return AttributeList([name => haskey(written, name) ? card_array(playing, written[name]) : value for (name, value) in attributes])
end
# Whether the points of a plot can leave the plane in which they start.
leaves_plane(playing::Playing) = :positions in written_names(playing, [playing.start; playing.steps]) && count_words(eltype(playing.arrays.positions)) > 2

# The key of an array of the animation among those of the description. An array of the plot is there already.
array_key(id, name) = (id, haskey(ARRAY_NAMES, name) ? ARRAY_NAMES[name] : "state $name")

# Whether the viewer has no other animation of the plot than this one.
is_current(description::Description, playing, id) =
    !haskey(description.animations, id) || !isnothing(playing) && description.animations[id][2] == playing.version

# Remove an animation and the arrays that only it uses.
function remove_animation!(description::Description, id)
    remove_part!(description, "remove_animation", :animation, UInt32(first(pop!(description.animations, id))))
    for ((other, name), (number, _)) in collect(description.arrays)
        other == id && startswith(name, "state ") || continue
        delete!(description.arrays, (other, name))
        remove_part!(description, "remove_array", :array, number)
    end
    return
end

# Put an animation, or only its parameters. The core says in `animate.jl` what the messages mean.
function put_animation!(description::Description, playing::Playing, id)
    batch = description.batch
    is_new = !haskey(description.animations, id)
    number, _, parameters_version = is_new ? (UInt64(new_number!(description, :animation)), playing.version, UInt64(0)) : description.animations[id]
    description.animations[id] = (number, playing.version, playing.parameters_version)
    if !is_new
        parameters_version == playing.parameters_version && return
        message = open_message!(batch, "put_parameters")
        field!(batch, "number", UInt32(number))
        list_field!(batch, "parameters", parameter_words(playing))
        close!(batch, message)
        return
    end
    names = keys(playing.arrays)
    foreach(name -> haskey(ARRAY_NAMES, name) || put_array!(description, array_key(id, name), card_array(playing, name)), names)
    bits(used) = reduce(|, (UInt32(1) << (findfirst(==(name), names) - 1) for name in used); init = UInt32(0))
    message = open_message!(batch, "put_animation")
    field!(batch, "number", UInt32(number))
    field!(batch, "rate", playing.rate)
    list_field!(batch, "parameters", parameter_words(playing))
    list_field!(batch, "arrays", [first(description.arrays[array_key(id, name)]) for name in names])
    name!(batch, "programs")
    list!(batch, length(playing.shaders))
    for shader in playing.shaders
        map = open!(batch)
        field!(batch, "reads", bits(shader.reads))
        field!(batch, "writes", bits(shader.writes))
        field!(batch, "adds", bits(shader.adds))
        field!(batch, "over", isnothing(shader.over) ? UInt32(0) : UInt32(findfirst(==(shader.over), names)))
        field!(batch, "text", shader.text)
        close!(batch, map)
    end
    list_field!(batch, "start", UInt32.(playing.start))
    list_field!(batch, "steps", UInt32.(playing.steps))
    close!(batch, message)
    return
end
function list_field!(batch::Batch, name, values)
    name!(batch, name)
    list!(batch, length(values))
    foreach(value -> value!(batch, value), values)
    return
end
