# # The tools of a figure
#
# While the pointer is over a figure in a window or in a browser, a bar with a button for each tool shows in its corner:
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

"The tools of a [`Screen`](@ref)."
mutable struct Tools
    # The scene with the selection, and in it those of the bar and of the note.
    const scene::Scene
    const bar::Scene
    const note::Scene
    const menu::Scene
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
    # What the user adds with the next click or drag, whether the menu to choose it is open, and the text that the user types: see
    # `marks.jl`.
    adds::Union{Nothing, NewMark}
    menu_is_open::Bool
    typing::Union{Nothing, Typing}
    # Why the last change was not possible.
    refusal::String
    # When and where the last click was, to notice a double click.
    last_click::Tuple{Float64, Point2f}
    # What Grafico's editor says about the figure, and the observer that hears of it.
    known::Dict{String, Any}
    follows::Any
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
    bar, note, menu = map(_ -> Scene(scene; clear = false, camera = Makie.campixel!, visible = false), 1:3)
    buttons = [
        Button(POINTER, "Drag to zoom, drag with the right button to move", (tools, _) -> !tools.selects && isnothing(tools.adds) && !tools.menu_is_open, (tools, _) -> (tools.selects = false; tools.adds = nothing)),
        Button(RECTANGLE, "Drag to select points", (tools, _) -> tools.selects, (tools, _) -> (tools.selects = true; tools.adds = nothing)),
        Button(CROSS, "Show the values of the point under the pointer", (tools, _) -> tools.tooltips, (tools, _) -> tools.tooltips = !tools.tooltips),
    ]
    !isnothing(screen.figure) && can_add(screen.figure) && push!(buttons, Button(PLUS, "Add text or a shape", (tools, _) -> tools.menu_is_open || !isnothing(tools.adds), open_menu!))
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
    parts[:menu] = plate(menu)
    parts[:row] = poly!(menu, rounded(Rect2f(0, 0, 9, 9)); color = (INK, 0.1), visible = false)
    parts[:titles] = text!(menu, [Point2f(0)]; text = [""], fontsize = 12, color = INK, align = (:left, :center), font = :regular)
    parts[:dots] = scatter!(scene, Point2f[]; color = ACCENT, strokecolor = :white, strokewidth = 1.2, markersize = 10)
    return Tools(scene, bar, note, menu, buttons, parts, false, false, nothing, false, nothing, false, nothing, nothing, nothing, nothing, false, nothing, "", (0.0, Point2f(0)), Dict{String, Any}(), nothing, nothing, nothing)
end

# Lines around (0, 0), 14 points wide. NaN separates them.
const PEN_UP = Point2f(NaN)
const POINTER = Point2f[(-4, 6), (-4, -5), (-1, -2), (1, -6.5), (3, -5.5), (1, -1.3), (5, -1), (-4, 6), (-4, 4)]
const RECTANGLE = reduce(vcat, [Point2f[a .+ t .* (b .- a), a .+ (t + 0.2) .* (b .- a), PEN_UP] for (a, b) in
    [((-7, -5), (7, -5)), ((7, -5), (7, 5)), ((7, 5), (-7, 5)), ((-7, 5), (-7, -5))] for t in (0, 0.4, 0.8)])
const CROSS = [Point2f[4.5 .* (cos(a), sin(a)) for a in range(0, 2π; length = 25)]; [PEN_UP]
    reduce(vcat, [Point2f[3 .* d, 7 .* d, PEN_UP] for d in ((1, 0), (-1, 0), (0, 1), (0, -1))])]
const PLUS = Point2f[(-6, 0), (6, 0), PEN_UP, (0, -6), (0, 6)]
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

# ## The menu

const ROW_HEIGHT = 22
const MENU_WIDTH = 124
function menu_area(tools::Tools, screen)
    bar, height = bar_area(tools), ROW_HEIGHT * length(new_marks(tools)) + 8
    return Rect2f(maximum(bar)[1] - MENU_WIDTH, minimum(bar)[2] - BAR_GAP - height, MENU_WIDTH, height)
end
row_area(area, i) = Rect2f(minimum(area)[1] + 4, maximum(area)[2] - 4 - i * ROW_HEIGHT, widths(area)[1] - 8, ROW_HEIGHT)
row_at(tools::Tools, screen, place) = (area = menu_area(tools, screen); findfirst(i -> place in row_area(area, i), eachindex(new_marks(tools))))

function open_menu!(tools::Tools, screen)
    ## Only a figure with an editor can keep what the user adds.
    isnothing(_editor(screen)) && Base.invokelatest(start_editor, screen.figure)
    follow_editor!(tools, screen)
    tools.menu_is_open = !tools.menu_is_open
    tools.selects, tools.adds = false, nothing
    return
end
function show_menu!(tools::Tools, screen)
    is_open = tools.menu_is_open && !isnothing(tools.pointer)
    show!(tools.menu, is_open)
    is_open || return
    area, marks = menu_area(tools, screen), new_marks(tools)
    change!(tools.parts[:menu], rounded(area))
    places = [Point2f(minimum(row_area(area, i))[1] + 6, minimum(row_area(area, i))[2] + ROW_HEIGHT / 2) for i in eachindex(marks)]
    titles = [mark.title for mark in marks]
    label = tools.parts[:titles]
    (label.text[] == titles && label[1][] == places) || Makie.update!(label; arg1 = places, text = titles)
    row = row_at(tools, screen, tools.pointer)
    change!(tools.parts[:row]; visible = !isnothing(row))
    isnothing(row) || change!(tools.parts[:row], rounded(row_area(area, row), 4))
    return
end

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
    if !isnothing(tools.typing)
        text, find_place = tools.typing.text * "|", (size, room) -> tools.typing.place .- (7, 5)
    elseif !isempty(tools.refusal)
        text, find_place = tools.refusal, below(bar_area(tools))
    elseif tools.menu_is_open
        ## The menu is where the note would be.
    elseif !isnothing(tools.adds) && isnothing(button)
        axis = axis_at(screen, tools.pointer)
        text = !isnothing(axis) && !fits(tools.adds, axis) ? "$(tools.adds.title): not on an axis with dates or units" :
            "$(tools.adds.title): $(tools.adds.shape === :point ? "click" : "drag") in a plot"
        find_place = below(bar_area(tools))
    elseif !isnothing(button)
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

# Makie turns this off for the parts of an axis, such as its ticks.
is_inspectable(plot) = !(haskey(plot, :inspectable) && plot.inspectable[] === false)

# The text about the point nearest to `pointer`, and where that point is in the figure.
function tooltip_at(screen, pointer)
    ## The tools' own plots are no part of the figure, so `pieces_near` leaves them out.
    for (plot, index) in pieces_near(screen, pointer, TOOLTIP_REACH)
        is_inspectable(plot) || continue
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

"""
    WgpuMakie.selection(figure) -> Observable

The rectangle that the user drew in `figure` with the tool for selecting: `(; axis, limits)`, its `Axis` and a `Rect2d` in the units of the
axis, or `nothing` without one. All windows of the figure show it, also when code sets it:

```julia
on(WgpuMakie.selection(figure)) do selected
    isnothing(selected) || println(selected.limits)
end
WgpuMakie.selection(figure)[] = (; axis = content(figure[1, 1]), limits = Rect2d(1, 0, 2, 5))    # x from 1 to 3, y from 0 to 5
```
"""
selection(figure::Makie.Figure) = get!(() -> Observable{Any}(nothing), figure.attributes, :selection)

# Show the selection of the figure in the window from now on, also while the pointer is in another window.
function follow_selection!(screen)
    unfollow_selection!(screen)
    (isnothing(screen.figure) || !screen.config.toolbar) && return
    function show(selected)
        isnothing(screen.tools) && isnothing(selected) && return
        isnothing(screen.tools) && (screen.tools = Tools(screen))
        screen.tools.selection, screen.tools.moved = find_points(selected), true
        mark!(screen.description)
        return
    end
    screen.follows_selection = Makie.on(show, selection(screen.figure))
    show(selection(screen.figure)[])
    return
end
unfollow_selection!(screen) = (isnothing(screen.follows_selection) || Makie.off(screen.follows_selection); screen.follows_selection = nothing)
find_points(::Nothing) = nothing
function find_points((; axis, limits))
    forth = Makie.transform_func(axis.scene)
    area = between(Point2d(Makie.apply_transform(forth, minimum(limits))), Point2d(Makie.apply_transform(forth, maximum(limits))))
    points, plots = Point3d[], Pair{AbstractPlot, Vector{Int}}[]
    foreach(plot -> add_points!(points, plots, plot, area), axis.scene.plots)
    ## A line with markers has each of its points in two plots.
    return Selection(axis, area, unique!(points), plots)
end

# The user selects what is in the part `area` of the scene of `axis`, or nothing.
function select!(tools::Tools, screen, axis, area)
    selection(screen.figure)[] = (; axis, limits = limits_of(axis, area))
    tell_editor(screen, tools.selection)
    return
end
function select!(tools::Tools, screen, ::Nothing)
    isnothing(tools.selection) && return
    selection(screen.figure)[] = nothing
    tell_editor(screen, nothing)
    return
end

# Collect the points in `area` of the plots that draw markers or a line.
add_points!(points, plots, plot::AbstractPlot, area) = foreach(child -> add_points!(points, plots, child, area), plot.plots)
function add_points!(points, plots, plot::Union{Scatter, Lines}, area)
    is_free = plot.visible[] && plot.space[] === :data && is_inspectable(plot)
    is_free || return
    places = Makie.apply_transform_and_model(plot, plot.positions[])
    inside = findall(place -> all(minimum(area) .<= place[Vec(1, 2)] .<= maximum(area)), places)
    isempty(inside) && return
    push!(plots, plot => inside)
    append!(points, Makie.to_ndim.(Point3d, places[inside], 0))
    return
end

# The area in the units of the axis.
function limits_of(axis, area)
    back = Makie.inverse_transform(Makie.transform_func(axis.scene))
    return between(Point2d(Makie.apply_transform(back, minimum(area))), Point2d(Makie.apply_transform(back, maximum(area))))
end
function summary_of(selection::Selection)
    count = length(selection.points)
    ## Such as over a histogram, whose bars have no points.
    if count == 0
        limits = limits_of(selection.axis, selection.area)
        return join(["$name: $(short(minimum(limits)[i])) to $(short(maximum(limits)[i]))" for (i, name) in enumerate(("x", "y"))], "\n")
    end
    lines = ["$count $(count == 1 ? "point" : "points")"]
    back = Makie.inverse_transform(Makie.transform_func(selection.axis.scene))
    values = Makie.apply_transform(back, selection.points)
    (; xlabel, ylabel) = point_labels(first(selection.plots)[1])
    append!(lines, ["$name: $(join(unique(short.(extrema(value -> value[i], values))), " to "))" for (i, name) in enumerate((xlabel, ylabel))])
    return join(lines, "\n")
end
area_in_figure(selection::Selection) = Rect2f(between(place_in_figure.(Ref(selection.axis.scene), (minimum(selection.area), maximum(selection.area)))...))

# Draw the selection where its axis shows it now, if the axis has changed.
function place_selection!(tools::Tools)
    area, rings = tools.parts[:area], tools.parts[:rings]
    dragged = !isnothing(tools.drags_in) && (tools.selects || tools.adds.shape === :rectangle) && !isnothing(tools.pressed) && !isnothing(tools.pointer)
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
        isnothing(tools.adds) && ((outlines, handles) = marks_of(read_layout(screen), pointer))
    end
    lines = reduce(vcat, [[rectangle(box); [minimum(box), PEN_UP]] for box in outlines]; init = Point2f[])
    draws_line = !isnothing(tools.drags_in) && !isnothing(tools.adds) && tools.adds.shape === :line && !isnothing(pointer)
    draws_line && append!(lines, [tools.pressed, pointer])
    change!(tools.parts[:outlines], lines)
    shows_dots = !isnothing(pointer) && !tools.selects && isnothing(tools.typing)
    ## The dot of a text covers it, so it shows only near the pointer.
    shows(handle) = handle.name != "place" || isnothing(text_of(handle.code)) || norm(handle.place - pointer) <= 2CORNER_REACH
    change!(tools.parts[:dots], shows_dots ? [handle.place for handle in read_handles(tools, screen) if shows(handle)] : Point2f[])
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
can_add(figure) = false
"Give a figure an editor. The extension for Grafico does it."
function start_editor end
"Open the plot editor of a figure in a window of its own. The extension for Grafico does it."
function open_plot_editor end

has_editor(tools::Tools) = !isnothing(tools.editor) && isopen(tools.editor)
function toggle_editor!(tools::Tools, screen)
    has_editor(tools) && return close(tools.editor)
    figure = screen.figure
    ## Making the editor takes a moment, in which the figure goes on.
    Desktop.start_on_main_thread() do
        tools.editor = Base.invokelatest(open_plot_editor, figure)
        ## Its button is lit from now on.
        mark!(screen.description)
    end
    return
end

function tell_editor(screen, selection)
    editor = _editor(screen)
    isnothing(editor) && return
    command = Dict{String, Any}("cmd" => "select_brush", "rect" => nothing)
    if !isnothing(selection)
        area = limits_of(selection.axis, selection.area)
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
    pieces = pieces_near(screen, place, TOOLTIP_REACH)
    found = findfirst(((plot, _),) -> is_inspectable(plot), pieces)
    plot, index = isnothing(found) ? (nothing, nothing) : pieces[found]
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
use!(tools::Tools, screen, event::Desktop.Typed) = !isnothing(tools.typing) && (tools.typing.text *= event.character; tools.moved = true)
function use!(tools::Tools, screen, event::Desktop.KeyPressed)
    if !isnothing(tools.typing)
        ## Makie hears when the user releases a key pressed before.
        event.action == 0 && return false
        tools.moved = true
        event.key == Int(Keyboard.backspace) && (tools.typing.text = chop(tools.typing.text))
        event.key in Int.((Keyboard.enter, Keyboard.kp_enter)) && finish_typing!(tools, screen)
        event.key == Int(Keyboard.escape) && (tools.typing = nothing)
        return true
    end
    if event.key == Int(Keyboard.escape) && event.action == 1 && (tools.menu_is_open || !isnothing(tools.adds))
        tools.menu_is_open, tools.adds, tools.drags_in, tools.pressed, tools.moved = false, nothing, nothing, nothing, true
        return true
    end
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

function finish_typing!(tools::Tools, screen)
    typing, tools.typing = tools.typing, nothing
    isnothing(typing) || finish!(typing, tools, screen)
    return
end

function press!(tools::Tools, screen, place)
    tools.refusal = ""
    finish_typing!(tools, screen)
    tools.pressed = place
    if tools.menu_is_open && isnothing(button_at(tools, place))
        row = row_at(tools, screen, place)
        tools.menu_is_open, tools.on_bar = false, true
        isnothing(row) || (tools.adds = new_marks(tools)[row])
        return true
    end
    ## The first tap on a touchscreen comes before the bar shows, so it can't be meant for a button.
    button = tools.bar.visible[] ? button_at(tools, place) : nothing
    tools.on_bar = !isnothing(button)
    if tools.on_bar
        tools.buttons[button].press!(tools, screen)
        return true
    end
    if tools.selects || !isnothing(tools.adds)
        tools.drags_in = axis_at(screen, place)
        if !isnothing(tools.adds) && !isnothing(tools.drags_in) && !fits(tools.adds, tools.drags_in)
            tools.drags_in = nothing
            return tools.on_bar = true
        end
        return !isnothing(tools.drags_in)
    end
    layout, handles = read_layout(screen), read_handles(tools, screen)
    is_double = time() - tools.last_click[1] < 0.4 && norm(tools.last_click[2] - place) < 4
    ## A third click starts anew.
    tools.last_click = (is_double ? 0.0 : time(), place)
    if is_double
        tools.typing = text_at(handles, place)
        isnothing(tools.typing) || return tools.on_bar = true
    end
    handle = findfirst(handle -> norm(handle.place - place) <= CORNER_REACH, handles)
    grab = isnothing(handle) ? grab_at(layout, place) : MoveHandle(handles[handle])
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
        is_click || return false
        click!(screen, place)
        ## A listener of the figure can take long. The next click then waits, and is still the second one.
        tools.last_click = (time(), place)
        return false
    end
    if !isnothing(tools.adds)
        mark, tools.adds = tools.adds, nothing
        added = add!(tools, screen, mark, axis, from, place)
        isnothing(added) || (tools.typing = start_typing(tools, screen, added))
    elseif is_click
        select!(tools, screen, nothing)
    else
        select!(tools, screen, axis, between(place_in_axis(axis, from), place_in_axis(axis, place)))
    end
    return true
end

# ## Each picture

# Bring the tools up to date before the library hears of the changes.
# This runs only when the user did something or the figure changed, and for a second after that. So it can read only what comes with one of these:
#
#     what it reads                                        comes with
#     ───────────────────────────────────────────────────  ───────────────────────────────────────────────
#     the pointer, the buttons, what the user types        an input
#     the place of the axes, legends and selected points   a change of the figure
#     what Grafico's editor knows, and its refusals        a message of the editor: see `follow_editor!`
#     whether the editor is open                           a mark in `toggle_editor!`, or the pointer that comes back from its window
function update_tools!(tools::Tools, screen)
    area = Makie.Rect2i(0, 0, size(screen.scene)...)
    Makie.viewport(tools.scene)[] == area || (Makie.viewport(tools.scene)[] = area)
    follow_editor!(tools, screen)
    show_bar!(tools, screen)
    show_menu!(tools, screen)
    place_selection!(tools)
    if tools.moved || isnothing(tools.pointer) || !isnothing(tools.selection)
        tools.moved = false
        show_move!(tools, screen)
        show_note!(tools, screen)
    end
    return
end

scenes_of(tools::Tools) = [tools.scene, tools.bar, tools.note, tools.menu]
scenes_of(part) = [part.scene]

# Call `draw` while the figure shows alone, without the parts of the viewer `over` it.
function show_alone(draw, over)
    scenes = filter(scene -> scene.visible[], reduce(vcat, map(scenes_of, over); init = Scene[]))
    foreach(scene -> show!(scene, false), scenes)
    try
        return draw()
    finally
        foreach(scene -> show!(scene, true), scenes)
    end
end
