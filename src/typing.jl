# # Text fields in a browser
#
# Makie draws its text fields itself, such as those of a `Textbox`, so for a browser they are only colors. The browser then gives the keys to the rest of the
# webpage, whose shortcuts take some of them, and it doesn't paste or copy. So Julia tells the browser when the user types in a figure, and a text field of the
# browser takes the keyboard meanwhile: see `typing.js`.

# The focused text field of a figure, or nothing.
function focused_field(scene::Scene)
    for plot in scene.plots
        plot isa Makie.EditableText && plot.focused[] && return plot
    end
    for child in scene.children
        found = focused_field(child)
        isnothing(found) || return found
    end
    return nothing
end

# The text that is selected where the user types, or nothing if the user doesn't type. The tools have a text field of their own, for a text that the user adds to
# the figure.
function selected_text(scene::Scene, tools)
    isnothing(tools) || isnothing(tools.typing) || return ""
    field = focused_field(scene)
    return isnothing(field) ? nothing : Makie._selection_text(collect(field.text[]), field.cursors[])
end

# Makie throws an error for a character that none of its fonts has, such as one of a Japanese text that the user pastes, and draws nothing of that text. Here, the
# rest of the text shows, with a gap for that character. This method is for a `Char`, while the one of Makie takes anything.
function Makie.find_font_for_char(character::Char, font::Makie.NativeFont)
    has_it(font) = Makie.FreeTypeAbstraction.glyph_index(font, character) != 0
    (has_it(font) || character in "\n\r\t\0") && return font
    fonts = Makie.alternativefonts()
    found = findfirst(has_it, fonts)
    return isnothing(found) ? font : fonts[found]
end
