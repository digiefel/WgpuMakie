# The Layers tab: the mappings and the layers of a Grafico plot, or the plots in each axis of any
# other figure.

struct LayersTab <: Tab end
title(::LayersTab) = "Layers"
icon(::LayersTab) = LAYERS_ICON
is_live(panel, ::LayersTab) = !panel.state["has_grafico"]

const PLOTTYPES = ["Scatter", "Lines", "BarPlot", "LineSegments", "Heatmap", "Surface", "Image", "Mesh",
    "MeshScatter", "Hist", "Density", "Violin", "BoxPlot", "Band", "Stairs", "Stem", "Errorbars", "Rangebars",
    ## `Text` alone means Base's `Text` wherever Makie is loaded, so the code needs the module.
    "Contour", "Makie.Text"]
const ANALYSES = ["none", "smooth()", "linear()", "density()", "histogram()", "frequency()", "expectation()"]
const NAMED_ROLES = ["y2", "color", "marker", "markersize", "linestyle", "linewidth", "row", "col", "wrap", "group"]

cards(panel, ::LayersTab) = panel.state["has_grafico"] ? layer_cards(panel) : plot_cards(panel)

"The layer or the plot that is open when the panel starts: the first one."
function first_item(panel)
    if panel.state["has_grafico"]
        drawn = [layer["id"] for layer in panel.state["layers"] if !layer["is_statement_only"]]
        return isempty(drawn) ? nothing : LayerItem(first(drawn))
    end
    plots = [plot for axis in axes_of(panel) for plot in plots_of(axis)]
    return isempty(plots) ? nothing : PlotItem(objectid(first(plots)))
end

## The layers of a Grafico plot.

"The row that maps another column: to `role`, or to a role of `roles` that the user chooses."
struct NewMapping
    layer::Union{Nothing, UInt32}
    role::Union{Nothing, String}
    roles::Vector{String}
    columns::Choice
end
same_blocks(a::NewMapping, b::NewMapping) =
    (a.role === nothing, isempty(a.columns.options)) == (b.role === nothing, isempty(b.columns.options))
subject(line::NewMapping) = (line.layer, line.role === nothing)

"The row that adds a setting to the visual of a layer."
struct NewVisual
    layer::UInt32
end
same_blocks(::NewVisual, ::NewVisual) = true
subject(line::NewVisual) = line.layer

function layer_cards(panel)
    (; state) = panel
    columns = Choice([":" * column["name"] for column in state["columns"]], [join(column["samples"], ", ") for column in state["columns"]])
    header = Any[heading(panel, :header, "Header Mappings", INDIGO)]
    header[1].open && append!(header, mapping_lines(panel, nothing, state["header_mapping"], columns))
    layers = heading(panel, :layers, "Layers", TEAL)
    shown = [CardLines(:header, header)]
    layers.open || return [shown; CardLines(:layers, [layers])]
    removable = count(layer -> !layer["is_statement_only"], state["layers"]) > 1
    push!(shown, CardLines(:layers, [layers]))
    for layer in state["layers"]
        push!(shown, CardLines(LayerItem(layer["id"]), layer_lines(panel, layer, columns, removable); color = LAYER_COLOR, outer = :layers))
    end
    return push!(shown, CardLines(:add, [Buttons(["+ Add Layer" => command("add_layer"; plottype_expr = "Scatter")])]; color = nothing, outer = :layers))
end

function layer_lines(panel, layer, columns, removable)
    id = layer["id"]
    drawn = !layer["is_statement_only"]
    plottype = layer["plottype_expr"]
    open = panel.open_item == LayerItem(id)
    text = something(layer["name"], isempty(plottype) ? "Layer" : plottype)
    lines = Any[ItemTitle(LayerItem(id), text, layer["visible"], open, drawn, drawn && removable, drawn)]
    open || return lines
    drawn && push!(lines, property_line(panel, PlotType(id), Choice(PLOTTYPES), plottype))
    push!(lines, property_line(panel, Analysis(id), Choice(ANALYSES), something(layer["analysis_expr"], "none")))
    push!(lines, Rule("mapping"))
    append!(lines, mapping_lines(panel, id, layer["mapping"], columns))
    drawn || return lines
    push!(lines, Rule("visual"))
    append!(lines, [property_line(panel, Visual(id, key), attribute_control(key), entry["expr"]) for (key, entry) in layer["visual_kwargs"]])
    push!(lines, NewVisual(id))
    return lines
end

function mapping_lines(panel, layer, entries, columns)
    lines = Any[]
    roles = [entry["role"] for entry in entries]
    line(entry) = property_line(panel, Mapped(layer, entry["role"], entry["label"], entry["transform_expr"]),
        isempty(columns.options) ? CodeField() : columns, entry["value_expr"])
    for role in POSITIONAL_ROLES, entry in entries
        entry["role"] == role && push!(lines, line(entry))
    end
    ## The argument after the last one: `mapping(:x)` can gain a second argument.
    next = something(findlast(in(roles), POSITIONAL_ROLES), 0) + 1
    next <= length(POSITIONAL_ROLES) && push!(lines, NewMapping(layer, POSITIONAL_ROLES[next], String[], columns))
    append!(lines, [line(entry) for entry in entries if !(entry["role"] in POSITIONAL_ROLES)])
    push!(lines, NewMapping(layer, nothing, setdiff(NAMED_ROLES, roles), columns))
    return lines
end

function draw!(place::LinePlace, line::NewMapping)
    (; panel, grid) = place
    align_columns!(grid)
    role, column = Ref(line.role), Ref("")
    show_roles! = if line.role === nothing
        roles = dropdown!(place, 1, Choice(line.roles), "role"; labelcolor = HINT_TEXT) do picked
            role[] = picked
            roles.label[] = picked
            roles.labelcolor[] = VALUE_TEXT
        end
        function (line)
            show_options!(roles, Choice(line.roles))
            set!(roles.label, "role")
            set!(roles.labelcolor, HINT_TEXT)
        end
    else
        number(role) = string(findfirst(==(role), POSITIONAL_ROLES))
        label = name!(place, number(line.role))
        line -> set!(label.text, number(line.role))
    end
    show_columns! = if isempty(line.columns.options)
        field, show_code! = field!(identity, place, 2:3, ""; hint = ":column")
        on(text -> column[] = strip(text), field.blockscene, field.displayed_string)
        _ -> show_code!("")
    else
        column[] = first(line.columns.options)
        columns = dropdown!(place, 2:3, line.columns, column[]) do picked
            column[] = picked
            columns.label[] = picked
        end
        function (line)
            column[] = first(line.columns.options)
            show_options!(columns, line.columns)
            set!(columns.label, column[])
        end
    end
    on_click(plus!(place, 4)) do
        (role[] === nothing || isempty(column[])) && return
        send!(panel, change(Mapped(place.row.line.layer, role[], nothing, nothing), column[]))
    end
    return function (line)
        role[] = line.role
        show_roles!(line)
        show_columns!(line)
    end
end

function draw!(place::LinePlace, line::NewVisual)
    (; panel, grid) = place
    align_columns!(grid)
    key, show_key! = field!(identity, place, 1, ""; hint = "attribute", font = TEXT_FONT)
    value, show_code! = field!(identity, place, 2:3, ""; hint = "value")
    on_click(plus!(place, 4)) do
        name, code = strip(key.displayed_string[]), strip(value.displayed_string[])
        (isempty(name) || isempty(code)) && return
        send!(panel, change(Visual(place.row.line.layer, name), String(code)))
    end
    return function (_)
        show_key!("")
        show_code!("")
    end
end

## The plots of any other figure.

axes_of(panel) = panel.screen.figure === nothing ? [] : [block for block in panel.screen.figure.content if block isa Makie.AbstractAxis]

# The user's plots in an axis. An `LScene` also draws its 3D axis as a plot.
plots_of(axis) = [plot for plot in axis.scene.plots if !(plot isa Makie.OldAxis)]

# "Axis 2: Temperature", or "Axis 2" without a title.
function axis_name(i, axis)
    text = hasproperty(axis, :title) ? string(axis.title[]) : ""
    return isempty(text) ? "Axis $i" : "Axis $i: $text"
end

const PLOT_KEYS = ["text", "color", "colormap", "alpha", "marker", "markersize", "linewidth", "linestyle", "strokecolor", "strokewidth", "fontsize"]

function plot_cards(panel)
    shown = CardLines[]
    for (i, axis) in enumerate(axes_of(panel))
        key = (:plots, objectid(axis))
        title = heading(panel, key, axis_name(i, axis), TEAL)
        plots = plots_of(axis)
        push!(shown, CardLines(key, isempty(plots) ? [title, Note("This axis has no plots.")] : [title]))
        title.open || continue
        append!(shown, [CardLines(PlotItem(objectid(plot)), plot_lines(panel, plot); color = LAYER_COLOR, outer = key) for plot in plots])
    end
    isempty(shown) && push!(shown, CardLines(:none, [Note("This figure has no axes.")]))
    return shown
end

"The type of a plot as a word, such as `Scatter`."
plot_name(plot) = titlecase(string(Makie.plotkey(plot)))

function plot_lines(panel, plot)
    item = PlotItem(objectid(plot))
    kind = plot_name(plot)
    label = haskey(plot, :label) ? plot.label[] : nothing
    open = panel.open_item == item
    lines = Any[ItemTitle(item, label isa AbstractString && !isempty(label) ? "$kind: $label" : kind, plot.visible[], open, true, false, false)]
    open || return lines
    for key in PLOT_KEYS
        haskey(plot, Symbol(key)) || continue
        value = written_value(plot, Symbol(key))
        ## A plot such as a contour has no color of its own, and takes those of its colormap.
        (value === nothing && key in ("color", "strokecolor")) && continue
        key == "colormap" && !uses_colormap(plot) && continue
        ## To Makie, a line without a style is a solid one.
        key == "linestyle" && value === nothing && (value = :solid)
        many = value isa AbstractArray || value isa Makie.AbstractPattern
        push!(lines, property_line(panel, PlotSetting(item.id, key), many ? ReadOnly() : attribute_control(key), setting_code(value)))
    end
    return lines
end

uses_colormap(plot) = !haskey(plot, :color) || (color = written_value(plot, :color); color === nothing || color isa Union{Number, AbstractArray{<:Union{Missing, Number}}})
