# # The limits of a part of a plot
#
# The y axis can follow the data in view while the user zooms along x:
#
#     xlimits = map(box -> (minimum(box)[1], maximum(box)[1]), ax.finallimits; ignore_equal_values = true)
#     on(xlimits) do (left, right)
#         box = WgpuMakie.data_limits(plot, left..right)
#         isfinite(widths(box)[2]) && ylims!(ax, minimum(box)[2], maximum(box)[2])
#     end
#
# With millions of points, that has to be fast. If a figure on the screen shows the plot, the graphics card has the points, and finds the box with those of
# the last picture: see `limits.jl` of the viewer. It also has the points that a shader computes, which Julia doesn't know. Otherwise the
# processor goes through the points.
#
# TODO: This belongs in Makie, as a method of `Makie.data_limits`, which finds the box of a whole plot. Remove it if Makie gets one.

# The fewest points for which the graphics card is asked. The processor is done with fewer of them before an answer from the card arrives.
const MANY_POINTS = 20_000

"""
    WgpuMakie.data_limits(plot, left..right)

The box around the part of `plot` between two values of x, in the units of the data. It is empty, with infinite numbers, if nothing is there.

A line and the edge of a triangle count up to the places where they leave this part. So there is a box also between two points of a line. A marker counts with its center. A
plot of another kind, such as an image or a text, counts as its whole box.

If a shader moves the points of a plot, the box is that of the points on the screen.
"""
function data_limits(plot::Plot, x::Makie.ClosedInterval)
    isempty(x) && return Rect3d()
    isempty(plot.plots) || return reduce(Makie.update_boundingbox, (data_limits(child, x) for child in plot.plots); init = Rect3d())
    whole = Makie.data_limits(plot)
    has_points = plot isa Union{Lines, LineSegments, Scatter, Makie.Mesh} && plot.space[] === :data
    has_points || return part_of(whole, x)
    ## The points as they are on the screen: on an axis with a scale, a line is straight only there.
    scales = Makie.transform_func(plot)
    has_scales = scales isa Tuple
    has_scales || scales === identity || return with_depth(limits_between(plot, plot.positions[], Makie.endpoints(x)), whole)
    ends = Makie.endpoints(x)
    if has_scales
        ## A logarithm has no value for a negative x.
        lowest, highest = Makie.endpoints(Makie.defined_interval(scales[1]))
        maximum(x) >= lowest && minimum(x) <= highest || return Rect3d()
        ends = minmax(scales[1].(clamp.(ends, lowest, highest))...)
    end
    left, low, right, high = @something limits_on_card(plot, ends) limits_between(plot, plot.positions_transformed[], ends)
    if has_scales && left <= right
        back = Makie.inverse_transform.(scales)
        (left, right), (low, high) = minmax(back[1](left), back[1](right)), minmax(back[2](low), back[2](high))
    end
    return with_depth((left, low, right, high), whole)
end
# The box between these limits, as deep as the one of the whole plot.
with_depth((left, low, right, high), whole) =
    left <= right ? Rect3d(left, low, minimum(whole)[3], right - left, high - low, widths(whole)[3]) : Rect3d()

# The box as far as it is between two values of x.
function part_of(box::Rect3d, x)
    left, right = max(minimum(box)[1], minimum(x)), min(maximum(box)[1], maximum(x))
    left <= right || return Rect3d()
    return Rect3d(Vec3d(left, minimum(box)[2], minimum(box)[3]), Vec3d(right - left, widths(box)[2], widths(box)[3]))
end

# ## With the graphics card

# The left, lower, right and upper limit of the points on the card, or nothing if no figure shows the plot with the points that it has now.
function limits_on_card(plot, (left, right))
    is_animated = !isnothing(animation_of(plot).playing)
    is_animated || length(plot.positions[]) >= MANY_POINTS || return nothing
    scene = Makie.parent_scene(plot)
    isnothing(scene) && return nothing
    id = UInt64(objectid(plot))
    @lock FIGURE_LOCK for screen in Makie.root(scene).current_screens
        ## Julia can't read the points on the card of a webpage.
        screen isa Screen && isopen(screen) && screen.drawing isa Desktop.Figure || continue
        (; description) = screen
        haskey(description.plots, id) && haskey(description.arrays, (id, "position")) || continue
        ## If the points have changed since, Julia doesn't tell the library now: the figure may be in the middle of a change.
        is_animated || last(description.arrays[(id, "position")]) == version(plot.attributes, (plot isa Makie.Mesh ? (:positions_transformed_f32c, :faces) : (:positions_transformed_f32c,))...) || continue
        ## If Makie has rescaled the data for the card, `model` may be part of the points.
        scaling = isnothing(scene.float32convert) ? nothing : scene.float32convert.scaling[]
        is_scaled = !Makie.is_identity_transform(scaling)
        is_scaled && plot.model[] != I && continue
        shift, scale = is_scaled ? (scaling.offset, scaling.scale) : (Vec3d(0), Vec3d(1))
        ends = Float32.(shift[1] .+ scale[1] .* (left, right))
        limits = Desktop.find_limits(screen.drawing, description.plots[id].number, ends...)
        isnothing(limits) && continue
        return (limits .- (shift[1], shift[2], shift[1], shift[2])) ./ (scale[1], scale[2], scale[1], scale[2])
    end
    return nothing
end

# ## Without it

# The same as `limits.wgsl`.
function limits_between(plot, points, ends)
    box = (Inf, Inf, -Inf, -Inf)
    if plot isa Lines
        for i in firstindex(points):(lastindex(points) - 1)
            box = with_segment(box, points[i], points[i + 1], ends)
        end
    elseif plot isa LineSegments
        for i in firstindex(points):2:(lastindex(points) - 1)
            box = with_segment(box, points[i], points[i + 1], ends)
        end
    elseif plot isa Makie.Mesh
        for face in plot.faces[], (i, k) in ((1, 2), (2, 3), (3, 1))
            box = with_segment(box, points[face[i]], points[face[k]], ends)
        end
    else
        for p in points
            box = with_segment(box, p, p, ends)
        end
    end
    return box
end

# The box, made larger for the part of a straight line from `a` to `b` that is between the two values of x.
function with_segment(box, a, b, (left, right))
    ax, ay, bx, by = Float64(a[1]), Float64(a[2]), Float64(b[1]), Float64(b[2])
    isfinite(ax + ay + bx + by) && max(ax, bx) >= left && min(ax, bx) <= right || return box
    s, t = ax == bx ? (0.0, 1.0) : clamp.((left - ax, right - ax) ./ (bx - ax), 0.0, 1.0)
    x1, y1, x2, y2 = ax * (1 - s) + bx * s, ay * (1 - s) + by * s, ax * (1 - t) + bx * t, ay * (1 - t) + by * t
    return (min(box[1], x1, x2), min(box[2], y1, y2), max(box[3], x1, x2), max(box[4], y1, y2))
end
