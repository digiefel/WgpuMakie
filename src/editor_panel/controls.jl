# The controls that edit the value of a setting, and the function that makes each of them.

"A field that takes any Julia code."
struct CodeField end
"A value that the panel only shows, such as one color for each point."
struct ReadOnly end
"A field for text, without the quotes that the code has around it."
struct TextField end
"A checkbox."
struct Toggle end
"A list of options, with a note for each one or no notes."
struct Choice
    options::Vector{String}
    notes::Vector{String}
end
Choice(options) = Choice(options, String[])
"A button for each option: the text of the button, and the code of the option."
struct Segments
    options::Vector{Pair{String, String}}
end
"A list of colormaps, with a strip that shows the colors of the chosen one."
struct ColormapChoice end
"A number that the user drags to the left or right: a multiple of `step`, which changes by `speed` for each point."
struct Drag
    low::Float64
    high::Float64
    step::Float64
    speed::Float64
end
Drag(low, high, step) = Drag(low, high, step, step)
"A box that shows the color, and opens a color picker."
struct Swatch end
const Control = Union{CodeField, ReadOnly, TextField, Toggle, Choice, Segments, ColormapChoice, Drag, Swatch}

## Without these methods, two lists with the same options would differ.
Base.:(==)(a::Choice, b::Choice) = a.options == b.options && a.notes == b.notes
Base.:(==)(a::Segments, b::Segments) = a.options == b.options

const COLORMAPS = [":viridis", ":plasma", ":inferno", ":magma", ":cividis", ":turbo", ":coolwarm", ":RdBu",
    ":grays", ":thermal", ":haline", ":batlow", ":balance", ":roma", ":vik"]
const MARKERS = [":circle", ":rect", ":diamond", ":utriangle", ":dtriangle", ":cross", ":xcross", ":star5"]
const LINESTYLES = [":solid", ":dash", ":dot", ":dashdot"]

_color(code) = try
    Makie.to_color(_eval_wgpu_expr(code))
catch
    nothing
end
# The text that the code `"Rainfall"` stands for, or `nothing` for other code.
text_of(code) = (value = Meta.parse(code; raise = false); value isa String ? value : nothing)

"Whether the control can show the value `code`. If it cannot, the panel shows a `CodeField`."
shows(::Union{CodeField, ReadOnly}, code) = true
shows(::TextField, code) = text_of(code) !== nothing
shows(::Toggle, code) = code in ("true", "false")
shows(control::Choice, code) = code in control.options
shows(control::Segments, code) = any(option -> last(option) == code, control.options)
shows(::ColormapChoice, code) = code in COLORMAPS
shows(::Drag, code) = tryparse(Float64, code) !== nothing
shows(::Swatch, code) = _color(code) isa Colorant

"Whether the control has the button `ƒ`, which changes it to a field for code."
takes_code(::Control) = true
takes_code(::Union{CodeField, ReadOnly, Toggle}) = false

"The control for an attribute of a plot, such as `alpha`."
function attribute_control(key)
    key in ("color", "strokecolor", "glowcolor") && return Swatch()
    key == "markersize" && return Drag(1, 64, 0.5)
    key == "fontsize" && return Drag(4, 72, 0.5)
    key in ("linewidth", "strokewidth", "glowwidth") && return Drag(0, 20, 0.2)
    key == "alpha" && return Drag(0, 1, 0.02)
    key == "colormap" && return ColormapChoice()
    key == "marker" && return Choice(MARKERS)
    key == "linestyle" && return Choice(LINESTYLES)
    key in ("text", "label") && return TextField()
    return CodeField()
end

## Making blocks. A function that runs later, such as after a click, reads `place.row.line`, the line
## that the blocks show then.

"The place of a line: its row, and the grid in it that takes the blocks."
struct LinePlace
    panel::PlotEditor
    page::Page
    row::Row
    grid::GridLayout
end

# Make a block of the type `B` in the given columns of the line.
function add!(place::LinePlace, B, columns; kw...)
    block = B(place.page.area.scene; kw...)
    ## The layout sets the place of every block again at each change. A block that stays in its place
    ## then needs no new plots.
    block.layoutobservables.computedbbox.ignore_equal_values = true
    block isa Union{Dropdown, ColorButton} &&
        on(open -> take_scroll!(place.page.area, block, open), block.blockscene, block.is_open)
    push!(place.row.blocks, block)
    place.grid[1, columns] = block
    return block
end

# The place for blocks side by side in the given columns of the line.
function inside(place::LinePlace, columns, count; gap = 4)
    inner = quiet_grid(1, count)
    place.grid[1, columns] = inner
    count > 1 && colgap!(inner, gap)
    return LinePlace(place.panel, place.page, place.row, inner)
end

const LEFT_CORNERS = (4, 0, 0, 4)
const RIGHT_CORNERS = (0, 4, 4, 0)

# A name, a control, its `ƒ` button and the button at the end of the line, in columns of the same
# width in every line.
function align_columns!(grid)
    colsize!(grid, 1, Fixed(NAME_WIDTH))
    colsize!(grid, 3, Fixed(22))
    colsize!(grid, 4, Fixed(22))
    colgap!(grid, 1, 4)
    colgap!(grid, 2, 0)
    colgap!(grid, 3, 4)
    return
end

# The functions stop with the scene of the block, when the panel deletes the block.
on_click(f, plate) = on(_ -> f(), plate.blockscene, plate.clicks)

const NAME_WIDTH = 74
fit_name(text) = shorten(text, TEXT_FONT, 13, NAME_WIDTH)
name!(place, text) = add!(place, Label, 1; text = fit_name(text), color = MUTED_TEXT, font = TEXT_FONT, fontsize = 13,
    halign = :right, tellwidth = false, tellheight = false)

# A small button in the color of its action, such as `×`.
button!(place, columns, label, color; settings...) = add!(place, Plate, columns; label, labelcolor = color,
    color = with_alpha(color, 0.11), color_hover = with_alpha(color, 0.35), strokecolor = BORDER_COLOR,
    strokecolor_hover = color, fontsize = 15, height = 20, settings...)
remove!(place, columns) = button!(place, columns, "×", CORAL)
plus!(place, columns) = button!(place, columns, "+", TEAL)

const HIDDEN = rgb(0, 0, 0, 0)
checkcolor(on) = [on ? VALUE_TEXT : HIDDEN]

# A checkbox. `show!(on)` of the returned function sets its mark.
function check!(place, column, on; settings...)
    box = add!(place, Plate, column; width = 14, height = 14, tellwidth = true, corners = (3, 3, 3, 3), color = rgb(60, 60, 60),
        color_hover = rgb(75, 75, 75), drawing = CHECK_MARK, drawingcolor = checkcolor(on), settings...)
    return box, on -> set!(box.drawingcolor, checkcolor(on))
end

# A field for typed text on a dark background, which `commit` receives when the user presses Enter
# or leaves the field. Escape brings back the text from before.
function field!(commit, place, columns, text; hint = "", font = CODE_FONT, corners = (4, 4, 4, 4), takes_empty = false)
    add!(place, Plate, columns; color = FIELD_COLOR, corners, height = 20)
    field = add!(place, Textbox, columns; stored_string = isempty(text) ? nothing : text, placeholder = isempty(hint) ? " " : hint,
        height = 20, width = nothing, tellwidth = false, font, fontsize = 13, textcolor = VALUE_TEXT,
        textcolor_placeholder = HINT_TEXT, boxcolor = :transparent, boxcolor_hover = :transparent,
        boxcolor_focused = :transparent, bordercolor = :transparent, bordercolor_hover = :transparent,
        bordercolor_focused = INDIGO, borderwidth = 1, cornerradius = 4, textpadding = (4, 4, 2, 2), cursorcolor = :white)
    scene = place.page.area.scene
    shown = Ref(text)
    on(field.blockscene, field.focused) do focused
        typed = strip(field.displayed_string[])
        focused || (isempty(typed) && !takes_empty) || typed == shown[] || commit(String(typed))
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

function dropdown!(pick, place, columns, options::Choice, label; corners = (4, 4, 4, 4), labelcolor = VALUE_TEXT, settings...)
    dropdown = add!(place, Dropdown, columns; options = options.options, notes = options.notes, label, corners, labelcolor,
        visible_area = () -> visible_area(place.page.area), settings...)
    on(pick, dropdown.blockscene, dropdown.picked)
    return dropdown
end

function show_options!(dropdown, options::Choice)
    set!(dropdown.options, options.options)
    set!(dropdown.notes, options.notes)
    return
end

"""
Make the control of a setting with the value `code`. It calls `edit(code)` with each new value, and
`type_code()` when the user wants to type the value. Returns the function that shows a value of another
control of the same type, such as another list of options.
"""
function control!(edit, type_code, place, ::CodeField, code)
    _, show_code! = field!(edit, place, 2:3, code)
    return (_, code) -> show_code!(code)
end

function control!(edit, type_code, place, ::ReadOnly, code)
    text = add!(place, Plate, 2:3; label = code, labelcolor = MUTED_TEXT, align = :left, height = 20)
    return (_, code) -> set!(text.label, code)
end

function control!(edit, type_code, place, ::TextField, code)
    _, show_text! = field!(text -> edit(repr(text)), place, 2, something(text_of(code), ""); font = TEXT_FONT, corners = LEFT_CORNERS, takes_empty = true)
    return (_, code) -> show_text!(something(text_of(code), ""))
end

function control!(edit, type_code, place, ::Toggle, code)
    box, show_check! = check!(place, 2, code == "true"; tellwidth = false, halign = :left)
    on_click(() -> edit(string(place.row.line.code != "true")), box)
    return (_, code) -> show_check!(code == "true")
end

function control!(edit, type_code, place, control::Choice, code)
    dropdown = dropdown!(edit, place, 2, control, code; corners = LEFT_CORNERS)
    return function (control, code)
        show_options!(dropdown, control)
        set!(dropdown.label, code)
    end
end

function control!(edit, type_code, place, control::Segments, code)
    count = length(control.options)
    inner = inside(place, 2, count; gap = 1)
    color(option, code) = last(option) == code ? CHOSEN_COLOR : CONTROL_COLOR
    plates = map(enumerate(control.options)) do (i, option)
        plate = add!(inner, Plate, i; label = first(option), color = color(option, code), color_hover = HOVER_COLOR,
            corners = i == 1 ? LEFT_CORNERS : (0, 0, 0, 0), height = 20)
        on_click(() -> edit(last(place.row.line.control.options[i])), plate)
        plate
    end
    return function (control, code)
        for (plate, option) in zip(plates, control.options)
            set!(plate.label, first(option))
            set!(plate.color, color(option, code))
        end
    end
end

function control!(edit, type_code, place, ::ColormapChoice, code)
    colors(code) = Makie.to_color.(Makie.resample_cmap(Symbol(code[2:end]), 5))
    strip = [Point2f[(x, -5), (x + 4.4, -5), (x + 4.4, 5), (x, 5)] for x in range(-11; step = 4.4, length = 5)]
    inner = inside(place, 2, 2)
    preview = add!(inner, Plate, 1; width = 22, height = 20, tellwidth = true, drawing = strip, drawingcolor = colors(code))
    dropdown = dropdown!(edit, inner, 2, Choice(COLORMAPS), code; corners = LEFT_CORNERS)
    return function (_, code)
        set!(preview.drawingcolor, colors(code))
        set!(dropdown.label, code)
    end
end

function control!(edit, type_code, place, ::Swatch, code)
    inner = inside(place, 2, 2; gap = 6)
    swatch = add!(inner, ColorButton, 1; width = 40, tellwidth = true, color = _color(code),
        visible_area = () -> visible_area(place.page.area))
    text = add!(inner, Plate, 2; label = code, labelcolor = MUTED_TEXT, align = :left, padding = 0, height = 20)
    on(color -> edit(color_code(color)), swatch.blockscene, swatch.picked)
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
        code = number_code(clamp(value + (event.px[1] - x) * control.speed, control.low, control.high), control.step)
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
