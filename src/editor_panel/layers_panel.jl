# The Layers panel of the plot editor, made of Makie blocks. It shows the mappings and the layers of
# a Grafico plot, and edits them. The viewer also draws an editor, with egui; both work with the same
# two messages:
#
#     ┌───────────────────────────────┐  state: Dict("layers" => [Dict("id" => 1,       ┌──────────────┐
#     │ Screen of the figure          │  "plottype_expr" => "Scatter", …)], …)          │ LayersPanel  │
#     │ sync_editor_state! ───────────┼────────────────────────────────────────────────▶│ update!      │
#     │                               │  command: Dict("cmd" => "set_visual",           │              │
#     │ _handle_editor_command! ◀─────┼─────────────────────────────────────────────────┤ send!        │
#     └───────────────────────────────┘  "layer_id" => 1, "key" => "alpha", …)          └──────────────┘
#
# The panel describes the state as *lines*, one for each row of controls, and compares them with the
# lines that it shows. Making the blocks of a line takes far longer than showing other values in them,
# so a new line takes over the blocks of a line that has gone, if they fit. For example, when the user
# opens the second layer, the controls of the first layer move there.

const PLOTTYPES = ["Scatter", "Lines", "BarPlot", "LineSegments", "Heatmap", "Surface", "Image", "Mesh",
    "MeshScatter", "Hist", "Density", "Violin", "BoxPlot", "Band", "Stairs", "Stem", "Errorbars", "Rangebars",
    ## `Text` alone means Base's `Text` wherever Makie is loaded, so the code needs the module.
    "Contour", "Makie.Text"]
const ANALYSES = ["none", "smooth()", "linear()", "density()", "histogram()", "frequency()", "expectation()"]
const COLORMAPS = [":viridis", ":plasma", ":inferno", ":magma", ":cividis", ":turbo", ":coolwarm", ":RdBu",
    ":grays", ":thermal", ":haline", ":batlow", ":balance", ":roma", ":vik"]
const MARKERS = [":circle", ":rect", ":diamond", ":utriangle", ":dtriangle", ":cross", ":xcross", ":star5"]
const LINESTYLES = [":solid", ":dash", ":dot", ":dashdot"]
const POSITIONAL_ROLES = ["x", "y", "z"]
const NAMED_ROLES = ["y2", "color", "marker", "markersize", "linestyle", "linewidth", "row", "col", "wrap", "group"]

## Controls: how the user edits the value of a property. Each value is Julia code.

"A field that takes any Julia code."
struct CodeField end
"A list of options, with a note for each one or no notes."
struct Choice
    options::Vector{String}
    notes::Vector{String}
end
Choice(options) = Choice(options, String[])
"A list of colormaps, with a strip that shows the colors of the chosen one."
struct ColormapChoice end
"A number that the user drags to the left or right: `step` is the change for each point."
struct Drag
    low::Float64
    high::Float64
    step::Float64
end
"A box that shows the color."
struct Swatch end

## Without this method, two lists with the same options would differ.
Base.:(==)(a::Choice, b::Choice) = a.options == b.options && a.notes == b.notes

_color(code) = try
    Makie.to_color(_eval_wgpu_expr(code))
catch
    nothing
end

"Whether the control can show the value `code`. If it cannot, the panel shows a `CodeField`."
shows(::CodeField, code) = true
shows(control::Choice, code) = code in control.options
shows(::ColormapChoice, code) = code in COLORMAPS
shows(::Drag, code) = tryparse(Float64, code) !== nothing
shows(::Swatch, code) = _color(code) isa Colorant

"The control for the setting `key` of a visual, such as `alpha`."
function visual_control(key)
    key in ("color", "strokecolor", "glowcolor") && return Swatch()
    key == "markersize" && return Drag(1, 64, 0.5)
    key in ("linewidth", "strokewidth", "glowwidth") && return Drag(0, 20, 0.2)
    key == "alpha" && return Drag(0, 1, 0.02)
    key == "colormap" && return ColormapChoice()
    key == "marker" && return Choice(MARKERS)
    key == "linestyle" && return Choice(LINESTYLES)
    return CodeField()
end

## Properties: what a value belongs to. `layer` is the id of a layer, or `nothing` for the header.

struct Mapped
    layer::Union{Nothing, UInt32}
    role::String
    label::Union{Nothing, String}
    transform::Union{Nothing, String}
end
struct Visual
    layer::UInt32
    key::String
end
struct PlotType
    layer::UInt32
end
struct Analysis
    layer::UInt32
end

command(cmd; settings...) = Dict{String, Any}("cmd" => cmd, (string(k) => v for (k, v) in settings)...)

"The command that gives the property the value `code`."
change(p::Mapped, code) = command("set_mapping"; layer_id = p.layer, role = p.role, value_expr = code,
    label = nothing, transform_expr = p.transform)
change(p::Visual, code) = command("set_visual"; layer_id = p.layer, key = p.key, expr = code)
change(p::PlotType, code) = command("set_layer_plottype"; layer_id = p.layer, plottype_expr = code)
change(p::Analysis, code) = command("set_analysis"; layer_id = p.layer, analysis_expr = code == "none" ? nothing : code)

"The command that removes the property, or `nothing` if it always has a value."
removal(p::Mapped) = command("remove_mapping"; layer_id = p.layer, role = p.role)
removal(p::Visual) = command("remove_visual"; layer_id = p.layer, key = p.key)
removal(::Union{PlotType, Analysis}) = nothing

"The name that tells the property from the others of the plot, whatever its value."
name(p::Mapped) = (:mapping, p.layer, p.role)
name(p::Visual) = (:visual, p.layer, p.key)
name(p::PlotType) = (:plottype, p.layer)
name(p::Analysis) = (:analysis, p.layer)

title(p::Mapped) = (i = findfirst(==(p.role), POSITIONAL_ROLES); i === nothing ? p.role : string(i))
title(p::Visual) = p.key
title(::PlotType) = "Plot Type"
title(::Analysis) = "Analysis"

## Lines: the rows of the panel.

"The title of a card, which folds it."
struct Heading
    text::String
    accent::RGBAf
    open::Bool
end
"The title of a layer, with its checkbox and the button that removes it."
struct LayerTitle
    layer::UInt32
    text::String
    visible::Bool
    open::Bool
    ## Whether the plot draws the layer. A named line, such as `f = fit(...)`, is not drawn.
    drawn::Bool
    removable::Bool
end
"A name with a rule after it."
struct Rule
    text::String
end
"The name, the control and the value of one property."
struct Property
    property::Union{Mapped, Visual, PlotType, Analysis}
    control::Union{CodeField, Choice, ColormapChoice, Drag, Swatch}
    code::String
    ## Whether the user turned on `ƒ`, to type code in place of the control.
    typed::Bool
end
"The row that maps another column: to `role`, or to a role of `roles` that the user chooses."
struct NewMapping
    layer::Union{Nothing, UInt32}
    role::Union{Nothing, String}
    roles::Vector{String}
    columns::Choice
end
"The row that adds a setting to the visual of a layer."
struct NewVisual
    layer::UInt32
end
"The button that adds a layer."
struct NewLayer end
"The message of an edit that failed."
struct Failure
    text::String
end

"Whether the blocks that show the line `a` can show `b`, once `show!` gives them its values."
same_blocks(a, b) = false
same_blocks(a::T, b::T) where {T <: Union{Rule, NewVisual, NewLayer, Failure}} = true
same_blocks(a::Heading, b::Heading) = a.accent == b.accent
same_blocks(a::LayerTitle, b::LayerTitle) = (a.drawn, a.removable) == (b.drawn, b.removable)
same_blocks(a::NewMapping, b::NewMapping) =
    (a.role === nothing, isempty(a.columns.options)) == (b.role === nothing, isempty(b.columns.options))
same_blocks(a::Property, b::Property) = typeof(a.control) == typeof(b.control) && a.typed == b.typed &&
    (removal(a.property) === nothing) == (removal(b.property) === nothing)

"What a line is about, which stays the same when its values change."
subject(line::Union{Heading, Rule}) = line.text
subject(line::Property) = name(line.property)
subject(line::NewMapping) = (line.layer, line.role === nothing)
subject(line::Union{LayerTitle, NewVisual}) = line.layer
subject(::Union{NewLayer, Failure}) = nothing

"""
A line in the panel: its blocks in a grid of one row, and the function that shows another line in them.
The functions that react to the user read `line`, because the blocks can move to another line.
"""
mutable struct Row
    line::Any
    const grid::GridLayout
    const blocks::Vector{Any}
    show!::Any
end

"A card of the panel, with a row for each of its lines."
mutable struct Card
    const key::Any
    const grid::GridLayout
    rows::Vector{Row}
end

"""
The Layers panel of the plot editor for the figure of `screen`: `figure` is the Makie figure that
holds its controls. Make one with [`layers_panel`](@ref).
"""
mutable struct LayersPanel
    const screen::Screen
    const figure::Figure
    const scene::Scene
    const grid::GridLayout
    # How far the user has scrolled down, in points.
    const scrolled::Observable{Float32}
    state::Dict{String, Any}
    cards::Vector{Card}
    # The rounded shapes behind the cards.
    backgrounds::Vector{Plate}
    # The layer whose controls show.
    open_layer::Union{Nothing, UInt32}
    # The titles of the folded cards.
    const folded::Set{String}
    # The properties whose value the user types as code.
    const typed::Set{Any}
    # The property whose field takes the keyboard once the panel has made it.
    focus::Any
end

"""
    layers_panel(figure) -> LayersPanel

Make the Layers panel of the plot editor for a displayed figure of a Grafico plot. Show it with
`display(panel)`, in a window of its own. The panel shows the mappings and the layers of the plot.
An edit in the panel changes the plot, and a change of the plot from the code or from the editor
inside the window of the figure shows in the panel.
"""
function layers_panel(figure::Figure)
    screen = Makie.getscreen(figure.scene)
    screen isa Screen || throw(ArgumentError("Display the figure with WgpuMakie before you make its editor panel."))
    _editable_graphic(screen) === nothing && throw(ArgumentError("The editor panel needs the figure of a Grafico plot."))
    panel = LayersPanel(screen, _build_editor_snapshot(screen))
    shows = on(state -> update!(panel, state), screen.editor_state)
    ## Once the user closes the window of the panel, nothing needs the updates.
    on(open -> open || off(shows), Makie.events(panel.figure).window_open)
    return panel
end

# The panel that shows `state`, the state of the editor of `screen`.
function LayersPanel(screen::Screen, state)
    window = Figure(; size = (300, 760), backgroundcolor = PANEL_COLOR)
    ## All the blocks are in one scene, so WgpuMakie sorts them by height, and an open list covers them.
    scene = Scene(window.scene, window.scene.viewport; camera = campixel!, clear = false)
    scrolled = Observable(0.0f0)
    bbox = lift((area, y) -> Rect2f(9, y, widths(area)[1] - 17, widths(area)[2] - 9), scene, scene.viewport, scrolled)
    grid = GridLayout(; bbox, valign = :top, tellheight = false, parent = nothing)
    drawn = [layer["id"] for layer in state["layers"] if !layer["is_statement_only"]]
    panel = LayersPanel(screen, window, scene, grid, scrolled, state, Card[], Plate[],
        isempty(drawn) ? nothing : first(drawn), Set{String}(), Set{Any}(), nothing)
    on(scene, Makie.events(scene).scroll) do (_, y)
        scroll!(panel, scrolled[] - 30 * y)
        return Consume(true)
    end
    on(_ -> scroll!(panel, scrolled[]), scene, scene.viewport)
    @lock FIGURE_LOCK update!(panel)
    return panel
end

Base.display(panel::LayersPanel) =
    display(Screen(; title = "Layers", visible = true, toolbar = false), panel.figure)

# Scroll so that `y` points of the panel are above the window, or as far as the panel goes.
function scroll!(panel::LayersPanel, y)
    height = something(Makie.GridLayoutBase.determinedirsize(panel.grid, Makie.GridLayoutBase.Row()), 0.0f0)
    y = clamp(y, 0, max(height - widths(panel.scene.viewport[])[2] + 18, 0))
    y == panel.scrolled[] || (panel.scrolled[] = y)
    return
end

# Send a command to the screen of the figure, as the editor in the viewer does. The task of that
# screen runs it after the present event, because the edit can delete the control that sent it.
send!(panel::LayersPanel, cmd) =
    _enqueue_viewer_event!(panel.screen, Dict{String, Any}("op" => "editor_command", "command" => cmd))
send!(::LayersPanel, ::Nothing) = nothing

# Run `change!`, which changes what the panel shows and not the plot, after the present event.
function after_event(change!, panel::LayersPanel)
    errormonitor(@async @lock FIGURE_LOCK begin
        change!()
        update!(panel)
    end)
    return
end

## The lines of each card, from the state.

function mapping_lines(panel, layer, entries, columns)
    lines = Any[]
    roles = [entry["role"] for entry in entries]
    property(entry) = property_line(panel, Mapped(layer, entry["role"], entry["label"], entry["transform_expr"]),
        isempty(columns.options) ? CodeField() : columns, entry["value_expr"])
    for role in POSITIONAL_ROLES, entry in entries
        entry["role"] == role && push!(lines, property(entry))
    end
    ## The argument after the last one: `mapping(:x)` can gain a second argument.
    next = something(findlast(in(roles), POSITIONAL_ROLES), 0) + 1
    next <= length(POSITIONAL_ROLES) && push!(lines, NewMapping(layer, POSITIONAL_ROLES[next], String[], columns))
    append!(lines, [property(entry) for entry in entries if !(entry["role"] in POSITIONAL_ROLES)])
    push!(lines, NewMapping(layer, nothing, setdiff(NAMED_ROLES, roles), columns))
    return lines
end

property_line(panel, property, control, code) =
    Property(property, control, code, name(property) in panel.typed || !shows(control, code))

function layer_lines(panel, layer, columns, removable)
    id = layer["id"]
    drawn = !layer["is_statement_only"]
    plottype = layer["plottype_expr"]
    open = panel.open_layer == id
    text = something(layer["name"], isempty(plottype) ? "Layer" : plottype)
    lines = Any[LayerTitle(id, text, layer["visible"], open, drawn, drawn && removable)]
    open || return lines
    drawn && push!(lines, property_line(panel, PlotType(id), Choice(PLOTTYPES), plottype))
    push!(lines, property_line(panel, Analysis(id), Choice(ANALYSES), something(layer["analysis_expr"], "none")))
    push!(lines, Rule("mapping"))
    append!(lines, mapping_lines(panel, id, layer["mapping"], columns))
    drawn || return lines
    push!(lines, Rule("visual"))
    for (key, entry) in layer["visual_kwargs"]
        push!(lines, property_line(panel, Visual(id, key), visual_control(key), entry["expr"]))
    end
    push!(lines, NewVisual(id))
    return lines
end

# The key and the lines of each card, from the top of the panel to its end.
function card_lines(panel::LayersPanel)
    state = panel.state
    columns = get(state, "columns", [])
    columns = Choice([":" * c["name"] for c in columns], [join(c["samples"], ", ") for c in columns])
    heading(text, accent) = Heading(text, accent, !(text in panel.folded))
    cards = Pair{Any, Vector{Any}}[]
    push!(cards, :error => state["error"] === nothing ? [] : [Failure(state["error"])])

    header = Any[heading("Header Mappings", INDIGO)]
    header[1].open && append!(header, mapping_lines(panel, nothing, state["header_mapping"], columns))
    push!(cards, :header => header)

    layers = heading("Layers", TEAL)
    push!(cards, :layers => [layers])
    if layers.open
        removable = count(layer -> !layer["is_statement_only"], state["layers"]) > 1
        append!(cards, [layer["id"] => layer_lines(panel, layer, columns, removable) for layer in state["layers"]])
        push!(cards, :add => [NewLayer()])
    end
    return cards
end

"Show the state of the plot, or the one that the panel has after a change of what it shows."
function update!(panel::LayersPanel, state = panel.state)
    panel.state = state
    ## The window of the panel shows the change once it is complete.
    window = Makie.getscreen(panel.figure.scene)
    window isa Screen || return change_blocks!(panel)
    deferred, window.defer_flush[] = window.defer_flush[], true
    try
        change_blocks!(panel)
    finally
        window.defer_flush[] = deferred
    end
    flush_updates!(window; reconcile_tree = true)
    return
end

function change_blocks!(panel::LayersPanel)
    cards = card_lines(panel)
    rows = [row for card in panel.cards for row in card.rows]
    if first.(cards) != [card.key for card in panel.cards]
        place_cards!(panel, cards)
    end
    before = [card.rows for card in panel.cards]
    take_rows!(panel, last.(cards), rows)
    changed = [card for (card, rows) in zip(panel.cards, before) if card.rows != rows]
    if !isempty(changed)
        suspend!(panel.grid)
        foreach(card -> empty_grid!(card.grid), changed)
        foreach(place_rows!, changed)
        ## Without a message, the row for it takes no space.
        failed = !isempty(first(panel.cards).rows)
        rowsize!(panel.grid, 1, failed ? Makie.Auto() : Fixed(0))
        rowgap!(panel.grid, 1, failed ? 10 : 0)
        arrange!(panel.grid)
        scroll!(panel, panel.scrolled[])
    end
    ## The user has turned on `ƒ`, and types the code next.
    if panel.focus !== nothing
        for card in panel.cards, row in card.rows
            row.line isa Property && subject(row.line) == panel.focus && foreach(focus!, row.blocks)
        end
        panel.focus = nothing
    end
    return
end

focus!(field::Textbox) = Makie.focus!(field)
focus!(block) = nothing

# Give each card a row for each of its lines. A line keeps its row of `rows`, a new line takes one
# that no line needs any more, and only the lines that find none get new blocks.
function take_rows!(panel::LayersPanel, cards, rows)
    unused = copy(rows)
    function take!(fits, line)
        i = findfirst(row -> same_blocks(row.line, line) && fits(row.line), unused)
        return i === nothing ? nothing : popat!(unused, i)
    end
    kept = [[take!(old -> subject(old) == subject(line), line) for line in lines] for lines in cards]
    for (card, lines, kept) in zip(panel.cards, cards, kept)
        card.rows = map(lines, kept) do line, row
            row === nothing || return show!(row, line)
            row = take!(Returns(true), line)
            row === nothing && return Row(panel, line)
            show!(row, line)
            foreach(leave!, row.blocks)
            return row
        end
    end
    foreach(delete!, unused)
    return
end

function show!(row::Row, line)
    before, row.line = row.line, line
    same_values(before, line) || row.show!(line)
    return row
end

# End what the user was doing in a block that now belongs to another line.
leave!(field::Textbox) = Makie.defocus!(field)
leave!(dropdown::Dropdown) = set!(dropdown.is_open, false)
leave!(block) = nothing

# Put the rows of `card` in its grid.
function place_rows!(card::Card)
    Makie.trim!(card.grid)
    for (i, row) in enumerate(card.rows)
        card.grid[i, 1] = row.grid
    end
    ## Titles and rules stand a little apart from the lines around them.
    lines = [row.line for row in card.rows]
    for i in 1:(length(lines) - 1)
        rowgap!(card.grid, i, lines[i + 1] isa Rule ? 11 : lines[i] isa Union{Heading, LayerTitle} ? 9 : 5)
    end
    return
end

function Row(panel::LayersPanel, line)
    row = Row(line, quiet_grid(1, 4), [], identity)
    row.show! = draw!(LinePlace(panel, row, row.grid), line)
    return row
end

# Give an observable a value, if it has another one: each change makes the viewer draw again.
set!(observable, value) = isequal(observable[], value) || (observable[] = value; true)

Base.delete!(row::Row) = foreach(delete!, row.blocks)

# Use each kind of control once, so that Julia compiles this code when it precompiles WgpuMakie.
# `collect!` collects the changes that the window of the panel would send to the viewer.
function click_through!(collect!, panel::LayersPanel)
    show!(state = panel.state) = (update!(panel, state); collect!())
    collect!()
    events = Makie.events(panel.figure)
    for block in blocks(panel)
        block isa Union{Dropdown, Textbox} || continue
        box = block.layoutobservables.computedbbox[]
        events.mouseposition[] = Tuple(Float64.(minimum(box) .+ widths(box) ./ 2))
        for action in (Mouse.press, Mouse.release), _ in 1:(block isa Dropdown ? 2 : 1)
            events.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, action)
            collect!()
        end
    end
    first_layer = panel.open_layer
    push!(panel.typed, (:visual, first_layer, "markersize"), (:visual, first_layer, "color"))
    show!()
    empty!(panel.typed)
    show!()
    for layer in panel.state["layers"]
        panel.open_layer = layer["id"]
        show!()
    end
    show!(merge(panel.state, Dict("columns" => [], "error" => nothing)))
    panel.open_layer = first_layer
    show!()
    scroll!(panel, 40)
    collect!()
    push!(panel.folded, "Layers")
    show!()
    return
end

same_values(a::T, b::T) where {T} = all(f -> isequal(getfield(a, f), getfield(b, f)), fieldnames(T))

blocks(panel::LayersPanel) = [block for card in panel.cards for row in card.rows for block in row.blocks]

function empty_grid!(grid::GridLayout)
    while !isempty(grid.content)
        Makie.GridLayoutBase.remove_from_gridlayout!(first(grid.content))
    end
    return
end

## Placing blocks. Makie computes the layout again after each block that joins it, so the grids of the
## panel wait while it adds blocks, and `arrange!` computes the layout once at the end.

function quiet_grid(size...; kw...)
    grid = GridLayout(size...; tellwidth = false, kw...)
    grid.block_updates = true
    return grid
end

inner_grids(grid::GridLayout) = (cell.content for cell in grid.content if cell.content isa GridLayout)

function suspend!(grid::GridLayout)
    grid.block_updates = true
    foreach(suspend!, inner_grids(grid))
    return
end

# Compute the layout of `grid` and of the grids inside it, from the innermost.
function arrange!(grid::GridLayout)
    foreach(arrange!, inner_grids(grid))
    grid.block_updates = false
    Makie.GridLayoutBase.update!(grid)
    return
end

"""
Make the empty cards of the panel. The layers and the button that adds one lie in a larger card:

    ┌ the edit that failed ┐
    ├ Header Mappings ─────┤
    ├ Layers ──────────────┤
    │ ┌ Scatter ─────────┐ │
    │ ├ Lines ───────────┤ │
    │ └──────────────────┘ │
    │ + Add Layer          │
    └──────────────────────┘
"""
function place_cards!(panel::LayersPanel, cards)
    suspend!(panel.grid)
    foreach(card -> empty_grid!(card.grid), panel.cards)
    foreach(delete!, panel.backgrounds)
    empty!(panel.backgrounds)
    empty_grid!(panel.grid)
    background(color) = push!(panel.backgrounds, Plate(panel.scene; color, strokecolor = BORDER_COLOR,
        corners = (5, 5, 5, 5), tellheight = false))[end]
    padded(sides...) = quiet_grid(; alignmode = Outside(sides...), default_rowgap = 5)

    layers = padded(8, 8, 6, 7)
    panel.grid[3, 1] = background(CARD_COLOR)
    panel.grid[3, 1] = layers
    panel.cards = map(cards) do (key, _)
        grid = key === :header ? padded(8, 8, 6, 6) : key isa Symbol ? padded(0, 0, 0, 0) : padded(6, 6, 4, 4)
        if key === :error
            panel.grid[1, 1] = grid
        elseif key === :header
            panel.grid[2, 1] = background(CARD_COLOR)
            panel.grid[2, 1] = grid
        else
            row = isempty(layers.content) ? 1 : Makie.nrows(layers) + 1
            key isa Symbol || (layers[row, 1] = background(LAYER_COLOR))
            layers[row, 1] = grid
        end
        return Card(key, grid, Row[])
    end
    rowgap!(panel.grid, 10)
    rowgap!(layers, 6)
    return
end

## Drawing: `draw!(place, line)` makes the blocks of a line, and returns the function that shows
## another line in the same blocks. A function that runs later, such as after a click, reads
## `place.row.line`, the line that the blocks show then.

"The place of a line: its row, and the grid in it that takes the blocks."
struct LinePlace
    panel::LayersPanel
    row::Row
    grid::GridLayout
end

# Make a block of the type `B` in the given columns of the line.
function add!(place::LinePlace, B, columns; kw...)
    block = B(place.panel.scene; kw...)
    push!(place.row.blocks, block)
    place.grid[1, columns] = block
    return block
end

const LEFT_CORNERS = (4, 0, 0, 4)
const RIGHT_CORNERS = (0, 4, 4, 0)

# A name, a control, its `ƒ` button and the button at the end of the line, in columns of the same
# width in every line.
function align_columns!(grid)
    colsize!(grid, 1, Fixed(74))
    colsize!(grid, 3, Fixed(22))
    colsize!(grid, 4, Fixed(22))
    colgap!(grid, 1, 4)
    colgap!(grid, 2, 0)
    colgap!(grid, 3, 4)
    return
end

# The functions stop with the scene of the block, when the panel deletes the block.
on_click(f, plate) = on(_ -> f(), plate.blockscene, plate.clicks)

name!(place, text) = add!(place, Label, 1; text, color = MUTED_TEXT, font = TEXT_FONT, fontsize = 13,
    halign = :right, tellwidth = false, tellheight = false)

# A small button in the color of its action, such as `×`.
button!(place, columns, label, color; settings...) = add!(place, Plate, columns; label, labelcolor = color,
    color = with_alpha(color, 0.11), color_hover = with_alpha(color, 0.35), strokecolor = BORDER_COLOR,
    strokecolor_hover = color, fontsize = 15, height = 20, settings...)
remove!(place, columns) = button!(place, columns, "×", CORAL)
plus!(place, columns) = button!(place, columns, "+", TEAL)

# A field for typed text on a dark background, which `commit` receives when the user presses Enter
# or leaves the field. Escape brings back the text from before.
function field!(commit, place, columns, text; hint = "", font = CODE_FONT, corners = (4, 4, 4, 4))
    add!(place, Plate, columns; color = FIELD_COLOR, corners, height = 20)
    field = add!(place, Textbox, columns; stored_string = isempty(text) ? nothing : text, placeholder = isempty(hint) ? " " : hint,
        height = 20, width = nothing, tellwidth = false, font, fontsize = 13, textcolor = VALUE_TEXT,
        textcolor_placeholder = HINT_TEXT, boxcolor = :transparent, boxcolor_hover = :transparent,
        boxcolor_focused = :transparent, bordercolor = :transparent, bordercolor_hover = :transparent,
        bordercolor_focused = INDIGO, borderwidth = 1, cornerradius = 4, textpadding = (4, 4, 2, 2), cursorcolor = :white)
    scene = place.panel.scene
    shown = Ref(text)
    on(field.blockscene, field.focused) do focused
        typed = strip(field.displayed_string[])
        focused || isempty(typed) || typed == shown[] || commit(String(typed))
    end
    on(field.blockscene, Makie.events(scene).keyboardbutton; priority = 75) do button
        field.focused[] && button.key == Keyboard.escape && button.action == Keyboard.press &&
            (field.displayed_string[] = shown[])
        return Consume(false)
    end
    function show_text!(text)
        shown[] = text
        ## Makie's own Escape brings back the stored text. Only the user's Enter should reach its listeners.
        field.stored_string.val = isempty(text) ? nothing : text
        set!(field.displayed_string, text)
    end
    return field, show_text!
end

function dropdown!(pick, place, columns, options::Choice, label; corners = (4, 4, 4, 4), labelcolor = VALUE_TEXT)
    dropdown = add!(place, Dropdown, columns; options = options.options, notes = options.notes, label, corners, labelcolor)
    on(pick, dropdown.blockscene, dropdown.picked)
    return dropdown
end

function show_options!(dropdown, options::Choice)
    set!(dropdown.options, options.options)
    set!(dropdown.notes, options.notes)
    return
end

function draw!(place::LinePlace, line::Failure)
    width = widths(place.panel.scene.viewport[])[1] - 17
    message(line) = wrap(line.text, TEXT_FONT, 13, width; lines = 5)
    label = add!(place, Label, 1:4; text = message(line), color = CORAL, font = TEXT_FONT,
        fontsize = 13, justification = :left, halign = :left, tellwidth = false)
    return line -> label.text[] = message(line)
end

const DOWN_ARROW = [Point2f[(-4.5, 4), (4.5, 4), (0, -4)]]
const SIDE_ARROW = [Point2f[(-4, 4.5), (-4, -4.5), (4, 0)]]
arrow(open) = open ? DOWN_ARROW : SIDE_ARROW
arrow!(place, column, open) = add!(place, Plate, column; width = 10, height = 18, tellwidth = true,
    drawing = arrow(open), drawingcolor = VALUE_TEXT)

function draw!(place::LinePlace, line::Heading)
    (; panel, grid) = place
    add!(place, Box, 1; width = 3, height = 13, color = line.accent, strokewidth = 0, cornerradius = 1.5)
    fold = arrow!(place, 2, line.open)
    text = add!(place, Plate, 3:4; label = line.text, labelcolor = :white, align = :left, padding = 0, height = 18)
    colgap!(grid, 4)
    for plate in (fold, text)
        on_click(plate) do
            (; line) = place.row
            after_event(panel) do
                line.open ? push!(panel.folded, line.text) : delete!(panel.folded, line.text)
            end
        end
    end
    return function (line)
        set!(fold.drawing, arrow(line.open))
        set!(text.label, line.text)
    end
end

function draw!(place::LinePlace, line::Rule)
    label = add!(place, Label, 1; text = line.text, color = :white, font = TEXT_FONT, fontsize = 13)
    add!(place, Box, 2:4; height = 1, color = BORDER_COLOR, strokewidth = 0)
    colgap!(place.grid, 1, 5)
    colgap!(place.grid, 2, 0)
    colgap!(place.grid, 3, 0)
    return line -> set!(label.text, line.text)
end

const CHECK_MARK = [Point2f[(-4, 0.6), (-3.2, 1.4), (-1, -1.8), (3.6, 4), (4.4, 3.3), (-1, -3.6)]]
const GRIP_DOTS = [Point2f[(x - 1, y - 1), (x + 1, y - 1), (x + 1, y + 1), (x - 1, y + 1)] for x in (-1.8, 1.8) for y in (-4, 0, 4)]

function draw!(place::LinePlace, line::LayerTitle)
    (; panel, grid) = place
    function fold()
        (; line) = place.row
        after_event(() -> panel.open_layer = line.open ? nothing : line.layer, panel)
    end
    colsize!(grid, 3, Makie.Auto())
    checkcolor(visible) = visible ? VALUE_TEXT : rgb(0, 0, 0, 0)
    if line.drawn
        layers = quiet_grid(1, 2)
        grid[1, 1] = layers
        inner = LinePlace(panel, place.row, layers)
        grip!(inner)
        check = add!(inner, Plate, 2; width = 14, height = 14, tellwidth = true, corners = (3, 3, 3, 3),
            color = rgb(60, 60, 60), color_hover = rgb(75, 75, 75), drawing = CHECK_MARK, drawingcolor = checkcolor(line.visible))
        colgap!(layers, 7)
        on_click(check) do
            (; line) = place.row
            send!(panel, command("set_layer_visible"; layer_id = line.layer, visible = !line.visible))
        end
    end
    title = add!(place, Plate, 2; label = line.text, align = :left, height = 20)
    side = arrow!(place, 3, line.open)
    on_click(fold, title)
    on_click(fold, side)
    if line.removable
        on_click(() -> send!(panel, command("remove_layer"; layer_id = place.row.line.layer)), remove!(place, 4))
    end
    colsize!(grid, 1, line.drawn ? Fixed(29) : Fixed(0))
    colsize!(grid, 3, Fixed(10))
    colsize!(grid, 4, Fixed(line.removable ? 22 : 0))
    colgap!(grid, 6)
    return function (line)
        set!(title.label, line.text)
        set!(side.drawing, arrow(line.open))
        line.drawn && set!(check.drawingcolor, checkcolor(line.visible))
    end
end

# The dots at the start of a layer's title, which the user drags to another layer to move the layer
# there. A line shows where the layer will land.
function grip!(place::LinePlace)
    (; panel, row) = place
    grip = add!(place, Plate, 1; width = 8, height = 18, tellwidth = true, drawing = GRIP_DOTS, drawingcolor = MUTED_TEXT)
    target = Observable{Any}(nothing)      # the card of the layer under the pointer
    cards() = [card for card in panel.cards if card.key isa Integer && first(card.rows).line.drawn]
    place_of(key) = findfirst(card -> card.key == key, cards())
    landing = lift(grip.blockscene, target) do target
        target === nothing && return fill(Point2f(0), 2)
        box = target.grid.layoutobservables.computedbbox[]
        y = place_of(target.key) < place_of(row.line.layer) ? maximum(box)[2] : minimum(box)[2]
        [Point2f(minimum(box)[1], y), Point2f(maximum(box)[1], y)]
    end
    translate!(lines!(grip.blockscene, landing; color = TEAL, linewidth = 2, inspectable = false,
        visible = lift(!isnothing, grip.blockscene, target)), 0, 0, 100)
    mouse = Makie.addmouseevents!(grip.blockscene, grip.layoutobservables.computedbbox)
    Makie.onmouseleftdrag(mouse) do event
        found = findfirst(card -> Point2f(minimum(card.grid.layoutobservables.computedbbox[])[1] + 1, event.px[2]) in
            card.grid.layoutobservables.computedbbox[], cards())
        target[] = found === nothing || cards()[found].key == row.line.layer ? nothing : cards()[found]
        return Consume(true)
    end
    Makie.onmouseleftdragstop(mouse) do _
        if target[] !== nothing
            (; layer) = row.line
            order = [entry["id"] for entry in panel.state["layers"]]
            delta = findfirst(==(target[].key), order) - findfirst(==(layer), order)
            target[] = nothing
            send!(panel, command("move_layer"; layer_id = layer, delta))
        end
        return Consume(true)
    end
    return grip
end

function draw!(place::LinePlace, line::Property)
    (; panel, grid) = place
    align_columns!(grid)
    label = name!(place, title(line.property))
    edit(code) = code == place.row.line.code || send!(panel, change(place.row.line.property, code))
    ## A click on `ƒ` changes between the control and a field with the code of the value.
    function type_code(typed)
        key = subject(place.row.line)
        after_event(panel) do
            typed ? push!(panel.typed, key) : delete!(panel.typed, key)
            typed && (panel.focus = key)
        end
    end
    show_value! = if line.typed || line.control isa CodeField
        _, show_code! = field!(edit, place, line.control isa CodeField ? (2:3) : 2, line.code;
            corners = line.control isa CodeField ? (4, 4, 4, 4) : LEFT_CORNERS)
        (_, code) -> show_code!(code)
    else
        control!(edit, () -> type_code(true), place, line.control, line.code)
    end
    if !(line.control isa CodeField)
        color, labelcolor = line.typed ? (rgb(40, 96, 92), :white) : (rgb(52, 58, 70), TEAL)
        toggle = button!(place, 3, "ƒ", TEAL; labelcolor, color, color_hover = mix(color, TEAL, 0.25), corners = RIGHT_CORNERS)
        on_click(() -> type_code(!line.typed), toggle)
    end
    if removal(line.property) !== nothing
        on_click(() -> send!(panel, removal(place.row.line.property)), remove!(place, 4))
    end
    return function (line)
        set!(label.text, title(line.property))
        show_value!(line.control, line.code)
    end
end

"""
Make the control of a property with the value `code`. It calls `edit(code)` with each new value, and
`type_code()` when the user wants to type the value. Returns the function that shows a value of another
control of the same type, such as another list of options.
"""
function control!(edit, type_code, place, control::Choice, code)
    dropdown = dropdown!(edit, place, 2, control, code; corners = LEFT_CORNERS)
    return function (control, code)
        show_options!(dropdown, control)
        set!(dropdown.label, code)
    end
end

function control!(edit, type_code, place, ::ColormapChoice, code)
    colors(code) = Makie.to_color.(Makie.resample_cmap(Symbol(code[2:end]), 5))
    strip = [Point2f[(x, -5), (x + 4.4, -5), (x + 4.4, 5), (x, 5)] for x in range(-11; step = 4.4, length = 5)]
    inner = quiet_grid(1, 2)
    place.grid[1, 2] = inner
    inside = LinePlace(place.panel, place.row, inner)
    preview = add!(inside, Plate, 1; width = 22, height = 20, tellwidth = true, drawing = strip, drawingcolor = colors(code))
    dropdown = dropdown!(edit, inside, 2, Choice(COLORMAPS), code; corners = LEFT_CORNERS)
    colgap!(inner, 4)
    return function (_, code)
        set!(preview.drawingcolor, colors(code))
        set!(dropdown.label, code)
    end
end

function control!(edit, type_code, place, ::Swatch, code)
    inner = quiet_grid(1, 2)
    place.grid[1, 2] = inner
    inside = LinePlace(place.panel, place.row, inner)
    swatch = add!(inside, Plate, 1; width = 40, height = 20, tellwidth = true, corners = (2, 2, 2, 2),
        color = _color(code), strokecolor = rgb(60, 60, 60))
    text = add!(inside, Plate, 2; label = code, labelcolor = MUTED_TEXT, align = :left, padding = 0, height = 20)
    colgap!(inner, 6)
    on_click(type_code, swatch)
    on_click(type_code, text)
    return function (_, code)
        set!(swatch.color, _color(code))
        set!(text.label, code)
    end
end

function control!(edit, type_code, place, control::Drag, code)
    plate = add!(place, Plate, 2; label = code, color = CONTROL_COLOR, color_hover = HOVER_COLOR,
        corners = LEFT_CORNERS, height = 20)
    start = Ref((0.0, 0.0))      # the position of the pointer and the value when the drag began
    mouse = Makie.addmouseevents!(plate.blockscene, plate.layoutobservables.computedbbox)
    Makie.onmouseleftdragstart(mouse) do event
        start[] = (event.prev_px[1], parse(Float64, plate.label[]))
        return Consume(true)
    end
    Makie.onmouseleftdrag(mouse) do event
        x, value = start[]
        (; control) = place.row.line
        code = number_code(clamp(value + (event.px[1] - x) * control.step, control.low, control.high), control.step)
        if code != plate.label[]
            plate.label[] = code
            edit(code)
        end
        return Consume(true)
    end
    on_click(type_code, plate)
    return (_, code) -> set!(plate.label, code)
end

# The number as code, at a multiple of `step`: `9`, `9.5` or `0.82`.
function number_code(value, step)
    value = round(round(value / step) * step; digits = 3)
    return isinteger(value) ? string(Int(value)) : string(value)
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
        identity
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

function draw!(place::LinePlace, ::NewLayer)
    plate = add!(place, Plate, 1; label = "+ Add Layer", color = CONTROL_COLOR, color_hover = HOVER_COLOR,
        height = 20, width = 76, tellwidth = true, halign = :left)
    colsize!(place.grid, 1, Fixed(76))
    on_click(() -> send!(place.panel, command("add_layer"; plottype_expr = "Scatter")), plate)
    return identity
end
