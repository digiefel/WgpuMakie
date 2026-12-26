# # Shaders
#
# A *shader* is a function that the graphics card runs, here for each element or each pixel of a plot. An *element* is one marker, one point of a
# line or one letter. Shaders change plots over time, in two ways:
#
#     Transition    a figure turns into another one    before ──▶ moment from 0 to 1 ──▶ after
#     Animation     a figure moves without end         now ──▶ next ──▶ next ──▶ …
#
# `Shader` says which plots of a figure get which, and `play!` starts them:
#
#     Shader(Makie.Text => Shaders.Write, Scatter => Transition(elements = bend, pixels = flash))
#          │ choose_shaders: which entry is for this plot?
#          ▼
#     one plot ──▶ elements ──▶ a program that computes its arrays      `transitions.jl` and `animations.jl`
#             └──▶ pixels ────▶ a function in the shader that draws it  `painters.jl`
#             └──▶ predefined ▶ a name that the core knows              `between.jl` of the core

"""
    Transition(; elements = nothing, pixels = nothing, parameters = (;))

How a plot gets from one version of a figure to the next, while [`play!`](@ref) turns the one into the other. The graphics card runs both
functions of Julia at each moment that it shows. For this, load WebGPU.jl.

`elements(before, after, moment, i)` computes the arrays of element `i`: a marker, a point of a line or a letter. Here each point goes on an arc:

```julia
function arc(before, after, moment, i)
    straight = (1 - moment) * before.positions[i] + moment * after.positions[i]
    return (; positions = straight + Vec3f(0, after.height * sinpi(moment), 0))
end
play!(fig, Shader(Scatter => Transition(elements = arc, parameters = (; height = 0.5)))) do
    plot[1] = new_points
end
```

- `before` and `after` have the arrays of the plot in the two versions: `positions`, `presence`, `markersize` of markers or `linewidth` of lines, and
  also `color` and `rotation` if each element has its own.
- `positions` are places in the picture of the scene, where x and y go from -1 to 1, because the two versions can have different axes or cameras.
  `data_positions` are the same points in the units of the axis, and `camera` is the matrix that turns these into places.
- `presence` is 1 for what the figure shows, and 0 in the version that lacks the plot. There, the other arrays are those of the version that has it.
- `moment` goes from 0 to 1.
- The function returns new values by the names of their arrays. What it doesn't return is mixed.

`pixels(now, moment, i)` gives a pixel of element `i` its color, as `Vec4f(red, green, blue, opacity)`. `now.color` is the color that it has without
the function, `now.place` its place in the picture of the scene, and `now.within` its place within a marker, letter or line, where x and y go from -1 to
1. Other plots have no `within`.

The `parameters` are numbers, points or vectors. Both functions find them by their names in `before`, `after` and `now`. A parameter that is an
`Observable` can change while the transition plays.

The graphics card has only numbers with 32 bits: `0.5f0` and not `0.5`. A function has to be defined with a name, and can't use variables from around
it. Browsers allow `elements` eight arrays, counting those before, those after and the new ones. That is enough for positions and colors, or for positions and
sizes, and not for all three.
"""
struct Transition
    elements::Any
    pixels::Any
    parameters::NamedTuple
    # The name of a predefined transition in the core, or `nothing`.
    predefined::Union{Symbol, Nothing}
end
function Transition(; elements = nothing, pixels = nothing, parameters = (;))
    isnothing(elements) && isnothing(pixels) && throw(ArgumentError("Give a transition a function for `elements`, for `pixels` or for both."))
    return Transition(elements, pixels, NamedTuple(parameters), nothing)
end

"""
    Animation(; elements = nothing, pixels = nothing, parameters = (;), start = nothing, state = (;), rate = 60)

How a plot moves without end once [`play!`](@ref) starts it. The graphics card runs both functions of Julia by itself, so a million points
cost Julia nothing. For this, load WebGPU.jl.

`elements(now, i)` computes the next values of element `i`, a marker, a point of a line or a letter, from the present ones. These points move to
the right and come back at the left:

```julia
drift(now, i) = (; positions = Point2f(mod(now.positions[i][1] + now.speed, 1), now.positions[i][2]))

figure, axis, plot = scatter(rand(Point2f, 1_000_000); markersize = 1)
speed = Observable(0.001)
animation = play!(figure, Shader(plot => Animation(elements = drift, parameters = (; speed))))
speed[] = 0.002
close(animation)
```

`now` has the arrays of the plot by their names in Makie, those in `state`, which only the animation uses, and the `parameters`. On an axis with a
scale, the positions are those after the scale: on a `log10` axis, a point at x = 100 has the position 2. Colors have to be numbers that take
their color from a colormap. The function returns new values by the names of their arrays.

`elements` can also be a tuple of functions, which run one after the other, `rate` times per second. Each sees what those before it have
computed, and one can come more than once: `(fluid, fluid, drift)`. A function whose arrays are matrices gets two numbers, as in `step(now, x, y)`.
The functions in `start` compute the first values instead of Julia. They run once, or more often before the first step, so they may not read what they
write themselves.

A function can also add to entries of arrays with whole numbers, many elements to the same entry. `Each(:positions, count_particles)` calls
`count_particles(now, i)` for each entry of `positions`, and the function returns where and what to add, one or a tuple of `Add`s for an array:

```julia
empty_cells(now, x, y) = (; count = Int32(0))
count_particles(now, i) = (; count = Add(cell_of(now.positions[i]), Int32(1)))
```

`pixels(now, i)` gives a pixel its color, as in a [`Transition`](@ref), and `now.time` is the time in seconds since the start.

The limits of a `Transition` hold here too. An index outside of an array gives some other value, and no error. Julia keeps the first values:
`plot.positions` does not change. After a change of the number of points, call `play!` again.
"""
struct Animation
    elements::Tuple
    pixels::Any
    parameters::NamedTuple
    start::Tuple
    state::NamedTuple
    rate::Float64
end
function Animation(; elements = nothing, pixels = nothing, parameters = (;), start = nothing, state = (;), rate = 60)
    steps(functions) = isnothing(functions) ? () : functions isa Tuple ? functions : (functions,)
    isempty(steps(elements)) && isnothing(pixels) && throw(ArgumentError("Give an animation a function for `elements`, for `pixels` or for both."))
    isempty(steps(elements)) && !isempty(steps(start)) && throw(ArgumentError("`start` computes the first values of `elements`, so give a function for these too."))
    return Animation(steps(elements), pixels, NamedTuple(parameters), steps(start), NamedTuple(state), rate)
end

"""
    Shaders

The transitions that WgpuMakie brings, ready to use without WebGPU.jl. They are for what comes, goes, or can't be mixed, such as two lines of which
one is dashed. What both versions of a figure have is mixed: it moves and changes its colors.

- `Shaders.Fade`: it becomes transparent. Where one plot disappears and another one appears, the first is gone before the second comes.
- `Shaders.Shrink`: a line gets thin, and a marker or a text gets small. A mesh, a band and an image fade.
- `Shaders.Melt`: a text melts and becomes solid again as the other one. Without another one, it is written. All else fades.
- `Shaders.Write`: a pen draws the outlines of a text, which then fill. All else fades.
"""
module Shaders
using ..WgpuMakie: Transition
const Fade, Shrink, Melt, Write = (Transition(nothing, nothing, (;), name) for name in (:fade, :shrink, :melt, :write))
end

"""
    Shader([default,] part => transition, …)
    Shader([default,] part => animation, …)

Which plots of a figure get which [`Transition`](@ref) or [`Animation`](@ref). A `part` is a plot, a block such as an axis, or a type of plots:

```julia
Shader(
    Makie.Text => Shaders.Write,
    Scatter    => Transition(elements = bend, pixels = flash),
    fit        => Shaders.Fade,    # one plot
)
```

If several entries fit a plot, that for the plot itself wins, then that for its block, that for its type, and the `default`. A plot that consists of
others, such as `scatterlines`, passes its entry on to them. A plot without an entry changes as usual: ticks shrink, their labels fade, other texts melt,
and all else fades.

The functions and types of this page are not exported: load them with `using WgpuMakie: Shader, Shaders, Transition, Animation, play!`. The type of texts
is `Makie.Text`, because Julia has a type `Text` of its own.

A type and the default stand for the plots in the axes and for the texts around them, such as titles. A default with functions of your own leaves
these texts alone. For the frame, the grid and the ticks of an axis, and for the markers of a legend, name the block.
"""
struct Shader
    default::Union{Transition, Animation, Nothing}
    entries::Vector{Pair{Any, Union{Transition, Animation}}}
    function Shader(default, entries)
        for (part, _) in entries
            part isa Union{AbstractPlot, Makie.Block} || part isa Type && part <: AbstractPlot ||
                throw(ArgumentError("`$part` is no part of a figure. Give a plot, a block such as an axis, or a type of plots such as `Scatter`."))
        end
        given = isnothing(default) ? last.(entries) : [last.(entries); default]
        allequal(each -> each isa Animation, given) ||
            throw(ArgumentError("A shader has transitions or animations, and not both. Play them one after the other."))
        return new(default, entries)
    end
end
Shader(entries::Pair...) = Shader(nothing, collect(Pair{Any, Union{Transition, Animation}}, entries))
Shader(default::Union{Transition, Animation}, entries::Pair...) = Shader(default, collect(Pair{Any, Union{Transition, Animation}}, entries))
Shader(shader::Shader) = shader

is_animation(shader::Shader) = shader.default isa Animation || any(((_, each),) -> each isa Animation, shader.entries)

# ## Which plot gets which

# The entry of `shader` for each plot of `figure` that the viewer draws. Plots without one are missing.
function choose_shaders(shader::Shader, figure::Makie.Figure)
    chosen, ticks = Pair{AbstractPlot, Union{Transition, Animation}}[], plots_with_ticks(figure)
    blocks = IdDict{Scene, Makie.Block}(block.blockscene => block for block in figure.content if block isa Makie.Block)
    ## `path` has the plots that a plot is a part of, and `is_around` says whether it is around the data of its block, such as a frame.
    function look(plot::AbstractPlot, path, block, is_around)
        path = (plot, path...)
        if drawn_by_viewer(plot)
            entry = find_entry(shader, path, block, is_around, haskey(ticks, UInt64(objectid(plot))))
            ## The lines in a formula are a plot in the plot of the text. A function for letters doesn't fit them, so they only fade.
            fits = !isnothing(entry) && (is_predefined(entry) || !any(part -> part isa Makie.Text, path[2:end]))
            fits && push!(chosen, plot => entry)
        end
        foreach(child -> look(child, path, block, is_around), plot.plots)
        return
    end
    function look(scene::Scene, block, is_around)
        haskey(blocks, scene) && ((block, is_around) = (blocks[scene], true))
        has_data = block isa Union{Makie.AbstractAxis, LScene} && scene === block.scene
        foreach(plot -> look(plot, (), block, is_around && !has_data), scene.plots)
        ## The scene in the scene of an axis has the rectangle that the user drags to zoom.
        foreach(child -> look(child, block, is_around && !(has_data && block isa LScene)), scene.children)
        return
    end
    look(Makie.get_scene(figure), nothing, false)
    return chosen
end

# The entry for a plot. `path` has the plot, the plot that it is a part of, and so on.
function find_entry(shader::Shader, path, block, is_around, is_tick)
    for part in (path..., block)
        ## The last of two entries for the same part wins.
        n = findlast(((other, _),) -> other === part, shader.entries)
        isnothing(n) || return last(shader.entries[n])
    end
    is_around && (is_tick || !(first(path) isa Makie.Text)) && return nothing
    for plot in path
        fitting = filter(((type, _),) -> type isa Type && plot isa type, shader.entries)
        isempty(fitting) || return last(reduce((best, other) -> first(other) <: first(best) ? other : best, fitting))
    end
    return is_around && !is_predefined(shader.default) ? nothing : shader.default
end

is_predefined(shader::Transition) = !isnothing(shader.predefined)
is_predefined(::Union{Animation, Nothing}) = false

# Every entry has to be for something in the figure.
function check_parts(shader::Shader, figure::Makie.Figure)
    is_in_figure(::Type) = true
    is_in_figure(plot::AbstractPlot) = Makie.root(Makie.parent_scene(plot)) === Makie.get_scene(figure)
    is_in_figure(block::Makie.Block) = any(other -> other === block, figure.content)
    for (part, _) in shader.entries
        is_in_figure(part) || throw(ArgumentError("$(nameof(typeof(part))) is no part of the figure."))
    end
    return
end

# ## Parameters

# The parameters of the functions of a plot as the graphics card gets them. If one is an Observable, the plot is told again when it changes.
mutable struct Parameters
    values::NamedTuple
    version::UInt64
    # The listeners of the Observables. They stop when nobody uses the parameters any more, so an Observable doesn't keep the figure.
    listeners::Vector{Any}
end
function Parameters(plot::AbstractPlot, given::NamedTuple)
    parameters = Parameters(map(for_card ∘ to_value, given), next_version(), [])
    own, shown = WeakRef(parameters), WeakRef(plot)
    for (name, value) in pairs(given)
        value isa Observable || continue
        push!(parameters.listeners, on(value -> change_parameter!(own.value, shown.value, name, value), value; weak = true))
    end
    return parameters
end
# Both the parameters and what the function gets besides them are found by their names. `taken` are those of the latter.
function check_names(parameters::Parameters, taken)
    both = intersect(keys(parameters.values), taken)
    isempty(both) || throw(ArgumentError("`$(first(both))` can't be the name of a parameter: the function finds something else by it."))
    return
end
change_parameter!(::Any, ::Any, name, value) = nothing
function change_parameter!(parameters::Parameters, plot::AbstractPlot, name, value)
    value, old = for_card(value), parameters.values[name]
    ## The shader is for the types of the first values.
    typeof(value) == typeof(old) || throw(ArgumentError("`$name` has to be a $(typeof(old))."))
    @lock FIGURE_LOCK begin
        parameters.values = merge(parameters.values, NamedTuple{(name,)}((value,)))
        parameters.version = next_version()
        notify(plot.attributes.onchange)
    end
    return
end

"""
    parameter_place(shader, name::Symbol) -> Int

Where the parameter `name` of a [`Transition`](@ref) or [`Animation`](@ref) begins among its parameters on the graphics card, counted from 0 in numbers
of 32 bits. A web page without Julia changes it there, with `figure.setStep` of `core.js`.
"""
parameter_place(shader::Union{Transition, Animation}, name::Symbol) = parameter_place(map(for_card ∘ to_value, shader.parameters), name)
parameter_place(values::NamedTuple, name::Symbol) = Int(fieldoffset(typeof(values), Base.fieldindex(typeof(values), name))) ÷ 4
