# # Text fields
#
# Makie draws its text fields itself, such as those of a `Textbox`. So the system or the browser knows neither that the user types nor where. It needs both for
# text that takes several keys, for example ´ and e for é, or a whole Japanese word: the user *composes* it, and chooses from a list that should open at the
# cursor. A window and a browser do the same here:
#
#     figure ── `tell_cursor!`: the user types here ──────────────▶ system or browser: composes the text, and opens its list there
#            ◀── `Composed`: the text so far, which shows at the cursor
#            ◀── `Typed`: the complete text, which goes into the text field
#
# Each has its own way to compose: `typing.js` for the browser, and `composing.jl` for macOS and Windows.

"Where the user types in a figure: the upper end of the cursor from the upper left corner of the figure, its height, the text that is selected, and its font."
struct TextCursor
    place::Point2f
    height::Float32
    selected::String
    font::Makie.NativeFont
    fontsize::Float32
end

# The cursor of the text field that is focused, or nothing. The tools have a text field of their own, for a text that the user adds to the figure.
function find_cursor(scene::Scene, tools)
    top = size(scene)[2]
    if !isnothing(tools) && !isnothing(tools.typing)
        x, y = tools.typing.place
        return TextCursor(Point2f(x, top - y - 8), 16, "", Makie.defaultfont(), 12)
    end
    found = focused_field(scene)
    isnothing(found) && return nothing
    parent, field = found
    ## The last plot of a text field draws its cursors, each from its lower end to its upper one, in pixels of the scene.
    cursors, text = field.plots[end][1][], only(filter(plot -> plot isa Makie.Text, field.plots))
    lower, upper = cursors[end - 1], cursors[end]
    left, bottom = place_of(parent)[1]
    selected = Makie._selection_text(collect(field.text[]), field.cursors[])
    return TextCursor(Point2f(left + upper[1], top - bottom - upper[2]), upper[2] - lower[2], selected, text.selected_font[], field.fontsize[])
end
function focused_field(scene::Scene)
    for plot in scene.plots
        plot isa Makie.EditableText && plot.focused[] && return scene, plot
    end
    for child in scene.children
        found = focused_field(child)
        isnothing(found) || return found
    end
    return nothing
end

# Makie can only draw a text whose characters all have a shape in its fonts, and fails otherwise, also for the rest of the text. So a text field doesn't take
# the others, for example an emoji. A `Textbox` with a Japanese font takes Japanese.
function takes(cursor::Union{Nothing, TextCursor}, character)
    (isnothing(cursor) || iscntrl(character)) && return true
    return any(font -> Makie.FreeTypeAbstraction.glyph_index(font, character) != 0, (cursor.font, Makie.alternativefonts()...))
end

"The text that the user composes, over the figure. It covers what comes after the cursor until it is complete."
mutable struct Composition
    const scene::Scene
    const plate::AbstractPlot
    const label::AbstractPlot
    const line::AbstractPlot
    text::String
end
function Composition(size)
    scene = Scene(; size, clear = false, camera = Makie.campixel!, visible = Observable(false))
    plate = poly!(scene, rounded(Rect2f(0, 0, 9, 9)); color = :white)
    label = text!(scene, [Point2f(0)]; text = [""], color = INK, align = (:left, :center), font = Makie.defaultfont(), fontsize = 12.0f0)
    line = linesegments!(scene, [Point2f(0), Point2f(1)]; color = INK, linewidth = 1)
    return Composition(scene, plate, label, line, "")
end
scene_over(composition::Composition, figure, has_changes) = composition.scene

function show_at!(composition::Composition, cursor, figure)
    is_shown = !isnothing(cursor) && !isempty(composition.text)
    composition.scene.visible[] == is_shown || (composition.scene.visible[] = is_shown)
    is_shown || return
    area = Makie.viewport(figure)[]
    Makie.viewport(composition.scene)[] == area || (Makie.viewport(composition.scene)[] = area)
    composition.label.text[] == [composition.text] || (composition.label.text = [composition.text])
    composition.label.font, composition.label.fontsize = cursor.font, cursor.fontsize
    width = widths(Makie.fast_string_boundingboxes(composition.label)[1])[1]
    left, bottom = cursor.place[1], widths(area)[2] - cursor.place[2] - cursor.height
    change!(composition.plate, rounded(Rect2f(left, bottom, width + 2, cursor.height), 0))
    change!(composition.label, [Point2f(left, bottom + cursor.height / 2)])
    change!(composition.line, [Point2f(left, bottom), Point2f(left + width, bottom)])
    return
end
