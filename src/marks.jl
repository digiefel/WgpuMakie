# # Text and shapes that the user adds
#
# The button with a plus opens a menu. The user picks what to add and draws it in an axis:
#
#     ┌─────────────────┐
#     │ Text            │   a click, and then the user types the text
#     │ Arrow           │   a drag from the start to the point
#     │ Callout         │   a drag from the text to what it is about
#     │ Vertical span   │   a drag over the values
#     │ …               │
#     └─────────────────┘
#
# What the user adds is a line of code, which Grafico's editor runs and keeps: in a figure from `@plot`, a line of the plot, and in
# another one, a call of Makie such as `text!(ax, 3.1, 0.5; text = "Note")`. The editor also says which points of it can move, its
# *handles*, such as the two ends of an arrow. The viewer draws a dot at each, which the user drags.

"""
Something that the user can add. `title` is its name in the menu, and `shape` what the user draws: a `:point`, a `:line` or a
`:rectangle`. `dims` are the directions in which it has a place, 1 for x and 2 for y. `code(drawn, in_plot)` gives the line of code
for a [`Drawn`](@ref). `in_plot` says whether the figure is from `@plot`.
"""
struct NewMark
    title::String
    shape::Symbol
    dims::Tuple{Vararg{Int}}
    code::Function
end

"What the user drew, on the axes and as code: each field has a number for x and one for y, such as `(\"2.13\", \"0.4\")`."
struct Drawn
    first::NTuple{2, String}
    last::NTuple{2, String}
    # From the first to the last place.
    offset::NTuple{2, String}
    low::NTuple{2, String}
    high::NTuple{2, String}
    middle::NTuple{2, String}
    size::NTuple{2, String}
end
function Drawn(axis, from, to)
    a, b = value_at(axis, from), value_at(axis, to)
    ## A number has as many digits as a tenth of a pixel needs, so more on an axis from 10,000,000 to 10,000,005 than on one from
    ## 0 to 5. On a log axis, a pixel is not the same everywhere.
    digits(place, value) = map(step -> step > 0 && isfinite(step) ? 1 + ceil(Int, -log10(step)) : 6, abs.(value_at(axis, place .+ 1) .- value))
    at_a, at_b = digits(from, a), digits(to, b)
    code(values, digits) = Tuple(string(round(value; digits = count) + 0.0) for (value, count) in zip(values, digits))
    finest = max.(at_a, at_b)
    a_is_low = a .<= b
    low, high = ifelse.(a_is_low, a, b), ifelse.(a_is_low, b, a)
    return Drawn(code(a, at_a), code(b, at_b), code(b .- a, finest), code(low, ifelse.(a_is_low, at_a, at_b)), code(high, ifelse.(a_is_low, at_b, at_a)),
        code((a .+ b) ./ 2, finest), code(high .- low, finest))
end

const FAINT = "color = (:gray50, 0.2)"
const WITH_ARROW = "labelspace = :data, style = Ann.Styles.LineArrow()"

const NEW_MARKS = [
    NewMark("Text", :point, (1, 2), function (drawn, in_plot)
        x, y = drawn.last
        return in_plot ? """T($x, $y) * visual(Makie.Text, 0, 0; text = "Note")""" : """text!(ax, $x, $y; text = "Note")"""
    end),
    NewMark("Arrow", :line, (1, 2), function (drawn, in_plot)
        (x, y), (u, v), (dx, dy) = drawn.first, drawn.last, drawn.offset
        ## `R(0) *` makes the arrow a mark of Grafico, whose two ends can move.
        return in_plot ? "R(0) * visual(Arrows2D, $x, $y, $dx, $dy)" : "annotation!(ax, $x, $y, $u, $v; $WITH_ARROW)"
    end),
    NewMark("Callout", :line, (1, 2), function (drawn, in_plot)
        (x, y), (u, v), (dx, dy) = drawn.first, drawn.last, drawn.offset
        return in_plot ? """T($x, $y) * (visual(Makie.Text, 0, 0; text = "Note") + visual(Arrows2D, 0, 0, $dx, $dy))""" :
            """annotation!(ax, $x, $y, $u, $v; text = "Note", $WITH_ARROW)"""
    end),
    NewMark("Vertical span", :rectangle, (1,), (drawn, in_plot) -> in_plot ? "visual(VSpan, $(drawn.low[1]), $(drawn.high[1]); $FAINT)" :
        "vspan!(ax, $(drawn.low[1]), $(drawn.high[1]); $FAINT)"),
    NewMark("Horizontal span", :rectangle, (2,), (drawn, in_plot) -> in_plot ? "visual(HSpan, $(drawn.low[2]), $(drawn.high[2]); $FAINT)" :
        "hspan!(ax, $(drawn.low[2]), $(drawn.high[2]); $FAINT)"),
    NewMark("Rectangle", :rectangle, (1, 2), function (drawn, in_plot)
        (x, y), (w, h) = in_plot ? drawn.middle : drawn.low, drawn.size
        return in_plot ? "T($x, $y) * visual(RectMark; w = $w, h = $h, $FAINT)" : "poly!(ax, Rect2d($x, $y, $w, $h); $FAINT)"
    end),
    NewMark("Horizontal line", :point, (2,), (drawn, in_plot) -> in_plot ? "visual(HLines, $(drawn.last[2]))" : "hlines!(ax, $(drawn.last[2]))"),
    NewMark("Vertical line", :point, (1,), (drawn, in_plot) -> in_plot ? "visual(VLines, $(drawn.last[1]))" : "vlines!(ax, $(drawn.last[1]))"),
]
# An axis inside the plot that shows the rectangle larger. Only a figure from `@plot` can have one.
# TODO: insets in other figures.
const INSET = NewMark("Zoom inset", :rectangle, (1, 2), (drawn, in_plot) -> "")

# Whether an axis takes numbers in the directions of `mark`. For an axis with dates or with units, Makie refuses a number.
# TODO: write a date or a quantity in the code instead.
fits(mark::NewMark, axis) = all(dim -> axis.scene.conversions[dim] isa Union{Nothing, Makie.NoDimConversion}, mark.dims)

# What the editor says about the figure. Grafico keeps it up to date while something listens to it.
function follow_editor!(tools, screen)
    editor = _editor(screen)
    (isnothing(editor) || !isnothing(tools.follows)) && return
    tools.follows = Makie.on(editor.state) do state
        tools.known, tools.moved = state, true
        ## The note and the handles can change without the figure.
        mark!(screen.description)
    end
    tools.known, tools.moved = Base.invokelatest(editor, Dict{String, Any}("cmd" => "read_state")), true
    return
end
unfollow!(::Nothing) = nothing
unfollow!(tools) = isnothing(tools.follows) || Makie.off(tools.follows)

is_from_plot(tools) = get(tools.known, "has_grafico", false) === true
new_marks(tools) = is_from_plot(tools) ? [NEW_MARKS; INSET] : NEW_MARKS
added_marks(tools) = get(tools.known, "marks", Any[])

# Let the editor make a change. If it fails, the figure stays as it was, and the note says so until the next press of a button. Grafico
# refuses a number on an axis of an `@plot` with dates.
function edit!(tools, screen, command)
    Base.invokelatest(_editor(screen), command)
    fault = get(tools.known, "error", nothing)
    (isnothing(fault) || isempty(fault)) && return
    @warn "The figure could not be changed" fault
    tools.refusal = "The plot can't take this, for example because an axis has dates"
    return
end

# The place in an axis, in its units, for a place in the figure.
function value_at(axis, place)
    back = Makie.inverse_transform(Makie.transform_func(axis.scene))
    return Point2d(Makie.apply_transform(back, place_in_axis(axis, place)))
end

# Add what the user drew from `from` to `to`, and return its number, or nothing.
function add!(tools, screen, mark::NewMark, axis, from, to)
    (mark.shape === :point || norm(to - from) >= 4) || return nothing
    if mark === INSET
        a, b = value_at(axis, from), value_at(axis, to)
        limits(i) = collect(minmax(a[i], b[i]))
        edit!(tools, screen, Dict{String, Any}("cmd" => "add_inset", "axis_id" => objectid(axis), "bbox" => inset_place(screen, axis),
            "xlimits" => limits(1), "ylimits" => limits(2)))
        return nothing
    end
    before = Set(known["id"] for known in added_marks(tools))
    edit!(tools, screen, Dict{String, Any}("cmd" => "add_mark", "axis_id" => objectid(axis), "code" => mark.code(Drawn(axis, from, to), is_from_plot(tools))))
    added = findlast(known -> !(known["id"] in before), added_marks(tools))
    return isnothing(added) ? nothing : added_marks(tools)[added]["id"]
end

# Where a new inset goes in its axis, as parts of its width and height: the upper right, or the upper left if a legend is there.
function inset_place(screen, axis)
    area = Rect2f(place_of(axis.scene)[2]...)
    right = Rect2f(minimum(area) .+ (0.56f0, 0.56f0) .* widths(area), 0.39f0 .* widths(area))
    is_taken = any(block -> block.kind === :legend && all(widths(intersect(block.box, right)) .> 0), read_layout(screen).blocks)
    return is_taken ? [0.06, 0.45, 0.56, 0.95] : [0.56, 0.95, 0.56, 0.95]
end

# ## Moving them

"A point of something that the user added, at `place` in the figure. `x` and `y` say whether the point moves in that direction and, if
so, whether its number is a part of the axis (`true`) or a value on it (`false`)."
struct Handle
    mark::Int
    name::String
    axis::Makie.Axis
    place::Point2f
    x::Union{Nothing, Bool}
    y::Union{Nothing, Bool}
    # The line of code.
    code::String
end

function read_handles(tools, screen)
    handles = Handle[]
    (isnothing(screen.figure) || isempty(added_marks(tools))) && return handles
    axes = filter(block -> block isa Makie.Axis, screen.figure.content)
    for mark in added_marks(tools)
        mark["visible"] || continue
        found = findfirst(axis -> objectid(axis) == mark["axis_id"], axes)
        isnothing(found) && continue
        axis = axes[found]
        area, limits = Rect2f(place_of(axis.scene)[1]...), axis.finallimits[]
        for handle in mark["handles"]
            ends = (handle["x"], handle["y"])
            middle = minimum(limits) .+ widths(limits) ./ 2
            value = Point2d(ntuple(i -> isnothing(ends[i]) || ends[i][2] ? middle[i] : ends[i][1], 2))
            at_value = place_in_figure(axis.scene, Makie.apply_transform(Makie.transform_func(axis.scene), value))
            place = Point2f(ntuple(i -> !isnothing(ends[i]) && ends[i][2] ? minimum(area)[i] + ends[i][1] * widths(area)[i] : at_value[i], 2))
            ## An inset can cover the place.
            all(isfinite, place) && axis_at(screen, place) in (axis, nothing) && push!(handles, Handle(mark["id"], handle["name"], axis, place, map(coordinate -> isnothing(coordinate) ? nothing : coordinate[2], ends)..., mark["code"]))
        end
    end
    return handles
end

"A drag of a handle. A label of Grafico goes to a corner of its axis when the pointer is near one, and stays there while the axis zooms."
struct MoveHandle <: Grab
    handle::Handle
    is_label::Bool
end
MoveHandle(handle::Handle) = MoveHandle(handle, handle.name == "place" && startswith(handle.code, "T(") && occursin("visual(Makie.Text,", handle.code) && !occursin("Arrows2D", handle.code))

const CORNERS = [Point2f(x, y) for x in (0.03, 0.97) for y in (0.97, 0.03)]
const SNAP_REACH = 24
function corner_near(grab::MoveHandle, place)
    grab.is_label || return nothing
    area = Rect2f(place_of(grab.handle.axis.scene)[1]...)
    found = findfirst(corner -> norm(minimum(area) .+ corner .* widths(area) .- place) <= SNAP_REACH, CORNERS)
    return isnothing(found) ? nothing : CORNERS[found]
end

function grab_box(grab::MoveHandle, from, to)
    corner = corner_near(grab, to)
    area = Rect2f(place_of(grab.handle.axis.scene)[1]...)
    place = isnothing(corner) ? to : minimum(area) .+ corner .* widths(area)
    ## A line that is not free in one direction stays there.
    place = Point2f(isnothing(grab.handle.x) ? grab.handle.place[1] : place[1], isnothing(grab.handle.y) ? grab.handle.place[2] : place[2])
    return Rect2f(place .- 6, Vec2f(12))
end
function command_of(grab::MoveHandle, layout::Layout, from, to)
    (; handle) = grab
    command = Dict{String, Any}("cmd" => "move_mark", "id" => handle.mark, "handle" => handle.name)
    corner = corner_near(grab, to)
    if !isnothing(corner)
        return merge!(command, Dict("x" => Float64(corner[1]), "y" => Float64(corner[2]), "relative" => true))
    end
    area, value = Rect2f(place_of(handle.axis.scene)[1]...), value_at(handle.axis, to)
    part = (to .- minimum(area)) ./ widths(area)
    is_part = grab.is_label ? (false, false) : (handle.x, handle.y)
    x, y = ntuple(i -> isnothing(is_part[i]) ? nothing : is_part[i] ? Float64(part[i]) : value[i], 2)
    grab.is_label && (command["relative"] = false)
    return merge!(command, Dict("x" => x, "y" => y))
end
boxes_after(grab::MoveHandle, screen, layout::Layout, command) = Rect2f[]

# ## Writing text

"The text of something that the user added, while the user types it. `place` is where it is in the figure."
mutable struct Typing
    const mark::Int
    const place::Point2f
    text::String
end

# The text in a line of code, and where its string is in there.
const TEXT_IN_CODE = r"text = \"((?:[^\"\\]|\\.)*)\""
function text_of(code)
    found = match(TEXT_IN_CODE, code)
    return isnothing(found) ? nothing : unescape_string(replace(found[1], "\\\$" => "\$"))
end
with_text(code, text) = replace(code, TEXT_IN_CODE => _ -> "text = " * repr(text); count = 1)

# The text at `place`. Its handle is at its left end or in its middle.
function text_at(handles, place)
    for handle in handles
        text = handle.name == "place" ? text_of(handle.code) : nothing
        isnothing(text) && continue
        right = 8.5 * max(length(text), 4) + 16
        -right / 2 <= place[1] - handle.place[1] <= right && abs(place[2] - handle.place[2]) <= 18 && return Typing(handle.mark, handle.place, text)
    end
    return nothing
end
function start_typing(tools, screen, mark)
    handles = read_handles(tools, screen)
    found = findfirst(handle -> handle.mark == mark && handle.name == "place" && !isnothing(text_of(handle.code)), handles)
    return isnothing(found) ? nothing : Typing(mark, handles[found].place, text_of(handles[found].code))
end

function finish!(typing::Typing, tools, screen)
    found = findfirst(mark -> mark["id"] == typing.mark, added_marks(tools))
    isnothing(found) && return
    code = added_marks(tools)[found]["code"]
    (isempty(typing.text) || text_of(code) == typing.text) && return
    edit!(tools, screen, Dict{String, Any}("cmd" => "set_mark", "id" => typing.mark, "code" => with_text(code, typing.text)))
    return
end
