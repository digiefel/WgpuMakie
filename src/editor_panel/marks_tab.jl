# The Annotations & Layout tab: the marks of the figure, such as texts and lines that the user added,
# its insets, and the space between its axes.

struct MarksTab <: Tab end
title(::MarksTab) = "Annotations & Layout"
icon(::MarksTab) = MARKS_ICON

"A mark: whether it shows, and its code. `id` is what the commands call it."
struct Mark
    id::UInt32
    code::String
    visible::Bool
end
same_blocks(::Mark, ::Mark) = true
subject(line::Mark) = line.id

"The row that adds a mark in the middle of the first axis."
struct NewMark end
same_blocks(::NewMark, ::NewMark) = true

"A line with a text and the button that removes what it is about."
struct Removable
    text::String
    command::Dict{String, Any}
end
same_blocks(::Removable, ::Removable) = true
subject(line::Removable) = line.command

## To Grafico, a line across the axes is a layer, and the Layers tab lists it too.
const LINE_MARKS = ["HLines", "VLines", "HSpan", "VSpan"]

function cards(panel, ::MarksTab)
    insets = panel.state["insets"]
    marks = [panel.state["marks"]; filter(layer -> layer["plottype_expr"] in LINE_MARKS, panel.state["layers"])]
    shown = CardLines[]
    card = Any[heading(panel, :marks, "Marks", INDIGO)]
    if card[1].open
        append!(card, [Mark(mark["id"], mark["code"], mark["visible"]) for mark in marks])
        push!(card, NewMark())
    end
    push!(shown, CardLines(:marks, card))
    if !isempty(insets)
        card = Any[heading(panel, :insets, "Insets", TEAL)]
        card[1].open && append!(card, [Removable("Inset $(inset["id"]) at " * setting_code(Tuple(inset["bbox"])),
            command("remove_inset"; id = inset["id"])) for inset in insets])
        push!(shown, CardLines(:insets, card))
    end
    gaps = gap_lines(panel)
    if !isempty(gaps)
        card = Any[heading(panel, :layout, "Layout", STEEL)]
        card[1].open && append!(card, gaps)
        push!(shown, CardLines(:layout, card))
    end
    return shown
end

# The gaps of the figure's grid, if it has more than one column or row.
function gap_lines(panel)
    lines = Any[]
    panel.screen.figure === nothing && return lines
    grid = _active_gridlayout(panel.screen.figure)
    for (key, text, gaps) in (("colgaps", "Col Gap", grid.addedcolgaps), ("rowgaps", "Row Gap", grid.addedrowgaps))
        (!isempty(gaps) && first(gaps) isa Fixed) || continue
        set = any(entry -> entry[1] == key, panel.state["layout_settings"])
        setting = Titled(GapSetting(key), text)
        push!(lines, property_line(panel, setting, Drag(0, 64, 1), setting_code(first(gaps).x); removable = set))
    end
    return lines
end

function draw!(place::LinePlace, line::Mark)
    (; panel, grid) = place
    box, show_check! = check!(place, 1, line.visible)
    _, show_code! = field!(code -> send!(panel, command("set_mark"; id = place.row.line.id, code)), place, 2:3, line.code)
    on_click(box) do
        (; id, visible) = place.row.line
        send!(panel, command("set_layer_visible"; layer_id = id, visible = !visible))
    end
    on_click(() -> send!(panel, command("remove_layer"; layer_id = place.row.line.id)), remove!(place, 4))
    colsize!(grid, 1, Fixed(14))
    colsize!(grid, 3, Fixed(0))
    colsize!(grid, 4, Fixed(22))
    colgap!(grid, 1, 6)
    colgap!(grid, 2, 0)
    colgap!(grid, 3, 4)
    return function (line)
        show_check!(line.visible)
        show_code!(line.code)
    end
end

function draw!(place::LinePlace, line::Removable)
    text = add!(place, Plate, 1:3; label = line.text, align = :left, padding = 0, height = 20)
    on_click(() -> send!(place.panel, place.row.line.command), remove!(place, 4))
    colsize!(place.grid, 4, Fixed(22))
    colgap!(place.grid, 4)
    return line -> set!(text.label, line.text)
end

const NEW_MARKS = ["Text", "Horizontal line", "Vertical line", "Horizontal span", "Vertical span", "Rectangle"]

# The code of a new mark in the middle of `box`, the limits of an axis: a line of a Grafico plot, or
# a Makie call for the axis `ax`.
function mark_code(kind, box, grafico)
    number(value) = setting_code(round(value; sigdigits = 4))
    at(share, dim) = number(minimum(box)[dim] + share * widths(box)[dim])
    size(dim) = number(widths(box)[dim] / 5)
    shade = "color = (:gray50, 0.2)"
    kind == "Text" && return grafico ? "T($(at(0.5, 1)), $(at(0.5, 2))) * visual(Makie.Text, 0, 0; text = \"Text\")" :
        "text!(ax, $(at(0.5, 1)), $(at(0.5, 2)); text = \"Text\")"
    kind == "Rectangle" && return grafico ?
        "T($(at(0.5, 1)), $(at(0.5, 2))) * visual(RectMark; w = $(size(1)), h = $(size(2)), $shade)" :
        "poly!(ax, Rect2d($(at(0.4, 1)), $(at(0.4, 2)), $(size(1)), $(size(2))); $shade)"
    (name, dim) = kind == "Horizontal line" ? ("HLines", 2) : kind == "Vertical line" ? ("VLines", 1) :
        kind == "Horizontal span" ? ("HSpan", 2) : ("VSpan", 1)
    numbers = name in ("HLines", "VLines") ? at(0.5, dim) : "$(at(0.4, dim)), $(at(0.6, dim)); $shade"
    return grafico ? "visual($name, $numbers)" : "$(lowercase(name))!(ax, $numbers)"
end

function draw!(place::LinePlace, ::NewMark)
    (; panel, grid) = place
    kinds = Ref{Any}()
    kinds[] = dropdown!(picked -> (kinds[].label[] = picked), place, 1:3, Choice(NEW_MARKS), first(NEW_MARKS))
    on_click(plus!(place, 4)) do
        axes = filter(axis -> axis isa Makie.Axis, axes_of(panel))
        isempty(axes) && return
        axis = first(axes)
        code = mark_code(kinds[].label[], axis.finallimits[], panel.state["has_grafico"])
        send!(panel, command("add_mark"; axis_id = objectid(axis), code))
    end
    colsize!(grid, 4, Fixed(22))
    colgap!(grid, 4)
    return identity
end
