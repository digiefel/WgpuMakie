# The panel of the plot editor. A tab describes what the panel shows as *lines*, one for each row of
# controls, in *cards*, the rounded boxes around them:
#
#     ┌ :header ────────────────┐   CardLines(:header, [
#     │ ▼ Header Mappings       │       Heading(:header, "Header Mappings", INDIGO, true),
#     │      x  [:month   ▼] ƒ ×│       Property(Mapped(nothing, "x", …), columns, ":month", …),
#     └─────────────────────────┘       … ])
#
# After each change of the figure, the panel compares the new lines with the ones that it shows. Making
# the blocks of a line takes far longer than showing other values in them, so a new line takes over the
# blocks of a line that has gone, if they fit. For example, when the user opens the second layer, the
# controls of the first layer move there.

"The lines of a card. The card lies in the card with the key `outer`, or directly in the panel."
struct CardLines
    key::Any
    lines::Vector{Any}
    ## The background, or `nothing` for lines without a box around them.
    color::Union{Nothing, RGBAf}
    outer::Any
end
CardLines(key, lines; color = CARD_COLOR, outer = nothing) = CardLines(key, lines, color, outer)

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
    const outer::Any
    const grid::GridLayout
    rows::Vector{Row}
end

# What the panel shows for one tab. Making the controls of a tab takes far longer than showing them
# again, so each tab keeps its own, in an area that the panel hides while another tab shows.
mutable struct Page
    const area::ScrollArea
    # The grid of the cards, and its place, which follows the window while the page shows.
    const grid::GridLayout
    const bbox::Observable{Rect2f}
    cards::Vector{Card}
    # The rows that no line needs now. They wait outside the window for the next line that they fit.
    spare::Vector{Row}
    # The rounded shapes behind the cards.
    backgrounds::Vector{Plate}
end

"A tab of the panel. `cards(panel, tab)` returns the `CardLines` that it shows."
abstract type Tab end

"""
The panel of the plot editor for the figure of `screen`: `figure` is the Makie figure that holds its
controls. Make one with [`plot_editor`](@ref).
"""
mutable struct PlotEditor
    const screen::Screen
    # Grafico's editor of the figure, which runs the edits and holds what the panel shows.
    const editor::Any
    const figure::Figure
    # The part of the window below the bar, which the pages share.
    const below::Scene
    # The bar above the cards: a button for each tab, and those of undo and redo.
    const bar::Dict{Any, Plate}
    const tab_title::Label
    state::Dict{String, Any}
    tab::Tab
    # The page of each tab that the user has opened, and the one that shows.
    const pages::Dict{Tab, Page}
    page::Page
    # The layer or the plot whose controls show.
    open_item::Union{Nothing, LayerItem, PlotItem}
    # The keys of the headings that the user folded, or unfolded if they start folded.
    const toggled::Set{Any}
    # The settings whose value the user types as code.
    const typed::Set{Any}
    # The setting whose field takes the keyboard once the panel has made it.
    focus::Any
    # Whether a task already waits to show the last change of the figure.
    const refreshing::Threads.Atomic{Bool}
end

"""
    plot_editor(figure) -> PlotEditor

Make the panel of the plot editor for a displayed figure. Show it with `display(editor)`, in a window
of its own. An edit in the panel changes the figure, and a change of the figure from the code or from
the editor inside its own window shows in the panel.

For a figure of a Grafico plot, an edit changes the plot and its code. For any other Makie figure, it
changes the attributes of the axes and the plots, once the figure has an editor, which
`Grafico.editor(figure)` makes. Ctrl+Z in the panel, or Cmd+Z on macOS, takes back the last edit: it
moves the figure back along `Grafico.timeline(figure)`.
"""
function plot_editor(figure::Figure)
    screen = Makie.getscreen(figure.scene)
    screen isa Screen || throw(ArgumentError("Display the figure with WgpuMakie before you make its editor panel."))
    editor = _editor(screen)
    editor === nothing && throw(ArgumentError("The figure has no editor yet. Make it with `Grafico.editor(figure)`."))
    panel = PlotEditor(screen, editor, editor(Dict{String, Any}("cmd" => "read_state")))
    follows = [
        on(state -> update!(panel, state), editor.state),
        ## A zoom, or code that changes an axis, sends an update of the window and no new state.
        on(_ -> is_live(panel, panel.tab) && refresh!(panel), screen.updated),
        on(_ -> refresh!(panel), editor.selection),
        on(_ -> refresh!(panel), editor.brush_selection),
    ]
    ## Once the user closes the window of the panel, nothing needs the updates.
    on(open -> open || foreach(off, follows), Makie.events(panel.figure).window_open)
    return panel
end
plot_editor(figure::Makie.FigureAxisPlot) = plot_editor(figure.figure)

"Whether the tab shows values that Makie holds, which change without a new state of the editor."
is_live(panel, ::Tab) = false

const BAR_HEIGHT = 52
const PANEL_SIZE = (300, 760)

# The panel that shows `state`, the state of `editor`, for the figure of `screen`.
function PlotEditor(screen::Screen, editor, state)
    window = Figure(; size = PANEL_SIZE, backgroundcolor = PANEL_COLOR)
    below = lift(v -> Rect2i(0, 0, widths(v)[1], max(widths(v)[2] - BAR_HEIGHT, 1)), window.scene, window.scene.viewport)
    below = Scene(window.scene; viewport = below, camera = campixel!)
    tabs = available_tabs(state)
    bar, tab_title = draw_bar!(window.scene, tabs)
    page = Page(below)
    panel = PlotEditor(screen, editor, window, below, bar, tab_title, state, first(tabs), Dict{Tab, Page}(first(tabs) => page), page,
        nothing, Set{Any}(), Set{Any}(), nothing, Threads.Atomic{Bool}(false))
    panel.open_item = first_item(panel)
    listen_to_bar!(panel, tabs)
    on(_ -> fit!(panel.page), below, below.viewport)
    @lock FIGURE_LOCK update!(panel)
    return panel
end

function Page(below::Scene)
    ## All the cards are in one scene, so WgpuMakie sorts them by height, and an open list covers them.
    area = ScrollArea(below)
    bbox = Observable(Rect2f(0, 0, 1, 1); ignore_equal_values = true)
    grid = GridLayout(; bbox, valign = :top, tellheight = false, parent = nothing)
    page = Page(area, grid, bbox, Card[], Row[], Plate[])
    fit!(page)
    on(_ -> page.area.visible && fit!(page), area.scene, area.scene.viewport)
    return page
end

# Give the cards the width of the window.
function fit!(page::Page)
    window, room = page.area.parent.viewport[], page.area.scene.viewport[]
    page.bbox[] = Rect2f(9, 0, widths(window)[1] - 17, widths(room)[2] - 4)
    return
end

# Show the page of the present tab, and hide the one before.
function turn_page!(panel::PlotEditor)
    page = get!(() -> Page(panel.below), panel.pages, panel.tab)
    page === panel.page && return page
    foreach(row -> foreach(leave!, row.blocks), rows(panel.page))
    set_visible!(panel.page.area, false)
    panel.page = page
    fit!(page)
    set_visible!(page.area, true)
    return page
end

rows(page::Page) = [row for card in page.cards for row in card.rows]

function Base.display(panel::PlotEditor)
    screen = display(Screen(; title = "Plot editor", visible = true, toolbar = false), panel.figure)
    errormonitor(@async make_pages!(() -> isopen(screen), panel))
    return screen
end

# Make the pages that the user has not opened yet, so that a click on their tab shows them at once. The
# task makes one row at a time and lets others run in between, so it never delays the user for long. It
# stops once `goes_on()` is false, such as after the user closes the window.
function make_pages!(goes_on, panel::PlotEditor)
    for tab in available_tabs(panel.state)
        page = @lock FIGURE_LOCK begin
            haskey(panel.pages, tab) && continue
            page = Page(panel.below)
            set_visible!(page.area, false)
            panel.pages[tab] = page
        end
        lines = [line for card in cards(panel, tab)::Vector{CardLines} for line in card.lines]
        for step in 1:(length(lines) + 1)
            sleep(0.005)
            @lock FIGURE_LOCK begin
                goes_on() || return
                ## The user has opened the tab, which made the rest.
                page === panel.page && break
                in_one_update(panel) do
                    if step <= length(lines)
                        row = Row(panel, page, lines[step])
                        put_aside!(row)
                        push!(page.spare, row)
                    else
                        fill_page!(panel, page, tab)
                    end
                end
            end
        end
    end
    return
end
Base.show(io::IO, panel::PlotEditor) = print(io, "PlotEditor(", title(panel.tab), ")")

# Send a command to the screen of the figure, as the editor in the viewer does. The task of that
# screen runs it after the present event, because the edit can delete the control that sent it.
send!(panel::PlotEditor, cmd) =
    _enqueue_viewer_event!(panel.screen, Dict{String, Any}("op" => "editor_command", "command" => cmd))
send!(::PlotEditor, ::Nothing) = nothing

# Run `change!`, which changes what the panel shows and not the figure, after the present event.
function after_event(change!, panel::PlotEditor)
    errormonitor(@async @lock FIGURE_LOCK begin
        change!()
        update!(panel)
    end)
    return
end

# Show what changed in the figure, once for all the changes that happen before the task runs.
function refresh!(panel::PlotEditor)
    Threads.atomic_xchg!(panel.refreshing, true) && return
    errormonitor(@async begin
        panel.refreshing[] = false
        @lock FIGURE_LOCK update!(panel)
    end)
    return
end

"Show the tab `tab`, such as `StyleTab()`."
function show_tab!(panel::PlotEditor, tab::Tab)
    panel.tab = tab
    update!(panel)
    return
end

"The line that folds the lines after it, and whether they show."
heading(panel, key, text, accent; open = true) = Heading(key, text, accent, open != (key in panel.toggled))

"A line for the setting, with the control if it can show the value `code`, and else with a field."
property_line(panel, setting, control, code; removable = removal(setting) !== nothing) =
    Property(setting, control, code, name(setting) in panel.typed || !shows(control, code), removable)

"""
Show the state of the figure, or the one that the panel has after a change of what it shows. For
example, the user has opened another layer.
"""
function update!(panel::PlotEditor, state = panel.state)
    panel.state = state
    in_one_update(() -> change_blocks!(panel), panel)
    return
end

# Run `change!`, after which the window of the panel shows all of its changes at once.
function in_one_update(change!, panel::PlotEditor)
    window = Makie.getscreen(panel.figure.scene)
    window isa Screen || return change!()
    deferred, window.defer_flush[] = window.defer_flush[], true
    try
        change!()
    finally
        window.defer_flush[] = deferred
    end
    flush_updates!(window)
    return
end

function change_blocks!(panel::PlotEditor)
    show_bar!(panel)
    page = turn_page!(panel)
    fill_page!(panel, page, panel.tab)
    ## The user has turned on `ƒ`, and types the code next.
    if panel.focus !== nothing
        for row in rows(page)
            row.line isa Property && subject(row.line) == panel.focus && foreach(focus!, row.blocks)
        end
        panel.focus = nothing
    end
    return
end

# Show the lines of `tab` in `page`.
function fill_page!(panel::PlotEditor, page::Page, tab::Tab)
    failure = panel.state["error"] === nothing ? [] : [Failure(panel.state["error"])]
    lines = [CardLines(:error, failure; color = nothing); cards(panel, tab)::Vector{CardLines}]
    present = rows(page)
    if [card.key for card in lines] != [card.key for card in page.cards]
        place_cards!(page, lines)
    end
    before = [card.rows for card in page.cards]
    spare = copy(page.spare)
    take_rows!(panel, page, [card.lines for card in lines], [present; spare])
    changed = [card for (card, rows) in zip(page.cards, before) if card.rows != rows]
    if !isempty(changed)
        suspend!(page.grid)
        foreach(card -> empty_grid!(card.grid), changed)
        foreach(put_aside!, setdiff(page.spare, spare))
        foreach(place_rows!, changed)
        ## Without a message, the row for it takes no space.
        failed = !isempty(first(page.cards).rows)
        rowsize!(page.grid, 1, failed ? Makie.Auto() : Fixed(0))
        Makie.nrows(page.grid) > 1 && rowgap!(page.grid, 1, failed ? 10 : 0)
        arrange!(page.grid)
        height = something(Makie.GridLayoutBase.determinedirsize(page.grid, Makie.GridLayoutBase.Row()), 0.0f0)
        content_height!(page.area, height + 13)
    end
    return
end

focus!(field::Textbox) = Makie.focus!(field)
focus!(block) = nothing

# Give each card a row for each of its lines. A line keeps its row of `rows`, a new line takes one
# that no line needs any more, and only the lines that find none get new blocks.
function take_rows!(panel::PlotEditor, page::Page, cards, rows)
    unused = copy(rows)
    function take!(fits, line)
        i = findfirst(row -> same_blocks(row.line, line) && fits(row.line), unused)
        return i === nothing ? nothing : popat!(unused, i)
    end
    kept = [[take!(old -> subject(old) == subject(line), line) for line in lines] for lines in cards]
    for (card, lines, kept) in zip(page.cards, cards, kept)
        card.rows = map(lines, kept) do line, row
            row === nothing || return show!(row, line)
            row = take!(Returns(true), line)
            row === nothing && return Row(panel, page, line)
            show!(row, line)
            foreach(leave!, row.blocks)
            return row
        end
    end
    page.spare = unused
    return
end

function put_aside!(row::Row)
    foreach(leave!, row.blocks)
    ## A field can still hold a text that the user typed, and that the figure did not take.
    row.show!(row.line)
    resume!(row.grid)
    box = row.grid.layoutobservables.suggestedbbox
    box[] = Rect2f(Point2f(-10_000, 0), widths(box[]))
    return
end

function show!(row::Row, line)
    before, row.line = row.line, line
    same_values(before, line) || row.show!(line)
    return row
end

same_values(a::T, b::T) where {T} = all(f -> isequal(getfield(a, f), getfield(b, f)), fieldnames(T))

# End what the user was doing in a block that now belongs to another line.
leave!(field::Textbox) = field.focused[] && Makie.defocus!(field)
leave!(block::Union{Dropdown, ColorButton}) = set!(block.is_open, false)
leave!(block) = nothing

# Put the rows of `card` in its grid.
function place_rows!(card::Card)
    Makie.trim!(card.grid)
    for (i, row) in enumerate(card.rows)
        card.grid[i, 1] = row.grid
    end
    for i in 1:(length(card.rows) - 1)
        rowgap!(card.grid, i, line_gap(card.rows[i].line, card.rows[i + 1].line))
    end
    return
end

function Row(panel::PlotEditor, page::Page, line)
    row = Row(line, quiet_grid(1, 4), [], identity)
    row.show! = draw!(LinePlace(panel, page, row, row.grid), line)
    return row
end

# Give an observable a value, if it has another one: each change makes the viewer draw again.
# `inferencebarrier` hides the types of attributes that can hold any value. Without it, a package that
# adds a method to `isequal` makes Julia compile every caller of `set!` again.
set!(observable, value) =
    Base.inferencebarrier(isequal)(observable[], value)::Bool || (Base.inferencebarrier(setindex!)(observable, value); true)

blocks(panel::PlotEditor) = [block for row in rows(panel.page) for block in row.blocks]

## Placing blocks. Makie computes the layout again after each block that joins it, so the grids of the
## panel wait while it adds blocks, and `arrange!` computes the layout once at the end.

function empty_grid!(grid::GridLayout)
    while !isempty(grid.content)
        Makie.GridLayoutBase.remove_from_gridlayout!(first(grid.content))
    end
    return
end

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

function resume!(grid::GridLayout)
    grid.block_updates = false
    foreach(resume!, inner_grids(grid))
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
Make the empty cards of the panel. A card that holds others has its own lines in its first row. For
example, the layers of a plot and the button that adds one lie in the card `:layers`:

    ┌ :error ──────────────┐
    ├ :header ─────────────┤
    ├ :layers ─────────────┤
    │ ┌ LayerItem(1) ────┐ │
    │ ├ LayerItem(2) ────┤ │
    │ └──────────────────┘ │
    │ :add                 │
    └──────────────────────┘
"""
function place_cards!(page::Page, lines)
    suspend!(page.grid)
    foreach(card -> empty_grid!(card.grid), page.cards)
    foreach(delete!, page.backgrounds)
    empty!(page.backgrounds)
    empty_grid!(page.grid)
    Makie.trim!(page.grid)
    padded(sides...) = quiet_grid(; alignmode = Outside(sides...), default_rowgap = 5)
    ## Put a grid in the next row of `outer`, with the background of `card` behind it.
    function add_row!(outer, card, grid)
        row = isempty(outer.content) ? 1 : Makie.nrows(outer) + 1
        if card.color !== nothing
            background = Plate(page.area.scene; card.color, strokecolor = BORDER_COLOR, corners = (5, 5, 5, 5), tellheight = false)
            ## Rows that the page made before lie above it too.
            translate!(background.blockscene, 0, 0, -50)
            push!(page.backgrounds, background)
            outer[row, 1] = background
        end
        outer[row, 1] = grid
        return grid
    end
    around = Dict{Any, GridLayout}(card.outer => quiet_grid(; alignmode = Outside(8, 8, 6, 7), default_rowgap = 6)
        for card in lines if card.outer !== nothing)
    page.cards = map(lines) do card
        outer = card.outer === nothing ? page.grid : around[card.outer]
        if haskey(around, card.key)
            grid = padded(0, 0, 0, 0)
            around[card.key][1, 1] = grid
            add_row!(outer, card, around[card.key])
        else
            grid = card.color === nothing ? padded(0, 0, 0, 0) : card.outer === nothing ? padded(8, 8, 6, 6) : padded(6, 6, 4, 4)
            add_row!(outer, card, grid)
        end
        return Card(card.key, card.outer, grid, Row[])
    end
    rowgap!(page.grid, 10)
    foreach(grid -> rowgap!(grid, 6), values(around))
    return
end

## The bar above the cards. It does not scroll.

function draw_bar!(window::Scene, tabs)
    strip = lift(v -> Rect2i(0, max(widths(v)[2] - BAR_HEIGHT, 0), widths(v)[1], BAR_HEIGHT), window, window.viewport)
    scene = Scene(window; viewport = strip, camera = campixel!)
    ## Buttons of 26 points from the left, and undo and redo at the right.
    place(x, from_right) = lift(v -> Rect2f((from_right ? widths(v)[1] - x - 26 : x), 23, 26, 22), scene, scene.viewport)
    button(bbox, drawing) = Plate(scene; bbox, drawing, drawingcolor = fill(MUTED_TEXT, length(drawing)), color_hover = HOVER_COLOR)
    bar = Dict{Any, Plate}(tab => button(place(9 + 29(i - 1), false), icon(tab)) for (i, tab) in enumerate(tabs))
    bar[:redo] = button(place(8, true), REDO_ICON)
    bar[:undo] = button(place(37, true), UNDO_ICON)
    title = Label(scene; text = "", bbox = lift(v -> Rect2f(13, 2, widths(v)[1] - 26, 16), scene, scene.viewport),
        halign = :left, font = TEXT_FONT, fontsize = 12, color = MUTED_TEXT)
    return bar, title
end

function listen_to_bar!(panel::PlotEditor, tabs)
    (; bar) = panel
    for tab in tabs
        on_click(() -> after_event(() -> show_tab!(panel, tab), panel), bar[tab])
    end
    on_click(() -> send!(panel, command("seek"; to = "previous_step")), bar[:undo])
    on_click(() -> send!(panel, command("seek"; to = "next_step")), bar[:redo])
    events = Makie.events(panel.figure)
    on(panel.figure.scene, events.keyboardbutton) do event
        control = !isdisjoint(events.keyboardstate, (Keyboard.left_control, Keyboard.right_control, Keyboard.left_super, Keyboard.right_super))
        ## In a text field, the user types, and has not sent the edit yet.
        typing = any(block -> block isa Textbox && block.focused[], blocks(panel))
        (event.action == Keyboard.press && control && !typing) || return Consume(false)
        shift = !isdisjoint(events.keyboardstate, (Keyboard.left_shift, Keyboard.right_shift))
        event.key == Keyboard.z && send!(panel, command("seek"; to = shift ? "next_step" : "previous_step"))
        event.key == Keyboard.y && send!(panel, command("seek"; to = "next_step"))
        return Consume(event.key in (Keyboard.z, Keyboard.y))
    end
    return
end

function show_bar!(panel::PlotEditor)
    can_go(step) = get(panel.state, step, nothing) !== nothing
    paint!(plate, color) = set!(plate.drawingcolor, fill(color, length(plate.drawing[])))
    for (key, plate) in panel.bar
        key isa Tab || continue
        set!(plate.color, key == panel.tab ? CHOSEN_COLOR : with_alpha(PANEL_COLOR, 0))
        paint!(plate, key == panel.tab ? RGBAf(1, 1, 1, 1) : MUTED_TEXT)
    end
    paint!(panel.bar[:undo], can_go("previous_step") ? VALUE_TEXT : BORDER_COLOR)
    paint!(panel.bar[:redo], can_go("next_step") ? VALUE_TEXT : BORDER_COLOR)
    set!(panel.tab_title.text, title(panel.tab))
    return
end
