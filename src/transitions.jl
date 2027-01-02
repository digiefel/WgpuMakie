# # Transitions with a step
#
# When a figure turns into another one, the points of a plot move on straight lines: see `between.jl` of the core. A *step* is a function of Julia that
# computes any other way for them. The graphics card runs it for each moment that shows, so a million points cost Julia and the browser nothing.
#
#     bend(before, after, moment, i) = …        a function of Julia
#          │ WebGPU.jl: Julia ──▶ LLVM ──▶ WGSL
#          ▼
#     text of a shader                          a part of the plot in the description of the second figure
#          │ window or webpage
#          ▼
#     first positions ┐
#     second positions├──▶ positions between    on the graphics card, anew for each moment
#     moment          ┘

# The step of one plot. `text` is its shader and `names` are those of its arrays. `first` and `second` say which of them it reads in each figure, and `writes`
# which it computes, by their places among the names.
struct Step
    names::Vector{Symbol}
    text::String
    first::Vector{Int}
    second::Vector{Int}
    writes::Vector{Int}
    parameters::Parameters
end

# `Transition` in `shaders.jl` says what the function gets and returns. The figure shows itself at the moments 0 and 1, whatever the function returns
# there. The step belongs to the second figure: from it to a third one, the plot moves by the step of the third. If the two plots have a different
# number of points, the function runs for the larger one, and an array with fewer values gives the value that lies as far along it.
function Step(plot::AbstractPlot, elements, parameters::Parameters)
    plot isa Union{Scatter, Makie.Text, Lines, LineSegments} ||
        throw(ArgumentError("A function for elements can move only markers, letters and lines, and this is a $(kind_name(plot)) plot."))
    plot isa Union{Scatter, Makie.Text} && plot.markerspace[] !== :pixel && throw(ArgumentError("Markers and letters can move by a function only if their sizes are in pixels."))
    types = step_types(plot)
    check_names(parameters, (fieldnames(types)..., :data_positions, :camera))
    program = Base.invokelatest(compiler().step_program, elements, types, typeof(parameters.values))
    return Step(collect(fieldnames(types)), program.text, program.first, program.second, program.writes, parameters)
end

# The names in a step and in the description. `corner` is where a marker begins, which only the shader uses.
const STEP_NAMES = (; ARRAY_NAMES..., corner = "offset", presence = "presence")
# The arrays that a step can use, as the type of a named tuple with a value of each. A `UInt32` is a color of 4 bytes.
function step_types(plot)
    attributes = described(plot)
    ## A single size or width counts as an array with one value.
    types = Pair{Symbol, DataType}[:positions => Point3f, :presence => Float32]
    append!(types, plot isa Union{Scatter, Makie.Text} ? [:markersize => Vec2f, :corner => Vec2f] : [:linewidth => Float32])
    for name in (:color, :rotation)
        array = get(attributes, STEP_NAMES[name], nothing)
        array isa Many && ndims(array.values) == 1 || continue
        push!(types, name => number_type(array) !== Float32 ? UInt32 : array.width == 1 ? Float32 : Vec{array.width, Float32})
    end
    return NamedTuple{Tuple(first.(types)), Tuple{last.(types)...}}
end

# The core reads the fields in this order.
put_step!(batch::Batch, ::Nothing) = nothing
function put_step!(batch::Batch, step::Step)
    map = open!(batch, "step")
    list_field!(batch, "attributes", [STEP_NAMES[name] for name in step.names])
    field!(batch, "first", place_bits(step.first))
    field!(batch, "second", place_bits(step.second))
    field!(batch, "writes", place_bits(step.writes))
    list_field!(batch, "parameters", words(step.parameters.values))
    field!(batch, "text", step.text)
    close!(batch, map)
    return
end

# ## Transitions of plots

# What a plot has during a transition: the name of a predefined one, the program that computes its arrays, and the painter of its pixels. Each has another
# `number`, or 0 if nobody chose it. The viewer uses each only for the changes of one `play!`, so a later one without a choice for the plot starts as
# usual, and a plot that an earlier `play!` still moves keeps its way: see `start_play!` of the core.
struct PlotTransition
    number::UInt64
    predefined::Union{Symbol, Nothing}
    step::Union{Step, Nothing}
    painter::Union{Painter, Nothing}
end
function PlotTransition(plot, transition::Transition)
    parameters = Parameters(plot, transition.parameters)
    step = isnothing(transition.elements) ? nothing : Step(plot, transition.elements, parameters)
    painter = isnothing(transition.pixels) ? nothing : Painter(plot, transition.pixels, :moment, parameters)
    return PlotTransition(next_version(), transition.predefined, step, painter)
end
const TRANSITIONS = WeakKeyDict{AbstractPlot, PlotTransition}()
transition_of(plot) = get(TRANSITIONS, plot, PlotTransition(0, nothing, nothing, nothing))

# Give the plots of a figure the transitions of `shader`. Nothing changes if a function can't run.
function set_transitions!(figure::Makie.Figure, shader::Shader)
    chosen = [plot => PlotTransition(plot, transition) for (plot, transition) in choose_shaders(shader, figure)]
    foreach(((plot, transition),) -> TRANSITIONS[plot] = transition, chosen)
    return
end
# Call `f` while the plots of a figure have the transitions of `shader` and no others.
function with_transitions(f, figure::Makie.Figure, shader::Shader)
    before = take_transitions!(figure)
    try
        set_transitions!(figure, shader)
        return f()
    finally
        take_transitions!(figure)
        foreach(((plot, transition),) -> TRANSITIONS[plot] = transition, before)
    end
end
function take_transitions!(figure::Makie.Figure)
    taken = Pair{AbstractPlot, PlotTransition}[]
    function take(plot)
        haskey(TRANSITIONS, plot) && push!(taken, plot => pop!(TRANSITIONS, plot))
        foreach(take, plot.plots)
        return
    end
    take(scene::Scene) = (foreach(take, scene.plots); foreach(take, scene.children))
    take(Makie.get_scene(figure))
    return taken
end

# What the user chose for how a plot changes, in the order in which the core reads it. The function for elements needs the letters of a text one by one,
# so then no text melts.
function put_choice!(batch::Batch, transition::PlotTransition)
    (; number, predefined, step, painter) = transition
    number == 0 && return
    field!(batch, "choice", number)
    way = something(predefined, isnothing(step) ? Some(nothing) : :fade)
    isnothing(way) || field!(batch, "chosen", string(way))
    put_step!(batch, step)
    put_painter!(batch, "passing", painter)
    return
end
