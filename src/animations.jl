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

# A step in WGSL, the language for shaders of web browsers. `reads` and `writes` have the names of its arrays, in the order of its buffers, each
# an `array<u32>`. Buffer 0 is a uniform `array<vec4<u32>, n>` with the parameters, one after the other, and then the lengths of the sides of all
# arrays. The shader computes 64 entries together. Beyond 65,536 of them, the number of the entry is `id.x + 65536 * id.y`.
#
# The arrays in `adds` come last, each an `array<atomic<u32>>`. The shader gets them as they are, and not a second buffer. `over` is the array that
# it runs for each entry of, if it writes none.
struct Program
    text::String
    reads::Vector{Symbol}
    writes::Vector{Symbol}
    adds::Vector{Symbol}
    over::Union{Symbol, Nothing}
end
Program(text, reads, writes) = Program(text, reads, writes, Symbol[], nothing)

# A step that adds: see [`Animation`](@ref). `entry` has the numbers of an entry of an array, and `value` is what to add to it.
struct Each{F}
    over::Symbol
    step::F
end
struct Add{I <: Tuple, T}
    entry::I
    value::T
end
Add(entry::Integer, value) = Add((entry,), value)

# What the graphics card computes for a plot.
struct Playing
    # All arrays, with their first values.
    arrays::NamedTuple
    parameters::Parameters
    programs::Vector{Program}
    # The places in `programs` of those that run once at the start, and of those of each step.
    start::Vector{Int}
    steps::Vector{Int}
    rate::Float64
    # It changes with the animation.
    version::UInt64
end
# The functions of an `Animation` that run on one plot. Each is a function of Julia or a `Program`.
function Playing(plot::AbstractPlot, animation::Animation, parameters::Parameters)
    arrays = merge(plot_arrays(plot), animation.state)
    for (name, array) in pairs(arrays)
        array isa AbstractArray || throw(ArgumentError("`$name` in the state is no array. Give a single value as a parameter."))
        has_words(eltype(array)) || throw(ArgumentError("The graphics card can't have an array of $(eltype(array)). `$name` needs entries of numbers with 32 bits."))
    end
    both = intersect(keys(arrays), keys(parameters.values))
    isempty(both) || throw(ArgumentError("`$(first(both))` is the name of an array and of a parameter."))
    functions = unique((animation.start..., animation.elements...))
    programs = Program[program(step, arrays, parameters.values) for step in functions]
    places(steps) = indexin(collect(Any, steps), functions)
    return Playing(arrays, parameters, programs, places(animation.start), places(animation.elements), animation.rate, next_version())
end

# What an animation does with a plot: compute its arrays, and paint its pixels.
struct PlotAnimation
    playing::Union{Playing, Nothing}
    painter::Union{Painter, Nothing}
end
function PlotAnimation(plot::AbstractPlot, animation::Animation)
    parameters = Parameters(plot, animation.parameters)
    playing = isempty(animation.elements) ? nothing : Playing(plot, animation, parameters)
    painter = isnothing(animation.pixels) ? nothing : Painter(plot, animation.pixels, :time, parameters)
    return PlotAnimation(playing, painter)
end
# The animation of each plot, for as long as the plot exists. So it may not refer to the plot, which would keep both forever.
const ANIMATED = WeakKeyDict{AbstractPlot, PlotAnimation}()
animation_of(plot) = get(ANIMATED, plot, nothing)
next_version() = Threads.atomic_add!(VERSION, UInt64(1))

# The function of Makie that makes such a plot, for example `scatter`.
kind_name(plot) = nameof(Makie.plotfunc(plot))

"""
    RunningAnimation

What [`play!`](@ref) returns for an animation. `close(animation)` ends it, and the plots show again what their arrays in Julia have. In a transition,
they move there from where the animation has brought them: `play!(() -> close(animation), figure)`.
"""
struct RunningAnimation
    plots::Vector{Pair{WeakRef, PlotAnimation}}
end
# The plots that still have this animation, and no later one.
current_plots(running::RunningAnimation) = [plot.value for (plot, animation) in running.plots if !isnothing(plot.value) && animation_of(plot.value) === animation]
Base.isopen(running::RunningAnimation) = !isempty(current_plots(running))
function Base.close(running::RunningAnimation)
    @lock FIGURE_LOCK for plot in current_plots(running)
        delete!(ANIMATED, plot)
        notify(plot.attributes.onchange)
    end
    return
end
function Base.show(io::IO, ::MIME"text/plain", running::RunningAnimation)
    plots = current_plots(running)
    isempty(plots) && return print(io, "Animation that has ended")
    print(io, "Animation of ", length(plots), length(plots) == 1 ? " plot" : " plots", ". `close` ends it.")
    for plot in plots
        (; playing, painter) = animation_of(plot)
        print(io, "\n  ", kind_name(plot))
        isnothing(playing) || print(io, ", ", playing.rate, " times per second: ", join(("$name ($(join(size(array), " x ")) $(eltype(array)))" for (name, array) in pairs(playing.arrays)), ", "))
        isnothing(painter) || print(io, ", with a function for its pixels")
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
    drawn_by_viewer(plot) || throw(ArgumentError("The viewer draws a $(kind_name(plot)) plot as other plots. Choose one of `plot.plots`."))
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
parameter_words(playing) = [words(playing.parameters.values); [UInt32(count) for array in playing.arrays for count in size(array)]]

program(step::Program, arrays, parameters) = step
program(step, arrays, parameters) = Base.invokelatest(compiler().program, step, card_types(arrays, parameters)...)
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
written_names(playing, places) = Set{Symbol}(name for place in places for name in playing.programs[place].writes)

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
    description.animations[id] = (number, playing.version, playing.parameters.version)
    if !is_new
        parameters_version == playing.parameters.version && return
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
    list!(batch, length(playing.programs))
    for program in playing.programs
        map = open!(batch)
        field!(batch, "reads", bits(program.reads))
        field!(batch, "writes", bits(program.writes))
        field!(batch, "adds", bits(program.adds))
        field!(batch, "over", isnothing(program.over) ? UInt32(0) : UInt32(findfirst(==(program.over), names)))
        field!(batch, "text", program.text)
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
