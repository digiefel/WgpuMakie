# Letters drawn when Julia precompiles WgpuMakie. The viewer draws a letter from its distance field, an
# image that says how far each pixel lies from the edge of the letter. Makie takes about 20 ms to
# compute one, so a new window with 90 different letters would open two seconds later.

# The distance field of each letter in each font, under the number that Makie gives the letter.
function draw_letters(fonts, letters)
    atlas = Makie.TextureAtlas()
    fields = Dict{UInt32, Matrix{Float16}}()
    for font in fonts, letter in letters
        hash, _ = Makie.get_marker_hash(atlas, letter, Makie.to_font(font))
        fields[hash] = Makie.get_glyph_sdf(atlas, hash)
    end
    return fields
end

const DRAWN_LETTERS = draw_letters((EditorPanel.TEXT_FONT, EditorPanel.CODE_FONT), [' ':'~'; '…'; '×'; 'ƒ'])

# Put the letter `hash` in the atlas, the image that holds all the distance fields, if it is one of
# `DRAWN_LETTERS`. This does what `Makie.insert_glyph!` does after it has computed the field.
function insert_drawn_letter!(atlas, hash)
    (haskey(atlas.mapping, hash) || !haskey(DRAWN_LETTERS, hash)) && return
    field = DRAWN_LETTERS[hash]
    place = push!(atlas.rectangle_packer, Rect2{Int32}(0, 0, size(field)...))
    isnothing(place) && return
    atlas.data[place.area] = field
    foreach(f -> f(field, place.area), atlas.font_render_callback)
    low, high = (minimum(place.area) .+ 0.5) ./ size(atlas), (maximum(place.area) .- 0.5) ./ size(atlas)
    push!(atlas.uv_rectangles, Vec4f(low..., high...))
    atlas.mapping[hash] = length(atlas.uv_rectangles)
    return
end

function insert_drawn_letters!(atlas, glyphs::AbstractVector{UInt64}, fonts)
    for (i, glyph) in enumerate(glyphs)
        font = Makie.find_font_for_char(glyph, Makie.sv_getindex(fonts, i))
        index = Makie.FreeTypeAbstraction.glyph_index(font, glyph)
        insert_drawn_letter!(atlas, Makie.fast_stable_hash((index, Makie.FreeTypeAbstraction.fontname(font))))
    end
    return
end
insert_drawn_letters!(atlas, glyphs, fonts) = nothing      # markers
