# # What a zoom changes in a finished figure
#
# In most plots a zoom changes only the camera. In a few, such as `hlines`, it also changes the points: the lines always go from one side of
# the axis to the other. Makie calculates such points in steps, and a finished figure has all of them: which function each step calls,
# what that function reads, and the types of all values. For `hlines!(ax, [0.2, 0.5])`:
#
#     limits of the axis ──▶ limits after `log10` and the like ──▶ ends of the lines ──▶ … ──▶ points as Float32
#                                                                      ▲
#                                       [0.2, 0.5], from the figure ───┘
#
# `zoom_function(plot, limits)` makes one Julia function of the steps between the limits and the points. It calls Makie's own functions,
# and has everything else that they read as constants. `compile_for_page` can then compile it for a page, where neither Julia nor Makie
# runs.
#
# This works for `hlines`, `vlines` and `ablines`. For `vspan`, `hspan`, `arrows2d`, `datashader` and the labels in `contour`, the function
# is right in Julia, but `compile_for_page` refuses it: Julia chooses some of the methods in their steps only while it runs them. In
# `bracket`, Makie changes the points outside of its steps, so a figure doesn't tell how.
#
# Float32 has too few digits for an axis that shows less than about a thousandth of the size of its limits, such as 9.535 to 9.542. Makie
# then scales all points of the axis anew. The function here keeps the scale of the finished figure, so there it differs from Makie.
using Makie
const ComputePipeline = Makie.ComputePipeline

struct Step
    calculate::Any
    inputs::Vector{Any}
    outputs::Vector{Any}
end

# Two of Makie's functions get matrices of the camera by name from the scene, and the figure doesn't list those among the inputs. The names
# are known in a finished figure, so here the matrices are the inputs.
function Step(edge::ComputePipeline.ComputeEdge)
    f = edge.callback isa ComputePipeline.MapFunctionWrapper ? edge.callback.user_func : edge.callback
    if f isa Makie.CameraMatrixCallback
        return Step(matrices, [f.graph[name] for name in edge.inputs[2][]], edge.outputs)
    elseif hasfield(typeof(f), :scene_graph) && length(edge.inputs) == 2 && edge.inputs[2][] isa Symbol
        return Step(matrices, [f.scene_graph[edge.inputs[2][]]], edge.outputs)
    end
    return Step(edge.callback, edge.inputs, edge.outputs)
end
matrices(inputs, changed, last) = map(matrix -> Makie.Mat4f(matrix), values(inputs))

"The steps from `starts` to `ends`, in the order in which they run."
function steps_between(starts, ends)
    steps, depends = Step[], IdDict{Any, Bool}(start => true for start in starts)
    function visit(value)
        haskey(depends, value) && return depends[value]
        depends[value] = false
        isdefined(value, :parent) && value.parent isa ComputePipeline.ComputeEdge || return false
        step = Step(value.parent)
        any([visit(input) for input in step.inputs]) || return false
        for output in step.outputs
            depends[output] = true
        end
        push!(steps, step)
        return true
    end
    foreach(visit, ends)
    return steps
end

"""
    zoom_function(plot, name; start = :axis_limits, result = :positions_transformed_f32c)

Make the function `name(input, out)`, which calculates a value of `plot` after a zoom. `plot` is a plot without plots of its own, such as
the `linesegments` in `hlines`. `input` is the address of the new value of `start` in the plot's scene, a `Rect2d` for the limits. The
function writes the number of points at `out` and then the points, and returns the number of bytes.
"""
function zoom_function(plot, name::Symbol; start = :axis_limits, result = :positions_transformed_f32c)
    limits, points = Makie.parent_scene(plot).compute[start], plot.attributes[result]
    points[] # Calculate each step once, so that all types are known.
    steps = steps_between([limits], [points])
    isempty(steps) && error("The points of this plot don't depend on `$start` in any step of the figure.")
    variables, lines = IdDict{Any, Symbol}(limits => :limits), Expr[]
    argument(value) = haskey(variables, value) ? variables[value] : QuoteNode(value[])
    for step in steps
        if step.calculate === ComputePipeline.compute_identity
            for (input, output) in zip(step.inputs, step.outputs)
                haskey(variables, input) && (variables[output] = variables[input])
            end
            continue
        end
        names = step.calculate === matrices ? ntuple(i -> Symbol(:matrix, i), length(step.inputs)) : Tuple(input.name for input in step.inputs)
        changed = NamedTuple{names}(Tuple(haskey(variables, input) for input in step.inputs))
        outputs = gensym(:outputs)
        push!(lines, :($outputs = $(QuoteNode(step.calculate))(NamedTuple{$names}(($(argument.(step.inputs)...),)), $changed, nothing)))
        for (i, output) in enumerate(step.outputs)
            variables[output] = gensym(output.name)
            push!(lines, :($(variables[output]) = inside($outputs[$i])::$(typeof(output[]))))
        end
    end
    return @eval function $name(input::Ptr{UInt8}, out::Ptr{UInt8})
        limits = unsafe_load(Ptr{$(typeof(limits[]))}(input))
        $(lines...)
        return write_points(out, $(variables[points]))
    end
end
# Makie wraps some values in a `Ref{Any}`, so that their type may change.
inside(value) = value
inside(value::Ref) = value[]

function write_points(out, points::AbstractVector{T}) where {T}
    unsafe_store!(Ptr{Int64}(out), length(points))
    for (i, point) in enumerate(points)
        unsafe_store!(Ptr{T}(out + 8), point, i)
    end
    return (8 + sizeof(T) * length(points)) % Int32
end
