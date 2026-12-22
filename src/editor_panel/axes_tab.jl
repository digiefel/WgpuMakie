# The Axes & Scales tab: the title, the labels, the scales, the limits, the grid and the ticks of the
# axes, and the scales of the other roles of a Grafico plot.

struct AxesTab <: Tab end
title(::AxesTab) = "Axes & Scales"
icon(::AxesTab) = AXES_ICON
is_live(panel, ::AxesTab) = true

const AXIS_SCALES = ["identity", "log10", "log2", "log"]
const SCALE_ROLES = ["x", "y", "color", "marker", "markersize", "linestyle", "linewidth"]
const SCALE_KEYS = ["colormap", "palette", "categories", "label", "unit", "legend", "colorrange"]
const DECORATIONS = [
    ("X Grid", "xgridvisible") => ("Y Grid", "ygridvisible"),
    ("X Minor Grid", "xminorgridvisible") => ("Y Minor Grid", "yminorgridvisible"),
    ("X Ticks", "xticksvisible") => ("Y Ticks", "yticksvisible"),
    ("X Minor Ticks", "xminorticksvisible") => ("Y Minor Ticks", "yminorticksvisible"),
    ("Top Spine", "topspinevisible") => ("Bottom Spine", "bottomspinevisible"),
    ("Left Spine", "leftspinevisible") => ("Right Spine", "rightspinevisible"),
]

"The row that adds a setting to the scale of a role."
struct NewScale end
same_blocks(::NewScale, ::NewScale) = true

function cards(panel, ::AxesTab)
    axes = axes_of(panel)
    isempty(axes) && return [CardLines(:none, [Note("This figure has no axes.")])]
    panel.state["has_grafico"] ||
        return [CardLines((:axis, objectid(axis)), axis_lines(panel, axis, axis_name(i, axis), false)) for (i, axis) in enumerate(axes)]
    ## A setting of a Grafico plot holds for all its panels, so the first one stands for them.
    return [CardLines(:axes, axis_lines(panel, first(axes), "Axes", true)), CardLines(:scales, scale_lines(panel))]
end

# The setting of a Grafico plot, or of an axis alone, behind the attribute `key` of the axis.
function axis_setting(axis, key, grafico)
    grafico || return AxisSetting(objectid(axis), key)
    return key in ("xlabel", "ylabel") ? ScaleSetting(key[1:1], "label") : AxesSetting(key)
end

function axis_lines(panel, axis, text, grafico)
    key = grafico ? :axes : (:axis, objectid(axis))
    lines = Any[heading(panel, key, text, STEEL)]
    lines[1].open || return lines
    has(key) = hasproperty(axis, Symbol(key))
    value(key) = getproperty(axis, Symbol(key))[]
    ## Only what the user has set has a button that removes it.
    chosen = grafico ? Set{Any}([AxesSetting(key) for (key, _) in panel.state["coords"]]) : Set{Any}()
    grafico && union!(chosen, [ScaleSetting(role, key) for (role, entries) in panel.state["scales"] for (key, _) in entries])
    line(setting, title, control, code) = property_line(panel, Titled(setting, title), control, code; removable = setting in chosen)
    for (key, title) in ("title" => "Title", "xlabel" => "X Label", "ylabel" => "Y Label", "zlabel" => "Z Label")
        (has(key) && !(grafico && key == "zlabel")) || continue
        push!(lines, line(axis_setting(axis, key, grafico), title, TextField(), setting_code(value(key))))
    end
    if axis isa Makie.Axis
        for (key, title) in ("xscale" => "X Scale", "yscale" => "Y Scale")
            push!(lines, line(axis_setting(axis, key, grafico), title, Choice(AXIS_SCALES), setting_code(value(key))))
        end
        for (dim, title) in enumerate(("X Limits", "Y Limits"))
            box = axis.finallimits[]
            code = setting_code(round.((minimum(box)[dim], maximum(box)[dim]); sigdigits = 4))
            other = setting_code(Makie.convert_limit_attribute(axis.limits[])[3 - dim])
            setting = grafico ? AxesSetting(("xlimits", "ylimits")[dim]) : LimitsSetting(objectid(axis), dim, other)
            push!(lines, line(setting, title, CodeField(), code))
        end
        push!(lines, Toggles([(text, axis_setting(axis, key, grafico), value(key)) for (text, key) in ("Reverse X" => "xreversed", "Reverse Y" => "yreversed")]))
    end
    details = heading(panel, (:decorations, key), "Grid, Ticks & Spines", nothing; open = false)
    toggles = [Toggles([(text, axis_setting(axis, key, grafico), value(key)) for (text, key) in pair if has(key)]) for pair in DECORATIONS]
    filter!(line -> !isempty(line.items) && all(item -> item[3] isa Bool, line.items), toggles)
    isempty(toggles) || push!(lines, details)
    details.open && append!(lines, toggles)
    return lines
end

function scale_lines(panel)
    lines = Any[heading(panel, :scales, "Scales", VIOLET)]
    lines[1].open || return lines
    i = findfirst(entry -> entry[1] == "aspect", panel.state["coords"])
    push!(lines, property_line(panel, Titled(AxesSetting("aspect"), "Aspect"), Choice(["nothing", "DataAspect()", "AxisAspect(1.0)"]),
        i === nothing ? "nothing" : panel.state["coords"][i][2]["expr"]; removable = i !== nothing))
    for (role, entries) in panel.state["scales"]
        push!(lines, Rule(role))
        for (key, entry) in entries
            control = key == "colormap" ? ColormapChoice() : key == "label" ? TextField() : key == "legend" ? Toggle() : CodeField()
            push!(lines, property_line(panel, ScaleSetting(role, key), control, entry["expr"]))
        end
    end
    push!(lines, Rule("new"), NewScale())
    return lines
end

function draw!(place::LinePlace, ::NewScale)
    (; panel, grid) = place
    align_columns!(grid)
    choose!(dropdown) = picked -> (dropdown[].label[] = picked)
    role, key = Ref{Any}(), Ref{Any}()
    role[] = dropdown!(choose!(role), place, 1, Choice(SCALE_ROLES), "color")
    inner = inside(place, 2:3, 2)
    key[] = dropdown!(choose!(key), inner, 1, Choice(SCALE_KEYS), "colormap"; width = 84, tellwidth = true)
    value, show_code! = field!(identity, inner, 2, ""; hint = "value")
    on_click(plus!(place, 4)) do
        code = strip(value.displayed_string[])
        isempty(code) || send!(panel, change(ScaleSetting(role[].label[], key[].label[]), String(code)))
    end
    return _ -> show_code!("")
end
