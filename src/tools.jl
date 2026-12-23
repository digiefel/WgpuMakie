# # The tools of a figure
#
# While the pointer is over a figure in a window or in a page, a bar with a button for each tool shows in its corner:
#
#     ┌───────────────────────────────────┐
#     │ title of the figure     ┌───────┐ │
#     │                         │ ↖ ▢ ⌖ │ │ ◀── drag zooms, drag selects points, tooltips on or off
#     │   ┌──────────────┐      └───────┘ │
#     │   │ ∘   ┌─────┐  │  ┌───────────┐ │
#     │   │   ∘ │ ◉ ◉ │  │  │ 2 points  │ │ ◀── the note: what the user selected, or the tooltip of a point
#     │   │     └─────┘  │  │ x: 3 to 4 │ │
#     │   └──────────────┘  └───────────┘ │
#     └───────────────────────────────────┘
#
# All of this is in scenes of its own, which `describe!` puts over those of the figure. So the figure never changes, and `save`
# and `colorbuffer` draw it without the tools. An event of the user goes to the tools first, and then to Makie, unless a tool
# used it.

"""
A button of the bar: `icon` is its drawing around (0, 0), and `hint` says what it does. `press!` runs when the user presses the
button, and `is_on` tells whether its tool is in use. Both get the [`Tools`](@ref) and the screen.
"""
struct Button
    icon::Vector{Point2f}
    hint::String
    is_on::Function
    press!::Function
end

"The points that the user selected in `axis`: `area` and `points` are places in its scene, and `plots` are pairs of a plot and the
numbers of its selected points."
struct Selection
    axis::Makie.Axis
    area::Rect2d
    points::Vector{Point3d}
    plots::Vector{Pair{AbstractPlot, Vector{Int}}}
end

"The tools of a [`JuliaScreen`](@ref)."
mutable struct Tools
    # The scene with the selection, and in it those of the bar and of the note.
    const scene::Scene
    const bar::Scene
    const note::Scene
    const buttons::Vector{Button}
    # The plots, by what they draw.
    const parts::Dict{Symbol, Any}
    # Whether a drag selects points. Otherwise it goes to Makie, whose axis then zooms.
    selects::Bool
    tooltips::Bool
    # Where the pointer is, in points of the figure, or nothing while it is elsewhere.
    pointer::Union{Nothing, Point2f}
    # Whether the pointer moved since the last look for a point under it.
    moved::Bool
    # Where the user pressed the left button and still holds it, and whether that was on the bar.
    pressed::Union{Nothing, Point2f}
    on_bar::Bool
    # The axis with the rectangle that the user is drawing.
    drags_in::Union{Nothing, Makie.Axis}
    selection::Union{Nothing, Selection}
    # The part of the figure that the user drags: see `moving.jl`.
    move::Union{Nothing, Move}
    # What the drawing of the selection was made for: see `place_selection!`.
    placed::Any
    # The screen with the plot editor that the button opened.
    editor::Any
end

const BUTTON_SIZE = 26
const BAR_GAP = 6
const ACCENT = RGBf(0.16, 0.44, 0.86)
const INK = RGBf(0.25, 0.27, 0.3)
# How far from the pointer a point can be, in points of the figure, to get the tooltip, and how far the tooltip is from it.
const TOOLTIP_REACH = 8
const TOOLTIP_GAP = 14
# The rings show this many of the selected points at most.
const MOST_RINGS = 2048

function Tools(screen)
    scene = Scene(; size = size(screen.scene), clear = false, camera = Makie.campixel!)
    bar, note = map(_ -> Scene(scene; clear = false, camera = Makie.campixel!, visible = false), 1:2)
    buttons = [
        Button(POINTER, "Drag to zoom, drag with the right button to move", (tools, _) -> !tools.selects, (tools, _) -> tools.selects = false),
        Button(RECTANGLE, "Drag to select points", (tools, _) -> tools.selects, (tools, _) -> tools.selects = true),
        Button(CROSS, "Show the values of the point under the pointer", (tools, _) -> tools.tooltips, (tools, _) -> tools.tooltips = !tools.tooltips),
    ]
    can_edit(screen) && push!(buttons, Button(SLIDERS, "Open the plot editor", (tools, _) -> has_editor(tools), toggle_editor!))
    parts = Dict{Symbol, Any}()
    parts[:area] = poly!(scene, rectangle(Rect2f(0, 0, 1, 1)); color = (ACCENT, 0.12), strokecolor = ACCENT, strokewidth = 1, visible = false)
    parts[:rings] = scatter!(scene, Point2f[]; color = :transparent, strokecolor = ACCENT, strokewidth = 1.5, markersize = 11)
    parts[:outlines] = lines!(scene, Point2f[]; color = ACCENT, linewidth = 1.5)
    parts[:handles] = poly!(scene, [rectangle(Rect2f(0, 0, 1, 1))]; color = ACCENT, visible = false)
    parts[:dragged] = poly!(scene, rectangle(Rect2f(0, 0, 1, 1)); color = (ACCENT, 0.25), visible = false)
    plate(scene) = poly!(scene, rounded(Rect2f(0, 0, 9, 9)); color = (:white, 0.94), strokecolor = RGBf(0.78, 0.8, 0.83), strokewidth = 1)
    parts[:bar] = plate(bar)
    parts[:lit] = [poly!(bar, rounded(Rect2f(0, 0, 9, 9)); color = :transparent) for _ in buttons]
    parts[:icons] = [lines!(bar, button.icon; color = INK, linewidth = 1.5) for button in buttons]
    parts[:note] = plate(note)
    parts[:text] = text!(note, [Point2f(0)]; text = [""], fontsize = 12, color = INK, align = (:left, :top), font = :regular)
    return Tools(scene, bar, note, buttons, parts, false, false, nothing, false, nothing, false, nothing, nothing, nothing, nothing, nothing)
end

# Lines around (0, 0), 14 points wide. NaN separates them.
const PEN_UP = Point2f(NaN)
const POINTER = Point2f[(-4, 6), (-4, -5), (-1, -2), (1, -6.5), (3, -5.5), (1, -1.3), (5, -1), (-4, 6), (-4, 4)]
const RECTANGLE = reduce(vcat, [Point2f[a .+ t .* (b .- a), a .+ (t + 0.2) .* (b .- a), PEN_UP] for (a, b) in
    [((-7, -5), (7, -5)), ((7, -5), (7, 5)), ((7, 5), (-7, 5)), ((-7, 5), (-7, -5))] for t in (0, 0.4, 0.8)])
const CROSS = [Point2f[4.5 .* (cos(a), sin(a)) for a in range(0, 2π; length = 25)]; [PEN_UP]
    reduce(vcat, [Point2f[3 .* d, 7 .* d, PEN_UP] for d in ((1, 0), (-1, 0), (0, 1), (0, -1))])]
const SLIDERS = reduce(vcat, [Point2f[(-7, y), (x - 1.8, y), PEN_UP, (x + 1.8, y), (7, y), PEN_UP, (x - 1.8, y - 1.8), (x - 1.8, y + 1.8), (x + 1.8, y + 1.8),
    (x + 1.8, y - 1.8), (x - 1.8, y - 1.8), PEN_UP] for (x, y) in ((3, 4.5), (-3, 0), (1, -4.5))])

# The outline of `area` with round corners.
function rounded(area, radius = 5)
    low, high = minimum(area) .+ radius, maximum(area) .- radius
    centers = ((high[1], high[2], 0), (low[1], high[2], π / 2), (low[1], low[2], π), (high[1], low[2], 3π / 2))
    return Point2f[(x, y) .+ radius .* (cos(start + a), sin(start + a)) for (x, y, start) in centers for a in range(0, π / 2; length = 6)]
end

function rectangle(area)
    low, high = minimum(area), maximum(area)
    return Point2f[low, (high[1], low[2]), high, (low[1], high[2])]
end

# ## The bar

bar_area(tools::Tools) = (count = length(tools.buttons); bar_area(widths(Makie.viewport(tools.scene)[]), count))
bar_area(size, count) = Rect2f(size[1] - count * BUTTON_SIZE - BAR_GAP, size[2] - BUTTON_SIZE - BAR_GAP, count * BUTTON_SIZE, BUTTON_SIZE)
button_area(tools::Tools, i) = Rect2f(minimum(bar_area(tools)) .+ Vec2f((i - 1) * BUTTON_SIZE, 0), Vec2f(BUTTON_SIZE))
function button_at(tools::Tools, place)
    (isnothing(place) || !(place in bar_area(tools))) && return nothing
    return findfirst(i -> place in button_area(tools, i), eachindex(tools.buttons))
end

function show_bar!(tools::Tools, screen)
    show!(tools.bar, !isnothing(tools.pointer))
    isnothing(tools.pointer) && return
    change!(tools.parts[:bar], rounded(bar_area(tools)))
    under = button_at(tools, tools.pointer)
    for (i, button) in pairs(tools.buttons)
        lit, icon = tools.parts[:lit][i], tools.parts[:icons][i]
        area, on = button_area(tools, i), button.is_on(tools, screen)
        change!(lit, rounded(Rect2f(minimum(area) .+ 3, widths(area) .- 6), 4))
        change!(lit; color = Makie.to_color(on ? (ACCENT, 0.16) : i == under ? (INK, 0.1) : :transparent))
        change!(icon, button.icon .+ Ref(Point2f(minimum(area) .+ widths(area) ./ 2)))
        change!(icon; color = Makie.to_color(on ? ACCENT : INK))
    end
    return
end

show!(scene::Scene, visible) = scene.visible[] == visible || (scene.visible[] = visible)
# Change a plot of the tools only when it has to, so that a look at a still figure changes nothing.
change!(plot, points::Vector) = isequal(plot[1][], points) || (plot[1] = points)
change!(plot; attributes...) = foreach(((name, value),) -> plot[name][] == value || (plot[name] = value), pairs(attributes))

# ## The note

# Write `text` in a box. `find_place` gives its lower left corner for the size of the box and that of the figure.
function write_note!(find_place, tools::Tools, text)
    show!(tools.note, !isempty(text))
    isempty(text) && return
    label = tools.parts[:text]
    change!(label; text = [text])
    size = widths(Makie.boundingbox(label, :pixel))[Vec(1, 2)] .+ 14
    room = widths(Makie.viewport(tools.scene)[])
    low = Vec2f(clamp.(find_place(size, room), 4, max.(room .- size .- 4, 4)))
    change!(tools.parts[:note], rounded(Rect2f(low, size)))
    change!(label, [Point2f(low[1] + 7, low[2] + size[2] - 7)])
    return
end

# Beside `place`, on the side with more space, or below an area.
beside(place) = (size, room) -> (place[1] < room[1] / 2 ? place[1] + TOOLTIP_GAP : place[1] - TOOLTIP_GAP - size[1], place[2] + TOOLTIP_GAP - size[2])
below(area) = (size, room) -> (maximum(area)[1] - size[1], minimum(area)[2] - size[2] - BAR_GAP)

function show_note!(tools::Tools, screen)
    (; pointer, selection) = tools
    button = button_at(tools, pointer)
    text, find_place, ring = "", nothing, Point2f[]
    if !isnothing(button)
        text, find_place = tools.buttons[button].hint, below(bar_area(tools))
    elseif tools.tooltips && !isnothing(pointer) && isnothing(tools.pressed)
        text, place = tooltip_at(screen, pointer)
        find_place = beside(place)
        isempty(text) || push!(ring, place)
    end
    if isempty(text) && !isnothing(selection)
        text, find_place = summary_of(selection), below(area_in_figure(selection))
    end
    write_note!(find_place, tools, text)
    ## The ring of the tooltip. With a selection, the rings are around its points.
    isnothing(selection) && change!(tools.parts[:rings], ring)
    return
end

# ## Tooltips

# The text about the point nearest to `pointer`, and where that point is in the figure.
function tooltip_at(screen, pointer)
    ## The tools' own plots are no part of the figure, so `pieces_near` leaves them out.
    for (plot, index) in pieces_near(screen, pointer, TOOLTIP_REACH)
        (haskey(plot, :inspectable) && plot.inspectable[] === false) && continue
        found = nearest_point(plot, index, pointer)
        isnothing(found) && continue
        index, value, place = found
        return point_text(plot, index, value), place
    end
    return "", pointer
end

# The number, the value and the place in the figure of the point that a piece of a plot belongs to. A plot without points, such as a
# heatmap, has the values of its axis under the pointer.
function nearest_point(plot::AbstractPlot, index, pointer)
    scene = Makie.parent_scene(plot)
    Makie.is2d(scene) || return nothing
    place = Makie.to_world(scene, Point2f(pointer .- place_of(scene)[1][1:2]))
    value = Makie.apply_transform(Makie.inverse_transform(Makie.transform_func(plot)), Point2d(place))
    return index, value, pointer
end
nearest_point(plot::Union{Scatter, MeshScatter, Makie.Text}, index, pointer) = nearest_of(plot, (index,), pointer)
nearest_point(plot::Lines, index, pointer) = nearest_of(plot, (index - 1, index, index + 1), pointer)
nearest_point(plot::LineSegments, index, pointer) = (first = index - (index - 1) % 2; nearest_of(plot, (first, first + 1), pointer))
function nearest_of(plot, indices, pointer)
    values = plot.positions[]
    places = [(i, values[i], place_in_figure(plot, values[i])) for i in indices if checkbounds(Bool, values, i) && all(isfinite, values[i])]
    return isempty(places) ? nothing : argmin(found -> norm(found[3] - pointer), places)
end

place_in_figure(plot::AbstractPlot, value) = place_in_figure(Makie.parent_scene(plot), Makie.apply_transform_and_model(plot, value))
function place_in_figure(scene::Scene, place)
    ## `shift_project` leaves out how far a scroll moved the scene.
    moved = Vec2f(place_of(scene)[1][1:2]) .- minimum(Makie.viewport(scene)[])
    return Point2f(Makie.shift_project(scene, Makie.to_ndim(Point3d, place, 0))) .+ moved
end

# What the user gave the plot as `inspector_label`, or else its label and the values of the point.
function point_text(plot, index, value)
    input = haskey(plot.attributes, :inspector_label) ? get(plot.attributes.inputs, :inspector_label, nothing) : nothing
    if !isnothing(input) && Makie.to_value(input.value) !== Makie.automatic
        ## The user can have written the function after the task started that shows the windows.
        text = try
            string(Base.invokelatest(plot.inspector_label[], plot, index, value))
        catch error
            @error "The `inspector_label` of a plot failed" exception = (error, catch_backtrace()) maxlog = 1 _id = objectid(plot)
            ""
        end
        isempty(text) || return text
    end
    (; label, xlabel, ylabel, zlabel) = point_labels(plot)
    count = Makie.is2d(Makie.parent_scene(plot)) ? 2 : length(value)
    values = ["$name: $(short(number))" for (name, number) in zip((xlabel, ylabel, zlabel), value[1:count])]
    return join(isempty(label) ? values : [label; values], "\n")
end
# A number with 4 digits, or all digits of a whole number.
function short(number)
    number = Float64(number)
    rounded = isinteger(number) ? number : round(number; sigdigits = 4)
    return isinteger(rounded) && abs(rounded) < 1.0e15 ? string(Int(rounded)) : string(rounded)
end

# ## The selection by a rectangle

# The axis of the figure at `place`.
function axis_at(screen, place)
    isnothing(screen.figure) && return nothing
    axes = filter(block -> block isa Makie.Axis && block.scene.visible[] && place in Rect2f(place_of(block.scene)[2]...), screen.figure.content)
    return isempty(axes) ? nothing : axes[end]
end
place_in_axis(axis, place) = Point2d(Makie.to_world(axis.scene, Point2f(place .- place_of(axis.scene)[1][1:2])))
between(a, b) = Rect2d(min.(a, b), abs.(b .- a))

function select!(tools::Tools, screen, axis, area)
    points, plots = Point3d[], Pair{AbstractPlot, Vector{Int}}[]
    foreach(plot -> add_points!(points, plots, plot, area), axis.scene.plots)
    ## A line with markers has each of its points in two plots.
    tools.selection = Selection(axis, area, unique!(points), plots)
    tell_editor(screen, tools.selection)
    return
end
function select!(tools::Tools, screen, ::Nothing)
    isnothing(tools.selection) || tell_editor(screen, nothing)
    tools.selection = nothing
    return
end

# Collect the points in `area` of the plots that draw markers or a line.
add_points!(points, plots, plot::AbstractPlot, area) = foreach(child -> add_points!(points, plots, child, area), plot.plots)
function add_points!(points, plots, plot::Union{Scatter, Lines}, area)
    is_free = plot.visible[] && plot.space[] === :data && !(haskey(plot, :inspectable) && plot.inspectable[] === false)
    is_free || return
    places = Makie.apply_transform_and_model(plot, plot.positions[])
    inside = findall(place -> all(minimum(area) .<= place[Vec(1, 2)] .<= maximum(area)), places)
    isempty(inside) && return
    push!(plots, plot => inside)
    append!(points, Makie.to_ndim.(Point3d, places[inside], 0))
    return
end

# The area in the units of the axis.
function limits_of(selection::Selection)
    back = Makie.inverse_transform(Makie.transform_func(selection.axis.scene))
    return between(Point2d(Makie.apply_transform(back, minimum(selection.area))), Point2d(Makie.apply_transform(back, maximum(selection.area))))
end
function summary_of(selection::Selection)
    count = length(selection.points)
    lines = ["$count $(count == 1 ? "point" : "points")"]
    if count > 0
        back = Makie.inverse_transform(Makie.transform_func(selection.axis.scene))
        values = Makie.apply_transform(back, selection.points)
        (; xlabel, ylabel) = point_labels(first(selection.plots)[1])
        append!(lines, ["$name: $(join(unique(short.(extrema(value -> value[i], values))), " to "))" for (i, name) in enumerate((xlabel, ylabel))])
    end
    return join(lines, "\n")
end
area_in_figure(selection::Selection) = Rect2f(between(place_in_figure.(Ref(selection.axis.scene), (minimum(selection.area), maximum(selection.area)))...))

# Draw the selection where its axis shows it now, if the axis has changed.
function place_selection!(tools::Tools)
    area, rings = tools.parts[:area], tools.parts[:rings]
    dragged = !isnothing(tools.drags_in) && !isnothing(tools.pressed) && !isnothing(tools.pointer)
    if dragged
        place = place_of(tools.drags_in.scene)[2]
        low, high = Point2f(place[1:2]), Point2f(place[1:2]) .+ Point2f(place[3:4])
        change!(area, rectangle(between(tools.pressed, clamp.(tools.pointer, low, high))))
        change!(area; visible = true)
        tools.placed = nothing
        return
    end
    selection = tools.selection
    isnothing(selection) && return change!(area; visible = false)
    scene = selection.axis.scene
    now = (selection, scene.camera.projectionview[], place_of(scene))
    now == tools.placed && return
    tools.placed = now
    shown = Rect2f(now[3][2]...)
    part = intersect(area_in_figure(selection), shown)
    change!(area; visible = all(widths(part) .> 0))
    all(widths(part) .> 0) && change!(area, rectangle(part))
    many = Iterators.take(selection.points, MOST_RINGS)
    change!(rings, Point2f[place for place in Iterators.map(point -> place_in_figure(scene, point), many) if place in shown])
    return
end

# Draw what the user can drag under the pointer, or the drag and where all blocks go with it.
function show_move!(tools::Tools, screen)
    (; pointer, move) = tools
    outlines, handles, dragged = Rect2f[], Rect2f[], nothing
    if !isnothing(move) && move.has_moved && !isnothing(pointer)
        move!(move, screen, pointer)
        outlines, dragged = move.boxes, grab_box(move.grab, move.from, pointer)
    elseif !tools.selects && !isnothing(pointer) && isnothing(tools.pressed) && isnothing(button_at(tools, pointer))
        outlines, handles = marks_of(read_layout(screen), pointer)
    end
    change!(tools.parts[:outlines], reduce(vcat, [[rectangle(box); [minimum(box), PEN_UP]] for box in outlines]; init = Point2f[]))
    change!(tools.parts[:handles]; visible = !isempty(handles))
    isempty(handles) || change!(tools.parts[:handles], rectangle.(handles))
    change!(tools.parts[:dragged]; visible = !isnothing(dragged))
    isnothing(dragged) || change!(tools.parts[:dragged], rectangle(dragged))
    return
end

# ## The plot editor of Grafico

"Whether the user can open a plot editor for the figure of `screen`. The extension for Grafico says yes for a figure in a window."
can_edit(screen) = !isnothing(screen.figure) && screen.window isa Desktop.Window && has_plot_editor(screen.figure)
has_plot_editor(figure) = false
"Open the plot editor of a figure in a window of its own. The extension for Grafico does it."
function open_plot_editor end

has_editor(tools::Tools) = !isnothing(tools.editor) && isopen(tools.editor)
function toggle_editor!(tools::Tools, screen)
    has_editor(tools) && return close(tools.editor)
    figure = screen.figure
    ## Making the editor takes a moment, in which the figure goes on.
    Desktop.start_on_main_thread(() -> tools.editor = Base.invokelatest(open_plot_editor, figure))
    return
end

function tell_editor(screen, selection)
    editor = _editor(screen)
    isnothing(editor) && return
    command = Dict{String, Any}("cmd" => "select_brush", "rect" => nothing)
    if !isnothing(selection)
        area = limits_of(selection)
        command["rect"] = (minimum(area)..., maximum(area)...)
        command["axis_id"] = objectid(selection.axis)
        command["plots"] = [(objectid(plot), indices) for (plot, indices) in selection.plots]
    end
    Base.invokelatest(editor, command)
    return
end
# A click on a point selects it in the editor, and a click beside all points selects nothing.
function click!(screen, place)
    editor = _editor(screen)
    isnothing(editor) && return
    found = iterate(pieces_near(screen, place, TOOLTIP_REACH))
    plot, index = isnothing(found) ? (nothing, nothing) : found[1]
    Base.invokelatest(editor, Dict{String, Any}("cmd" => "select", "plot_id" => isnothing(plot) ? nothing : objectid(plot), "index" => index))
    return
end

# ## What the user does

"Give an event to the tools. The answer tells whether a tool used it, so that Makie doesn't get it."
use!(tools::Tools, screen, event) = false
function use!(tools::Tools, screen, event::Desktop.Entered)
    event.inside || (tools.pointer = nothing)
    return false
end
function use!(tools::Tools, screen, event::Desktop.Moved)
    tools.pointer = Point2f(event.x / screen.window.scale, (screen.window.height - event.y) / screen.window.scale)
    tools.moved = true
    isnothing(tools.move) || move!(tools.move, screen, tools.pointer)
    return tools.on_bar
end
function use!(tools::Tools, screen, event::Desktop.ButtonPressed)
    (event.button == Int(Makie.Mouse.left) && !isnothing(tools.pointer)) || return false
    tools.moved = true
    return event.pressed ? press!(tools, screen, tools.pointer) : release!(tools, screen, tools.pointer)
end
function use!(tools::Tools, screen, event::Desktop.KeyPressed)
    is_escape = event.key == Int(Keyboard.escape) && (tools.selects || !isnothing(tools.selection) || !isnothing(tools.move))
    is_escape || return false
    if !isnothing(tools.move)
        tools.move = tools.pressed = nothing
        tools.moved = true
        return true
    end
    select!(tools, screen, nothing)
    tools.selects, tools.drags_in, tools.pressed = false, nothing, nothing
    return true
end

function press!(tools::Tools, screen, place)
    tools.pressed = place
    button = button_at(tools, place)
    tools.on_bar = !isnothing(button)
    if tools.on_bar
        tools.buttons[button].press!(tools, screen)
        return true
    end
    if tools.selects
        tools.drags_in = axis_at(screen, place)
        return !isnothing(tools.drags_in)
    end
    layout = read_layout(screen)
    grab = grab_at(layout, place)
    isnothing(grab) || (tools.move = Move(grab, place, layout))
    return !isnothing(grab)
end
function release!(tools::Tools, screen, place)
    from, axis, on_bar = tools.pressed, tools.drags_in, tools.on_bar
    tools.pressed, tools.drags_in, tools.on_bar = nothing, nothing, false
    (on_bar || isnothing(from)) && return on_bar
    if !isnothing(tools.move)
        move, tools.move = tools.move, nothing
        move.has_moved && return (drop!(move, screen); true)
        ## A click, such as on an entry of a legend, is for Makie, which has not heard of the press yet.
        take_event!(screen, Makie.events(screen.scene), Desktop.ButtonPressed(Int(Makie.Mouse.left), true))
        return false
    end
    is_click = norm(place - from) < 4
    if isnothing(axis)
        is_click && click!(screen, place)
        return false
    end
    if is_click
        select!(tools, screen, nothing)
    else
        select!(tools, screen, axis, between(place_in_axis(axis, from), place_in_axis(axis, place)))
    end
    return true
end

# ## Each picture

# Bring the tools up to date before the library hears of the changes.
function update_tools!(tools::Tools, screen)
    area = Makie.Rect2i(0, 0, size(screen.scene)...)
    Makie.viewport(tools.scene)[] == area || (Makie.viewport(tools.scene)[] = area)
    show_bar!(tools, screen)
    place_selection!(tools)
    if tools.moved || isnothing(tools.pointer) || !isnothing(tools.selection)
        tools.moved = false
        show_move!(tools, screen)
        show_note!(tools, screen)
    end
    return
end

is_of(::Nothing, plot) = false
is_of(tools::Tools, plot) = Makie.root(Makie.parent_scene(plot)) === tools.scene

# Call `draw` while the tools are hidden.
without_tools(draw, ::Nothing) = draw()
function without_tools(draw, tools::Tools)
    scenes = filter(scene -> scene.visible[], (tools.scene, tools.bar, tools.note))
    foreach(scene -> show!(scene, false), scenes)
    try
        return draw()
    finally
        foreach(scene -> show!(scene, true), scenes)
    end
end
