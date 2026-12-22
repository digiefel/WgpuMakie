# The Inspector tab: the point that the user clicked in the figure, the points in the rectangle that
# the user drew with the brush, and what the figure shows about the point under the pointer.

struct InspectorTab <: Tab end
title(::InspectorTab) = "Inspector"
icon(::InspectorTab) = INSPECTOR_ICON

number_text(value::Real) = setting_code(Float64(value))
number_text(value) = string(value)

function cards(panel, ::InspectorTab)
    selection = Any[heading(panel, :selection, "Selection", CORAL)]
    selection[1].open && append!(selection, point_lines(panel))
    shown = [CardLines(:selection, selection)]
    if panel.screen.brush_selection[] !== nothing
        brush = Any[heading(panel, :brush, "Brushed Region", AMBER)]
        brush[1].open && append!(brush, brush_lines(panel))
        push!(shown, CardLines(:brush, brush))
    end
    panel.state["has_grafico"] || return shown
    hover = Any[heading(panel, :hover, "Hover", TEAL)]
    hover[1].open && append!(hover, hover_lines(panel))
    return [shown; CardLines(:hover, hover)]
end

# The names and the values of a point of a plot: its coordinates, and the columns that the plot shows.
function point_facts(plot, index)
    meta = _extract_inspector_meta(plot)
    facts = Fact[]
    positions = haskey(plot, :positions) ? plot.positions[] : []
    if index in eachindex(positions)
        names = (meta["xlabel"], meta["ylabel"], meta["zlabel"])
        append!(facts, [Fact(name, number_text(value)) for (name, value) in zip(names, positions[index])])
    end
    for (name, values) in meta["fields"]
        value = length(values) == 1 ? first(values) : get(values, index, nothing)
        value === nothing || push!(facts, Fact(name, value))
    end
    return facts
end

function point_lines(panel)
    selection = panel.screen.selection[]
    (selection === nothing || selection[2] === nothing) &&
        return [Note("Click a point in the figure to see its values. With the brush of the figure, draw a rectangle to select several points.")]
    plot, index = selection
    label = _extract_inspector_meta(plot)["label"]
    isempty(label) && (label = plot_name(plot))
    facts = point_facts(plot, index)
    copied = join(("$(fact.name): $(fact.value)" for fact in facts), '\n')
    return [Rule("$(uppercasefirst(label)), point $index"); facts; Buttons(["Copy Point" => CopyText(copied)])]
end

"A button's action that copies a text."
struct CopyText
    text::String
end
function act!(panel, copy::CopyText)
    try
        clipboard(copy.text)
    catch
        ## On Linux, Julia needs the program xclip, xsel or wl-clipboard for this.
        after_event(() -> panel.state = merge(panel.state, Dict{String, Any}("error" => "Failed to copy: Julia found no program for the clipboard.")), panel)
    end
    return
end

function brush_lines(panel)
    (; axis, rect, plots) = panel.screen.brush_selection[]
    count = sum(length ∘ last, plots; init = 0)
    span(dim) = "$(number_text(minimum(rect)[dim])) to $(number_text(maximum(rect)[dim]))"
    lines = Any[Fact("Points", string(count)), Fact("X", span(1)), Fact("Y", span(2))]
    axis === nothing && return lines
    grafico = panel.state["has_grafico"]
    ## `mark_code` leaves the fifths at each side of a box free.
    corner, size = Point2d(minimum(rect)), Vec2d(widths(rect))
    around(share) = Rect2d(corner - size * share, size * (1 + 2share))
    add(kind) = command("add_mark"; axis_id = objectid(axis), code = mark_code(kind, around(2), grafico))
    push!(lines, Buttons(["Save as Rectangle" => add("Rectangle"), "Save as Span" => add("Vertical span")]))
    return lines
end

function hover_lines(panel)
    spec = something(panel.state["inspector"], Dict{String, Any}("show" => true, "title" => nothing, "fields" => String[],
        "show_coords" => true, "digits" => 4, "has_callback" => false))
    spec["has_callback"] && return [Note("A function of the plot, `Inspector(f)`, writes the text at the pointer.")]
    line(key, text, control, code) = property_line(panel, Titled(InspectorSetting(spec, key), text), control, code; removable = false)
    return [
        line("show", "Show", Toggle(), string(spec["show"])),
        line("show_coords", "Coordinates", Toggle(), string(spec["show_coords"])),
        line("digits", "Digits", Drag(1, 8, 1, 0.05), string(Int(spec["digits"]))),
        line("title", "Title", TextField(), repr(something(spec["title"], ""))),
        line("fields", "Columns", TextField(), repr(join(spec["fields"], ", "))),
    ]
end
