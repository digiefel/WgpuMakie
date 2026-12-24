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

# TODO: These functions are internal, as those of `animations.jl` are.
#
# `change_by!(plot, step)` says how the plot gets its place when a figure with the same plot turns into this one. Here each point goes on an arc:
#
#     function bend(now, i)
#         from = in_picture(now.first, now.first.positions[i])
#         to = in_picture(now.second, now.second.positions[i])
#         up = now.height * 4 * now.moment * (1 - now.moment)
#         return (; positions = from + (to - from) * now.moment + Vec3f(0, up, 0))
#     end
#     way = change_by!(plot, bend; parameters = (; height = 0.5))
#     play!(() -> plot[1] = points, figure)
#     change_parameters!(way; height = 0.2)
#
# The function gets the number of a point, `i`, and `now`, which has:
#
# - `first` and `second`: the arrays of the plot in the two figures by their names in Makie, as in `animate!`, and the `camera` of its scene. The
#   positions are `Point3f` and the `markersize` is a `Vec2f`. `color` and `rotation` are there if the plot has one for each point. A color that is no
#   number is a `Vec4f` of red, green, blue and alpha.
# - `moment`, from 0 to 1.
# - the `parameters`: numbers, points and vectors, or tuples of them.
#
# It returns new values by the names of their arrays, for example `positions` and `markersize`. The other arrays are mixed as always. The two figures can
# measure in different units, and the first can be in space while the second is flat. So the function returns positions as places in the picture of the
# scene: x and y go from -1 to 1. `in_picture` gives the place of a point there. The function above with `height = 0` is the straight way.
#
# The figure shows itself at the moments 0 and 1, whatever the function returns there. The step belongs to the second figure: from it to a third one, the plot moves by
# the step of the third. If the two plots have a different number of points, the function runs for the larger one, and an array with fewer values gives
# the value that lies as far along it. The function has the same limits as one of `animate!`. The viewer in Rust shows no transitions.
function change_by!(plot::AbstractPlot, step; parameters = (;))
    plot isa Union{Scatter, Lines, LineSegments} || throw(ArgumentError("Only markers and lines can move by a function, and this is a $(kind_name(plot)) plot."))
    plot isa Scatter && plot.markerspace[] !== :pixel && throw(ArgumentError("Markers can move by a function only if their sizes are in pixels."))
    parameters = map(for_card, NamedTuple(parameters))
    for name in (:first, :second, :moment)
        haskey(parameters, name) && throw(ArgumentError("`$name` can't be the name of a parameter."))
    end
    types, colors = step_types(plot)
    shader = Base.invokelatest(compiler().step_shader, step, types, typeof(parameters), colors)
    way = Way(WeakRef(plot), collect(fieldnames(types)), shader, parameters)
    @lock FIGURE_LOCK begin
        WAYS[plot] = way
        notify(plot.attributes.onchange)
    end
    return way
end

# The place in the picture of a point in the units of the plot. What is behind the camera gets a place outside of the picture.
@inline function in_picture(state::NamedTuple, point)
    x, y, z, w = state.camera * Point4f(point[1], point[2], point[3], 1)
    return w > 0 ? Point3f(x / w, y / w, z / w) : Point3f(3, 3, 0)
end

# A step in WGSL: `StepShader` has its text and the places of the arrays that it reads in the two figures and that it computes.
struct StepShader
    text::String
    first::Vector{Int}
    second::Vector{Int}
    writes::Vector{Int}
end
mutable struct Way
    # `WAYS` holds the way for as long as its plot exists, as `ANIMATED` does with an animation.
    const plot::WeakRef
    const names::Vector{Symbol}
    const shader::StepShader
    parameters::NamedTuple
end
Base.show(io::IO, way::Way) = print(io, "The way of a plot from another figure to this one, with the parameters ", way.parameters)
# Give parameters of a step other values, also while the transition plays.
function change_parameters!(way::Way; parameters...)
    changed = change(way.parameters, NamedTuple(parameters))
    @lock FIGURE_LOCK begin
        way.parameters = changed
        plot = way.plot.value
        isnothing(plot) || notify(plot.attributes.onchange)
    end
    return way
end
parameter_place(way::Way, name::Symbol) = parameter_place(way.parameters, name)
const WAYS = WeakKeyDict{AbstractPlot, Way}()
step_of(plot) = get(WAYS, plot, nothing)

# How an array of one of the two figures reads in a step. `State` is 1 or 2, and `Slot` its place among the arrays. It has methods only on the graphics
# card: see `WgpuMakieWebGPUExt`.
struct StateArray{T, State, Slot} <: AbstractVector{T} end

# The names in a step and in the description. `corner` is where a marker begins, which only the shader uses.
const STEP_NAMES = (; ARRAY_NAMES..., corner = "offset")
# The names of the arrays that a step can use, with the types of their values, and the names of those with colors.
function step_types(plot)
    scene, attr = Makie.parent_scene(plot), plot.attributes
    @lock FIGURE_LOCK begin
        add_computations!(scene, plot, attr)
        attributes = Dict(plot_attributes(Description(), scene, plot, attr)[2])
        names, types, colors = [:positions], DataType[Point3f], Symbol[]
        ## A single size or width counts as an array with one value.
        single = plot isa Scatter ? [:markersize => Vec2f, :corner => Vec2f] : [:linewidth => Float32]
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

put_step!(batch::Batch, ::Nothing) = nothing
# The core reads the fields in this order.
function put_step!(batch::Batch, way::Way)
    bits(places) = reduce(|, (UInt32(1) << (place - 1) for place in places); init = UInt32(0))
    map = open!(batch, "step")
    list_field!(batch, "attributes", [STEP_NAMES[name] for name in way.names])
    field!(batch, "first", bits(way.shader.first))
    field!(batch, "second", bits(way.shader.second))
    field!(batch, "writes", bits(way.shader.writes))
    list_field!(batch, "parameters", words(way.parameters))
    field!(batch, "text", way.shader.text)
    close!(batch, map)
    return
end
