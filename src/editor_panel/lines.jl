# The kinds of lines. `draw!(place, line)` makes the blocks of a line, and returns the function that
# shows another line in the same blocks.

"Whether the blocks that show the line `a` can show `b`, once `show!` gives them its values."
same_blocks(a, b) = false

"What a line is about, which stays the same when its values change."
subject(line) = nothing

"The space between a line and the next one, in points."
line_gap(line, next) = 5

## The message of an edit that failed.
struct Failure
    text::String
end
same_blocks(::Failure, ::Failure) = true

content_width(place) = widths(place.page.area.parent.viewport[])[1] - 17

function draw!(place::LinePlace, line::Failure)
    message(line) = wrap(line.text, TEXT_FONT, 13, content_width(place); lines = 5)
    label = add!(place, Label, 1:4; text = message(line), color = CORAL, font = TEXT_FONT,
        fontsize = 13, justification = :left, halign = :left, tellwidth = false)
    return line -> label.text[] = message(line)
end

"A sentence for the user."
struct Note
    text::String
end
same_blocks(::Note, ::Note) = true

function draw!(place::LinePlace, line::Note)
    message(line) = wrap(line.text, TEXT_FONT, 12, content_width(place) - 20; lines = 5)
    label = add!(place, Label, 1:4; text = message(line), color = MUTED_TEXT, font = TEXT_FONT, fontsize = 12,
        justification = :left, halign = :left, tellwidth = false)
    return line -> set!(label.text, message(line))
end

"The title of a card, or of some of its lines, which folds what comes after it."
struct Heading
    key::Any
    text::String
    ## The color of the mark before the title of a card, or `nothing` for a title inside a card.
    accent::Union{Nothing, RGBAf}
    open::Bool
end
same_blocks(a::Heading, b::Heading) = a.accent == b.accent
subject(line::Heading) = line.key
line_gap(::Heading, next) = 9

arrow(open) = open ? DOWN_ARROW : SIDE_ARROW
arrow!(place, column, open) = add!(place, Plate, column; width = 10, height = 18, tellwidth = true,
    drawing = arrow(open), drawingcolor = [VALUE_TEXT])

function draw!(place::LinePlace, line::Heading)
    (; panel, grid) = place
    line.accent === nothing || add!(place, Box, 1; width = 3, height = 13, color = line.accent, strokewidth = 0, cornerradius = 1.5)
    colsize!(grid, 1, Fixed(line.accent === nothing ? 0 : 3))
    fold = arrow!(place, 2, line.open)
    text = add!(place, Plate, 3:4; label = line.text, labelcolor = line.accent === nothing ? VALUE_TEXT : :white,
        align = :left, padding = 0, height = 18)
    colgap!(grid, 4)
    for plate in (fold, text)
        on_click(plate) do
            (; key) = place.row.line
            after_event(() -> key in panel.toggled ? delete!(panel.toggled, key) : push!(panel.toggled, key), panel)
        end
    end
    return function (line)
        set!(fold.drawing, arrow(line.open))
        set!(text.label, line.text)
    end
end

"A name with a rule after it."
struct Rule
    text::String
end
same_blocks(::Rule, ::Rule) = true
subject(line::Rule) = line.text
line_gap(line, ::Rule) = 11
line_gap(::Heading, ::Rule) = 11

function draw!(place::LinePlace, line::Rule)
    label = add!(place, Label, 1; text = line.text, color = :white, font = TEXT_FONT, fontsize = 13)
    add!(place, Box, 2:4; height = 1, color = BORDER_COLOR, strokewidth = 0)
    colgap!(place.grid, 1, 5)
    colgap!(place.grid, 2, 0)
    colgap!(place.grid, 3, 0)
    return line -> set!(label.text, line.text)
end

"The name, the control and the value of one setting."
struct Property
    setting::Setting
    control::Control
    code::String
    ## Whether the user turned on `ƒ`, to type code in place of the control, or the control cannot show the value.
    typed::Bool
    ## Whether the line has the button that removes the setting.
    removable::Bool
end
## `Segments` with another number of options need other blocks.
blocks_of(control::Control) = typeof(control)
blocks_of(control::Segments) = length(control.options)
## `removable` can change without new blocks: the first edit of a setting often gives it a value that
## the user can remove, and the user may still be dragging in the control.
same_blocks(a::Property, b::Property) = (blocks_of(a.control), a.typed) == (blocks_of(b.control), b.typed)
subject(line::Property) = name(line.setting)

function draw!(place::LinePlace, line::Property)
    (; panel, grid) = place
    align_columns!(grid)
    label = name!(place, title(line.setting))
    edit(code) = code == place.row.line.code || send!(panel, change(place.row.line.setting, code))
    ## A click on `ƒ` changes between the control and a field with the code of the value.
    function type_code(typed)
        key = subject(place.row.line)
        after_event(panel) do
            typed ? push!(panel.typed, key) : delete!(panel.typed, key)
            typed && (panel.focus = key)
        end
    end
    has_toggle = takes_code(line.control)
    show_value! = if line.typed
        _, show_code! = field!(edit, place, has_toggle ? 2 : 2:3, line.code; corners = has_toggle ? LEFT_CORNERS : (4, 4, 4, 4))
        (_, code) -> show_code!(code)
    else
        control!(edit, () -> type_code(true), place, line.control, line.code)
    end
    if has_toggle
        color, labelcolor = line.typed ? (rgb(40, 96, 92), :white) : (rgb(52, 58, 70), TEAL)
        toggle = button!(place, 3, "ƒ", TEAL; labelcolor, color, color_hover = mix(color, TEAL, 0.25), corners = RIGHT_CORNERS)
        on_click(() -> type_code(!line.typed), toggle)
    end
    remove = remove!(place, 4)
    colors = map(observable -> observable => observable[], (remove.color, remove.color_hover, remove.strokecolor, remove.strokecolor_hover, remove.labelcolor))
    show_remove!(on) = foreach(((observable, color),) -> set!(observable, on ? color : HIDDEN), colors)
    show_remove!(line.removable)
    on_click(() -> place.row.line.removable && send!(panel, removal(place.row.line.setting)), remove)
    return function (line)
        show_remove!(line.removable)
        set!(label.text, fit_name(title(line.setting)))
        show_value!(line.control, line.code)
    end
end

"One or two checkboxes, each with its text, its setting and whether it is on."
struct Toggles
    items::Vector{Tuple{String, Setting, Bool}}
end
same_blocks(a::Toggles, b::Toggles) = length(a.items) == length(b.items)
subject(line::Toggles) = [name(setting) for (_, setting, _) in line.items]

function draw!(place::LinePlace, line::Toggles)
    inner = inside(place, 1:4, length(line.items))
    shows = map(eachindex(line.items)) do i
        text, _, on = line.items[i]
        cell = inside(inner, i, 2; gap = 6)
        box, show_check! = check!(cell, 1, on)
        label = add!(cell, Plate, 2; label = text, align = :left, padding = 0, height = 18)
        for plate in (box, label)
            on_click(plate) do
                _, setting, on = place.row.line.items[i]
                send!(place.panel, change(setting, string(!on)))
            end
        end
        (text, on) -> (set!(label.label, text); show_check!(on))
    end
    return line -> foreach((show!, (text, _, on)) -> show!(text, on), shows, line.items)
end

"The title of a layer or a plot, with its checkbox, and the button that removes it."
struct ItemTitle
    item::Union{LayerItem, PlotItem}
    text::String
    visible::Bool
    open::Bool
    ## Whether the figure draws the item. A named line of a plot, such as `f = fit(...)`, is not drawn.
    drawn::Bool
    ## Whether the user can remove the item, and drag it to another place.
    removable::Bool
    movable::Bool
end
same_blocks(a::ItemTitle, b::ItemTitle) = (a.drawn, a.removable, a.movable) == (b.drawn, b.removable, b.movable)
subject(line::ItemTitle) = line.item
line_gap(::ItemTitle, next) = 9

function draw!(place::LinePlace, line::ItemTitle)
    (; panel, grid) = place
    function fold()
        (; line) = place.row
        after_event(() -> panel.open_item = line.open ? nothing : line.item, panel)
    end
    show_check! = if line.drawn
        inner = inside(place, 1, line.movable ? 2 : 1; gap = 7)
        line.movable && grip!(inner)
        box, show_check! = check!(inner, line.movable ? 2 : 1, line.visible)
        on_click(box) do
            (; item, visible) = place.row.line
            send!(panel, visibility(item, !visible))
        end
        show_check!
    else
        identity
    end
    title = add!(place, Plate, 2; label = line.text, align = :left, height = 20)
    side = arrow!(place, 3, line.open)
    on_click(fold, title)
    on_click(fold, side)
    if line.removable
        on_click(() -> send!(panel, removal(place.row.line.item)), remove!(place, 4))
    end
    colsize!(grid, 1, Fixed(line.movable ? 29 : line.drawn ? 14 : 0))
    colsize!(grid, 3, Fixed(10))
    colsize!(grid, 4, Fixed(line.removable ? 22 : 0))
    colgap!(grid, 6)
    return function (line)
        set!(title.label, line.text)
        set!(side.drawing, arrow(line.open))
        show_check!(line.visible)
    end
end

# The dots at the start of a layer's title, which the user drags to another layer to move the layer
# there. A line shows where the layer will land.
function grip!(place::LinePlace)
    (; panel, row) = place
    grip = add!(place, Plate, 1; width = 8, height = 18, tellwidth = true, drawing = GRIP_DOTS, drawingcolor = fill(MUTED_TEXT, length(GRIP_DOTS)))
    target = Observable{Any}(nothing)      # the card of the layer under the pointer
    cards() = [card for card in panel.page.cards if card.key isa LayerItem && first(card.rows).line.movable]
    place_of(key) = findfirst(card -> card.key == key, cards())
    landing = lift(grip.blockscene, target) do target
        target === nothing && return fill(Point2f(0), 2)
        box = target.grid.layoutobservables.computedbbox[]
        y = place_of(target.key) < place_of(row.line.item) ? maximum(box)[2] : minimum(box)[2]
        [Point2f(minimum(box)[1], y), Point2f(maximum(box)[1], y)]
    end
    translate!(lines!(grip.blockscene, landing; color = TEAL, linewidth = 2, inspectable = false,
        visible = lift(!isnothing, grip.blockscene, target)), 0, 0, 100)
    mouse = Makie.addmouseevents!(grip.blockscene, grip.layoutobservables.computedbbox)
    Makie.onmouseleftdrag(mouse) do event
        found = findfirst(card -> Point2f(minimum(card.grid.layoutobservables.computedbbox[])[1] + 1, event.px[2]) in
            card.grid.layoutobservables.computedbbox[], cards())
        target[] = found === nothing || cards()[found].key == row.line.item ? nothing : cards()[found]
        return Consume(true)
    end
    Makie.onmouseleftdragstop(mouse) do _
        if target[] !== nothing
            (; id) = row.line.item
            order = [entry["id"] for entry in panel.state["layers"]]
            delta = findfirst(==(target[].key.id), order) - findfirst(==(id), order)
            target[] = nothing
            send!(panel, command("move_layer"; layer_id = id, delta))
        end
        return Consume(true)
    end
    return grip
end

"Buttons side by side: the text of each one, and the command that it sends or the function of the panel that it calls."
struct Buttons
    items::Vector{Pair{String, Any}}
end
same_blocks(a::Buttons, b::Buttons) = first.(a.items) == first.(b.items)
subject(line::Buttons) = first.(line.items)

act!(panel, command::AbstractDict) = send!(panel, command)
act!(panel, action) = action(panel)

function draw!(place::LinePlace, line::Buttons)
    inner = inside(place, 1:4, length(line.items) + 1; gap = 5)
    for (i, (label, _)) in enumerate(line.items)
        plate = add!(inner, Plate, i; label, color = CONTROL_COLOR, color_hover = HOVER_COLOR, height = 20,
            width = text_width(label, TEXT_FONT, 13) + 14, tellwidth = true)
        on_click(() -> act!(place.panel, last(place.row.line.items[i])), plate)
    end
    return identity
end

"A value that the panel shows with its name, such as a coordinate of the point that the user clicked."
struct Fact
    name::String
    value::String
end
same_blocks(::Fact, ::Fact) = true
subject(line::Fact) = line.name

function draw!(place::LinePlace, line::Fact)
    align_columns!(place.grid)
    label = name!(place, line.name)
    value = add!(place, Plate, 2:4; label = line.value, font = CODE_FONT, fontsize = 11, align = :left, height = 16)
    return function (line)
        set!(label.text, fit_name(line.name))
        set!(value.label, line.value)
    end
end

"The code of the plot."
struct CodeText
    text::String
end
same_blocks(::CodeText, ::CodeText) = true

# `text` with a line break in each line of more than `count` letters, at a space if there is one. The
# rest of the line starts two letters further in than the line.
function break_lines(text, count)
    function break_line(line, indent)
        letters = collect(line)
        length(letters) <= count && return String(line)
        space = findlast(==(' '), view(letters, 1:count))
        stop = space === nothing || space < count ÷ 2 ? count : space
        rest = " "^indent * lstrip(String(letters[(stop + 1):end]))
        return rstrip(String(letters[1:stop])) * "\n" * break_line(rest, indent)
    end
    indent(line) = min(something(findfirst(!=(' '), line), 1) + 1, count ÷ 2 - 1)
    return join((break_line(line, indent(line)) for line in split(text, '\n')), '\n')
end

function draw!(place::LinePlace, line::CodeText)
    count = floor(Int, (content_width(place) - 18) / text_width("0", CODE_FONT, 11))
    label = add!(place, Label, 1:4; text = break_lines(line.text, count), color = VALUE_TEXT, font = CODE_FONT, fontsize = 11,
        justification = :left, halign = :left, tellwidth = false)
    return line -> set!(label.text, break_lines(line.text, count))
end
