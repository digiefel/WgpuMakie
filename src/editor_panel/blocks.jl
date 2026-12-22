# The controls of the editor panel that Makie has no block for, made as Makie blocks: `Plate`, a
# shape with a text, and `Dropdown`, a list that opens. `ColorButton` is in color_picker.jl. The panel uses Makie's own `Textbox` and
# `Label` for the rest. The colors are those of the panel that the viewer draws with egui, a Rust
# library for user interfaces.

rgb(r, g, b, a = 255) = RGBAf(r / 255, g / 255, b / 255, a / 255)

const PANEL_COLOR = rgb(27, 27, 27)
const CARD_COLOR = rgb(31, 35, 42)
const LAYER_COLOR = rgb(38, 43, 51)
const BORDER_COLOR = rgb(54, 60, 72)
const FIELD_COLOR = rgb(22, 25, 30)
const CONTROL_COLOR = rgb(50, 50, 50)
const HOVER_COLOR = rgb(70, 70, 70)
const CHOSEN_COLOR = rgb(0, 92, 128)
const MUTED_TEXT = rgb(168, 178, 192)
const VALUE_TEXT = rgb(222, 226, 232)
const HINT_TEXT = rgb(128, 130, 133)
const TEAL = rgb(64, 190, 178)
const INDIGO = rgb(112, 146, 245)
const CORAL = rgb(230, 118, 96)
const STEEL = rgb(110, 165, 220)
const VIOLET = rgb(170, 128, 232)
const AMBER = rgb(232, 168, 66)

font_path(name) = joinpath(@__DIR__, "..", "..", "assets", "fonts", name)
const TEXT_FONT = font_path("Ubuntu-Light.ttf")
const CODE_FONT = font_path("Hack-Regular.ttf")

mix(a, b, t) = RGBAf(((1 - t) .* (a.r, a.g, a.b) .+ t .* (b.r, b.g, b.b))..., 1)
with_alpha(c, alpha) = RGBAf(c.r, c.g, c.b, alpha)

# The width of `text` in points.
function text_width(text, font, fontsize)
    font = Makie.to_font(font)
    advance(c) = Makie.FreeTypeAbstraction.hadvance(Makie.FreeTypeAbstraction.get_extent(font, c))
    return fontsize * sum(advance, text; init = 0.0f0)
end

# `text`, or as much of its start as fits in `width` points, with "…" after it.
function shorten(text, font, fontsize, width)
    text_width(text, font, fontsize) <= width && return String(text)
    start(count) = first(text, count) * "…"
    return start(something(findlast(n -> text_width(start(n), font, fontsize) <= width, 1:length(text)), 0))
end

# `text` with line breaks between words, so that it fits in `width` points, or the first `lines` lines of it.
function wrap(text, font, fontsize, width; lines)
    broken = [""]
    for word in split(text)
        longer = isempty(broken[end]) ? String(word) : broken[end] * " " * word
        text_width(longer, font, fontsize) <= width ? (broken[end] = longer) : push!(broken, String(word))
    end
    return join((shorten(line, font, fontsize, width) for line in first(broken, lines)), '\n')
end

# The number of points that draw one rounded corner
const ARC_POINTS = 8

# The outline of `rect` with a radius for each corner: top left, top right, bottom right, bottom left.
function rounded(rect, (tl, tr, br, bl))
    (x0, y0), (x1, y1) = minimum(rect), maximum(rect)
    outline = sizehint!(Point2f[], 4 * ARC_POINTS)
    corners = (
        (x1 - tr, y1 - tr, tr, 0), (x0 + tl, y1 - tl, tl, pi / 2),
        (x0 + bl, y0 + bl, bl, pi), (x1 - br, y0 + br, br, 3pi / 2),
    )
    for (x, y, r, start) in corners
        for i in 1:(r == 0 ? 1 : ARC_POINTS)
            t = start + (i - 1) / (ARC_POINTS - 1) * pi / 2
            push!(outline, Point2f(x + r * cos(t), y + r * sin(t)))
        end
    end
    return outline
end

"""
A shape with a radius for each corner, a text and a small drawing. The panel uses it for each button,
and for the background of each card and control.
"""
Makie.@Block Plate begin
    @attributes begin
        halign = :center
        valign = :center
        width = Makie.Auto()
        height = Makie.Auto()
        tellwidth = false
        tellheight = true
        alignmode = Makie.Inside()
        "The radii of the corners: top left, top right, bottom right, bottom left."
        corners = (4, 4, 4, 4)
        color = :transparent
        "The color under the pointer, or `automatic` for the same color."
        color_hover = Makie.automatic
        strokecolor = :transparent
        strokecolor_hover = Makie.automatic
        "The text, cut off where the block ends. A block made with an empty text never shows one."
        label = ""
        labelcolor = VALUE_TEXT
        font = TEXT_FONT
        fontsize = 13
        "The side of the text: `:left` or `:center`."
        align = :center
        "The distance between the text and the side of the block."
        padding = 4
        "The drawing: polygons, with points measured from the center of the block. A block made with no polygons never shows any."
        drawing = Vector{Point2f}[]
        "One color for each polygon of the drawing."
        drawingcolor = RGBAf[]
        "How many times the user has clicked the block."
        clicks = 0
    end
end

function Makie.initialize_block!(plate::Plate)
    scene = plate.blockscene
    bbox = plate.layoutobservables.computedbbox
    hovered = Observable(false)
    pick(hovered, color, hover) = Makie.to_color(hovered && hover !== Makie.automatic ? hover : color)
    stroke = lift(pick, scene, hovered, plate.strokecolor, plate.strokecolor_hover)
    ## The border is one point wide and lies inside the block.
    shape = lift(scene, bbox, plate.corners, stroke) do bbox, corners, stroke
        inset = stroke.alpha > 0 ? 0.5f0 : 0.0f0
        rounded(Rect2f(minimum(bbox) .+ inset, max.(widths(bbox) .- 2inset, 0)), corners)
    end
    poly!(scene, shape; color = lift(pick, scene, hovered, plate.color, plate.color_hover),
        strokecolor = stroke, strokewidth = 1, inspectable = false)

    ## Each plot takes time at every change of the window, so a block has only those that it needs.
    if !isempty(plate.label[])
        position = lift(scene, bbox, plate.align, plate.padding) do bbox, align, padding
            x = align === :left ? minimum(bbox)[1] + padding : minimum(bbox)[1] + widths(bbox)[1] / 2
            Point2f(x, minimum(bbox)[2] + widths(bbox)[2] / 2)
        end
        label = lift(scene, bbox, plate.label, plate.font, plate.fontsize, plate.padding) do bbox, label, font, fontsize, padding
            shorten(label, font, fontsize, widths(bbox)[1] - padding)
        end
        text!(scene, position; text = label, color = plate.labelcolor, font = plate.font,
            fontsize = plate.fontsize, align = lift(align -> (align, :center), scene, plate.align), inspectable = false)
    end

    if !isempty(plate.drawing[])
        polygons = lift(scene, bbox, plate.drawing) do bbox, drawing
            center = Point2f(minimum(bbox) .+ widths(bbox) ./ 2)
            [Makie.Polygon(Point2f[center + p for p in polygon]) for polygon in drawing::Drawing]
        end
        poly!(scene, polygons; color = plate.drawingcolor, strokewidth = 0, inspectable = false)
    end

    mouse = Makie.addmouseevents!(scene, bbox)
    Makie.onmouseover(mouse) do _
        hovered[] = true
        return Consume(false)
    end
    Makie.onmouseout(mouse) do _
        hovered[] = false
        return Consume(false)
    end
    ## The second of two fast clicks counts too, such as on the undo button.
    for on_click in (Makie.onmouseleftclick, Makie.onmouseleftdoubleclick)
        on_click(mouse) do _
            plate.clicks[] += 1
            return Consume(false)
        end
    end
    return plate
end

const ROW_HEIGHT = 23      # of an option in an open list, in points
const LIST_PADDING = 5     # above the first option and below the last

"""
A control that shows the chosen option, and opens a list of the options on a click. While the list is
open, letters that the user types leave only the options that contain them in this order, and the
mouse wheel scrolls a list of more than `rows` options.
"""
Makie.@Block Dropdown begin
    @attributes begin
        halign = :center
        valign = :center
        width = Makie.Auto()
        height = 20
        tellwidth = false
        tellheight = true
        alignmode = Makie.Inside()
        "The radii of the corners: top left, top right, bottom right, bottom left."
        corners = (4, 4, 4, 4)
        "The text of the control, usually the chosen option."
        label = ""
        labelcolor = VALUE_TEXT
        options = String[]
        "A dim text at the right of each option, or no texts."
        notes = String[]
        "How many options the open list shows at once."
        rows = 10
        is_open = false
        "A function that returns the part of the scene that the window shows, where the list has to fit."
        visible_area = Makie.automatic
        "The option that the user chose last."
        picked = ""
    end
end

# Whether `label` contains the letters of `query` in the same order, ignoring case.
function contains_letters(query, label)
    letters = Iterators.Stateful(lowercase(label))
    return all(q -> any(==(q), letters), lowercase(query))
end

function Makie.initialize_block!(dropdown::Dropdown)
    scene = dropdown.blockscene
    bbox = dropdown.layoutobservables.computedbbox
    is_open = dropdown.is_open
    hovered = Observable(false)
    query = Observable("")
    first_row = Observable(1)      # the option at the top of the open list
    row = Observable(0)            # the option under the pointer, counted from the top of the list

    poly!(scene, lift(rounded, scene, bbox, dropdown.corners);
        color = lift(h -> h ? HOVER_COLOR : CONTROL_COLOR, scene, hovered), strokewidth = 0, inspectable = false)
    text!(scene, lift(b -> Point2f(minimum(b)[1] + 4, minimum(b)[2] + widths(b)[2] / 2), scene, bbox);
        text = lift((l, b, open, q) -> shorten(open && !isempty(q) ? q : l, TEXT_FONT, 13, widths(b)[1] - 22),
            scene, dropdown.label, bbox, is_open, query),
        color = dropdown.labelcolor, font = TEXT_FONT, fontsize = 13, align = (:left, :center), inspectable = false)
    arrow = lift(scene, bbox) do bbox
        center = Point2f(maximum(bbox)[1] - 11, minimum(bbox)[2] + widths(bbox)[2] / 2)
        [center + Point2f(-5, 3.2), center + Point2f(5, 3.2), center + Point2f(0, -3.2)]
    end
    poly!(scene, arrow; color = VALUE_TEXT, strokewidth = 0, inspectable = false)

    ## The places in `options` of the options that contain the typed letters, and those that the list shows.
    found = lift((options, q) -> findall(o -> contains_letters(q, o), options), scene, dropdown.options, query)
    shown = lift(scene, found, first_row, dropdown.rows) do found, first_row, rows
        found[first_row:min(end, first_row + rows - 1)]
    end
    ## The list opens below the control, or above it if the window ends before the list does.
    list = lift(scene, bbox, shown, dropdown.notes, is_open) do bbox, shown, notes, _
        height = ROW_HEIGHT * max(length(shown), 1) + 2LIST_PADDING
        window = dropdown.visible_area[] isa Makie.Automatic ? scene.viewport[] : dropdown.visible_area[]()
        x, y = minimum(bbox)
        above = y - height < minimum(window)[2] && maximum(bbox)[2] + height < maximum(window)[2]
        y = above ? maximum(bbox)[2] : y - height
        Rect2f(x, y, widths(bbox)[1], height)
    end
    ## Most lists of a panel never open, so the plots of a list are made when it first opens.
    function draw_list!()
        left(list, i) = Point2f(minimum(list)[1] + 14, maximum(list)[2] - LIST_PADDING - ROW_HEIGHT * (i - 0.5f0))
        right(list, i) = left(list, i) + Point2f(widths(list)[1] - 22, 0)
        ## A menu's list is at z = 200 in Makie too, so it covers the other blocks.
        raise!(plot, z) = (translate!(plot, 0, 0, z); plot)
        raise!(poly!(scene, lift(l -> rounded(l, (5, 5, 5, 5)), scene, list); color = PANEL_COLOR,
            strokecolor = rgb(60, 60, 60), strokewidth = 1, visible = is_open, inspectable = false), 200)
        names = lift(scene, dropdown.options, shown, list) do options, shown, list
            [shorten(options[i], TEXT_FONT, 13, widths(list)[1] - 22) for i in shown]
        end
        pill(list, name, i) = rounded(Rect2f(left(list, i) - Point2f(8, 10), Vec2f(text_width(name, TEXT_FONT, 13) + 16, 20)), (4, 4, 4, 4))
        pill_at(list, names, i) = i in eachindex(names) ? pill(list, names[i], i) : fill(minimum(list), 4)
        chosen = lift((options, shown, label) -> something(findfirst(i -> options[i] == label, shown), 0),
            scene, dropdown.options, shown, dropdown.label)
        raise!(poly!(scene, lift(pill_at, scene, list, names, row); color = HOVER_COLOR, strokewidth = 0,
            visible = is_open, inspectable = false), 205)
        raise!(poly!(scene, lift(pill_at, scene, list, names, chosen); color = CHOSEN_COLOR, strokewidth = 0,
            visible = is_open, inspectable = false), 210)
        raise!(text!(scene, lift((l, n) -> [left(l, i) for i in eachindex(n)], scene, list, names); text = names,
            color = VALUE_TEXT, font = TEXT_FONT, fontsize = 13, align = (:left, :center), visible = is_open, inspectable = false), 220)
        remarks = lift(scene, dropdown.notes, shown, names, list) do notes, shown, names, list
            [i in eachindex(notes) ? shorten(notes[i], TEXT_FONT, 10, widths(list)[1] - 34 - text_width(name, TEXT_FONT, 13)) : ""
             for (i, name) in zip(shown, names)]
        end
        raise!(text!(scene, lift((l, r) -> [right(l, i) for i in eachindex(r)], scene, list, remarks); text = remarks,
            color = MUTED_TEXT, font = TEXT_FONT, fontsize = 10, align = (:right, :center), visible = is_open, inspectable = false), 220)
        return
    end
    drawn = Ref(false)
    on(scene, is_open) do open
        (open && !drawn[]) || return
        drawn[] = true
        draw_list!()
    end

    row_at(p) = p in list[] ? clamp(1 + floor(Int, (maximum(list[])[2] - LIST_PADDING - p[2]) / ROW_HEIGHT), 1, max(length(shown[]), 1)) : 0
    function search!(text)
        first_row[] = 1
        query[] = text
        row[] = 1
        return
    end
    function pick!(i)
        is_open[] = false
        i in eachindex(shown[]) && (dropdown.picked[] = dropdown.options[][shown[][i]])
        return
    end

    ## An open list takes each event before the controls under it do: Makie's `Textbox` listens with
    ## priority 70.
    ev = Makie.events(scene)
    on(scene, ev.mouseposition; priority = 80) do position
        is_open[] || return Consume(false)
        i = row_at(position)
        i == 0 || i == row[] || (row[] = i)
        return Consume(i != 0)
    end
    on(scene, ev.mousebutton; priority = 80) do button
        (is_open[] && button.action == Mouse.press) || return Consume(false)
        i = row_at(ev.mouseposition[])
        inside = ev.mouseposition[] in bbox[]
        i == 0 ? (is_open[] = false) : pick!(i)
        return Consume(i != 0 || inside)
    end
    on(scene, ev.scroll; priority = 80) do (_, y)
        is_open[] || return Consume(false)
        first_row[] = clamp(first_row[] - Int(sign(y)), 1, max(length(found[]) - dropdown.rows[] + 1, 1))
        return Consume(true)
    end
    on(scene, ev.unicode_input; priority = 80) do letter
        is_open[] || return Consume(false)
        isprint(letter) && search!(query[] * letter)
        return Consume(true)
    end
    on(scene, ev.keyboardbutton; priority = 80) do button
        (is_open[] && button.action != Keyboard.release) || return Consume(false)
        key = button.key
        key == Keyboard.backspace && search!(chop(query[]))
        key == Keyboard.escape && (is_open[] = false)
        key == Keyboard.enter && pick!(row[])
        key == Keyboard.down && (row[] = min(row[] + 1, length(shown[])))
        key == Keyboard.up && (row[] = max(row[] - 1, 1))
        return Consume(true)
    end
    on(scene, ev.mouseposition; priority = 60) do position
        hovered[] == (position in bbox[]) || (hovered[] = !hovered[])
        return Consume(false)
    end
    on(scene, ev.mousebutton; priority = 60) do button
        (button.button == Mouse.left && button.action == Mouse.press && ev.mouseposition[] in bbox[]) || return Consume(false)
        search!("")
        row[] = 0
        is_open[] = true
        return Consume(true)
    end
    return dropdown
end
