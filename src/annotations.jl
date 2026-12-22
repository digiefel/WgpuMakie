# The annotations that the editor adds to a figure without an `@plot`. Each one is the Makie line
# that draws it, such as `text!(ax, 3.1, 0.5; text = "Note")`, where `ax` is its axis. The editor
# shows the line as the code of a mark. A hidden annotation has `nothing` as `plot`.

mutable struct AnnotationLine
    const id::UInt32
    const axis::Makie.AbstractAxis
    code::Expr
    plot::Union{Nothing, Makie.AbstractPlot}
end

# How many numbers the line of an annotation has, and the points that the editor drags: their names,
# and the places of their x and y among these numbers. A point has `nothing` on an axis along which
# it does not move.
# TODO: handles that resize a rectangle.
const ANNOTATION_HANDLES = Dict(
    :text! => (2, [("place", 1, 2)]),
    :annotation! => (4, [("place", 1, 2), ("target", 3, 4)]),
    :vlines! => (1, [("place", 1, nothing)]),
    :hlines! => (1, [("place", nothing, 1)]),
    :vspan! => (2, [("start", 1, nothing), ("stop", 2, nothing)]),
    :hspan! => (2, [("start", nothing, 1), ("stop", nothing, 2)]),
    :poly! => (4, [("place", 1, 2)]),
)

# The numbers of a line in order, also those in calls such as `Rect2d(x, y, w, h)`, each as an
# expression and the place of the number among its arguments.
function _numbers(code::Expr)
    numbers = Tuple{Expr, Int}[]
    for (i, arg) in enumerate(code.args)
        arg isa Real && push!(numbers, (code, i))
        Meta.isexpr(arg, :call) && append!(numbers, _numbers(arg))
    end
    return numbers
end

# The handles of a line. A line with other arguments than numbers, such as `vlines!(ax, pi)`, has none.
function _annotation_handles(code::Expr)
    count, handles = get(ANNOTATION_HANDLES, code.args[1], (0, []))
    return length(_numbers(code)) == count ? handles : []
end

# Draw a line in its axis. The axis keeps its limits, which a new plot otherwise resets.
function _draw_annotation(axis, code)
    example = "An annotation is a line that draws one plot, such as `text!(ax, 1, 2; text = \"Note\")`."
    Meta.isexpr(code, :call) || error(example)
    limits = axis.targetlimits[]
    plot = Base.invokelatest(Core.eval, Makie, :(let ax = $axis
        $code
    end))
    plot isa Makie.AbstractPlot || error(example)
    axis.targetlimits[] = limits
    return plot
end

function _redraw_annotation!(annotation::AnnotationLine, code; visible = !isnothing(annotation.plot))
    plot = visible ? _draw_annotation(annotation.axis, code) : nothing
    isnothing(annotation.plot) || delete!(annotation.axis, annotation.plot)
    annotation.code, annotation.plot = code, plot
    return nothing
end

function _find_annotation(screen, id)
    i = findfirst(a -> a.id == id, screen.annotations)
    isnothing(i) && error("The figure no longer has this annotation.")
    return screen.annotations[i]
end

# Give the figure the annotations `saved`: each one with its code and whether it shows.
function _restore_annotations!(screen, saved)
    for line in screen.annotations
        any(entry -> entry[1] === line, saved) || _redraw_annotation!(line, line.code; visible = false)
    end
    for (line, code, visible) in saved
        (line.code == code && visible == !isnothing(line.plot)) || _redraw_annotation!(line, code; visible)
    end
    copy!(screen.annotations, [line for (line, _, _) in saved])
    return nothing
end

# Apply an editor command to the annotations of a figure.
function _edit_annotations!(screen, kind::String, cmd)
    if kind == "add_mark"
        axis = screen.id_to_axis[UInt64(cmd["axis_id"])]
        code = Meta.parse(string(cmd["code"]))
        id = maximum(a -> a.id, screen.annotations; init = UInt32(0)) + UInt32(1)
        push!(screen.annotations, AnnotationLine(id, axis, code, _draw_annotation(axis, code)))
    elseif kind == "set_mark"
        _redraw_annotation!(_find_annotation(screen, cmd["id"]), Meta.parse(string(cmd["code"])))
    elseif kind == "move_mark"
        annotation = _find_annotation(screen, cmd["id"])
        code = copy(annotation.code)
        numbers = _numbers(code)
        _, x, y = only(filter(h -> h[1] == cmd["handle"], _annotation_handles(code)))
        for (place, value) in ((x, cmd["x"]), (y, cmd["y"]))
            (isnothing(place) || isnothing(value)) && continue
            call, i = numbers[place]
            call.args[i] = round(Float64(value); sigdigits = 6)
        end
        _redraw_annotation!(annotation, code)
    elseif kind == "set_layer_visible"
        annotation = _find_annotation(screen, cmd["layer_id"])
        _redraw_annotation!(annotation, annotation.code; visible = Bool(cmd["visible"]))
    elseif kind == "remove_layer"
        annotation = _find_annotation(screen, cmd["layer_id"])
        _redraw_annotation!(annotation, annotation.code; visible = false)
        filter!(a -> a !== annotation, screen.annotations)
    end
    return nothing
end

# The annotations as the editor lists them, without those that the user's code has deleted.
function _serialize_annotations(screen)
    filter!(a -> isnothing(a.plot) || any(p -> p === a.plot, a.axis.scene.plots), screen.annotations)
    return map(screen.annotations) do a
        values = [call.args[i] for (call, i) in _numbers(a.code)]
        coordinate(place) = isnothing(place) ? nothing : Any[Float64(values[place]), false]
        Dict{String, Any}(
            "id" => a.id,
            "code" => string(a.code),
            "visible" => !isnothing(a.plot),
            "axis_id" => UInt64(objectid(a.axis)),
            "handles" => Any[
                Dict{String, Any}("name" => name, "x" => coordinate(x), "y" => coordinate(y))
                for (name, x, y) in _annotation_handles(a.code)
            ],
        )
    end
end
