# # Transitions with a step
#
# When a figure turns into another one, the points of a plot move on straight lines: see `between.jl` of the core. A *step* is a function of Julia that
# computes any other way for them. The graphics card runs it for each moment that shows, so a million points cost Julia and the page nothing.
#
#     bend(now, i) = …                          a function of Julia
#          │ WebGPU.jl: Julia ──▶ LLVM ──▶ WGSL
#          ▼
#     text of a shader                          a part of the plot in the description of the second figure
#          │ window or web page
#          ▼
#     first positions ┐
#     second positions├──▶ positions between    on the graphics card, anew for each moment
#     moment          ┘

# A step in WGSL: `StepProgram` has its text and the places of the arrays that it reads in the two figures and that it computes.
struct StepProgram
    text::String
    first::Vector{Int}
    second::Vector{Int}
    writes::Vector{Int}
end
# The step of one plot. `names` are those of its arrays.
struct Way
    names::Vector{Symbol}
    program::StepProgram
    parameters::Parameters
end

# `Transition` in `shaders.jl` says what the function gets and returns. The figure shows itself at the moments 0 and 1, whatever the function returns
# there. The step belongs to the second figure: from it to a third one, the plot moves by the step of the third. If the two plots have a different
# number of points, the function runs for the larger one, and an array with fewer values gives the value that lies as far along it.
function Way(plot::AbstractPlot, elements, parameters::Parameters)
    plot isa Union{Scatter, Makie.Text, Lines, LineSegments} ||
        throw(ArgumentError("A function for elements can move only markers, letters and lines, and this is a $(kind_name(plot)) plot."))
    plot isa Union{Scatter, Makie.Text} && plot.markerspace[] !== :pixel && throw(ArgumentError("Markers and letters can move by a function only if their sizes are in pixels."))
    types, colors = step_types(plot)
    both = intersect(keys(parameters.values), (fieldnames(types)..., :data_positions, :camera))
    isempty(both) || throw(ArgumentError("`$(first(both))` is the name of an array and of a parameter."))
    program = Base.invokelatest(compiler().step_program, elements, types, typeof(parameters.values), colors)
    return Way(collect(fieldnames(types)), program, parameters)
end

# How an array of one of the two figures reads in a step. `State` is 1 or 2, and `Slot` its place among the arrays. It has methods only on the graphics
# card: see `WgpuMakieWebGPUExt`.
struct StateArray{T, State, Slot} <: AbstractVector{T} end

# The names in a step and in the description. `corner` is where a marker begins, which only the shader uses.
const STEP_NAMES = (; ARRAY_NAMES..., corner = "offset", presence = "presence")
# The names of the arrays that a step can use, with the types of their values, and the names of those with colors.
function step_types(plot)
    scene, attr = Makie.parent_scene(plot), plot.attributes
    @lock FIGURE_LOCK begin
        add_computations!(scene, plot, attr)
        attributes = Dict(plot_attributes(Description(), scene, plot, attr)[2])
        names, types, colors = [:positions], DataType[Point3f], Symbol[]
        ## A single size or width counts as an array with one value.
        single = plot isa Union{Scatter, Makie.Text} ? [:markersize => Vec2f, :corner => Vec2f] : [:linewidth => Float32]
        push!(single, :presence => Float32)
        append!(names, first.(single))
        append!(types, last.(single))
        for name in (:color, :rotation)
            array = get(attributes, STEP_NAMES[name], nothing)
            array isa Many && ndims(array.values) == 1 || continue
            is_color = number_type(array) !== Float32
            is_color && push!(colors, name)
            push!(names, name)
            push!(types, is_color ? Vec4f : array.width == 1 ? Float32 : Vec{array.width, Float32})
        end
        return NamedTuple{Tuple(names), Tuple{types...}}, colors
    end
end

# The core reads the fields in this order.
put_step!(batch::Batch, ::Nothing) = nothing
function put_step!(batch::Batch, way::Way)
    bits(places) = reduce(|, (UInt32(1) << (place - 1) for place in places); init = UInt32(0))
    map = open!(batch, "step")
    list_field!(batch, "attributes", [STEP_NAMES[name] for name in way.names])
    field!(batch, "first", bits(way.program.first))
    field!(batch, "second", bits(way.program.second))
    field!(batch, "writes", bits(way.program.writes))
    list_field!(batch, "parameters", words(way.parameters.values))
    field!(batch, "text", way.program.text)
    close!(batch, map)
    return
end

# ## Transitions of plots

# What a plot has during a transition: the name of a predefined one, the program that computes its arrays, and the painter of its pixels.
struct PlotTransition
    predefined::Union{Symbol, Nothing}
    way::Union{Way, Nothing}
    painter::Union{Painter, Nothing}
end
function PlotTransition(plot, transition::Transition)
    parameters = Parameters(plot, transition.parameters)
    way = isnothing(transition.elements) ? nothing : Way(plot, transition.elements, parameters)
    painter = isnothing(transition.pixels) ? nothing : Painter(plot, transition.pixels, :moment, parameters)
    return PlotTransition(transition.predefined, way, painter)
end
const TRANSITIONS = WeakKeyDict{AbstractPlot, PlotTransition}()
transition_of(plot) = get(TRANSITIONS, plot, nothing)

# Give the plots of a figure the transitions of `shader`, and take back those of an earlier one. Nothing changes if a function can't run.
function set_transitions!(figure::Makie.Figure, shader::Shader)
    chosen = [plot => PlotTransition(plot, transition) for (plot, transition) in choose_shaders(shader, figure)]
    clear_transitions!(figure)
    foreach(((plot, transition),) -> TRANSITIONS[plot] = transition, chosen)
    return
end
function clear_transitions!(figure::Makie.Figure)
    clear(plot) = (delete!(TRANSITIONS, plot); foreach(clear, plot.plots))
    each_plot(clear, Makie.get_scene(figure))
    return
end

# How the core lets a plot come and go, where `line` is its axis if it shows ticks. The function for elements needs the letters of a text one by one.
function change_of(line, plot)
    transition = transition_of(plot)
    isnothing(transition) && return usual_change(line, plot)
    isnothing(transition.predefined) || return transition.predefined
    return isnothing(transition.way) ? usual_change(line, plot) : :fade
end
