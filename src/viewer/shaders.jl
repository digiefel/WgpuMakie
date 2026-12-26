# # Shaders put together from pieces
#
# A browser compiles a shader in a time that grows with its text, and Safari takes long for a large one. So a shader has
# only what its plot needs. The files in `shaders` mark the lines for a *feature*, something that not every plot has:
#
#     //#if DASHES
#     edge = max(edge, distance_to_dash(…));
#     //#end
#
# A webpage with many plots would compile many shaders then. So one shader can draw several small plots of a figure, or of a webpage, and has what all of them
# need. If one has a colormap and the other doesn't, the shader has the lines for both cases and asks for each plot which of them it needs:
#
#     plots                                    shader
#     letters                                  letters
#     letters, circles                         letters + circles
#     letters, circles, circles with a map     letters + circles + colormap
#
# `pipeline_for_several!` in `frame.jl` makes these shaders.

# The features, one bit each: clip planes, colors from a colormap, colors from a picture, dashes, a plot without transparency
# whose shader finds what it covers of a pixel, shapes from curves, a stroke or a glow around shapes, the three computations of `lengths.wgsl`, a plot
# that appears or disappears, what `mix.wgsl` mixes (places of points or colors), a text that is written, and the numbers of
# the pieces in place of their colors: see `draw_numbers!`. The next row has light on surfaces, places in the scene for light
# or clip planes, plots that are see-through in any order (`draw_transparent!`), depths that the shader finds itself, voxels, and
# the ways to look at a volume: the surface at a value, the highest value, colors that add up, smoke, smoke whose values
# are places in the colormap, and surfaces inside each other. The last row is mostly for large plots (`large.jl`): a list of the pieces to draw, a list of the points of a line, three computations: which pieces are hidden, the blocks of a
# line, and the choice of its points; `SOLID`, a line or a marker whose triangles are all drawn whole, because nothing shows through them; and at last a plot of which only the nearest
# marker at each place is drawn, the two computations that find those (the second one looks for places with several colors), the three of
# `sorted.wgsl`, the one that drops markers of the last picture that are no longer the nearest, and `pixels.wgsl`:
# whether it leaves out markers that are too large for it, whether each marker writes only one pixel, whether two more computations spread those,
# and the second of these two. `PAINTED` is a plot whose colors a function changes: see `paint.jl`. `FROM_TEXTURE` is a volume
# with its values in a texture, for which the graphics card mixes them. `ROUND` is a circle with sharp edges and no
# stroke. `BALL` is a mesh
# that is a sphere: see `meshes.wgsl`. `LIMITS` is the computation of `limits.wgsl`. `UNDER` is a line whose last segment is drawn first, and each
# other one under those before it.
# A bit for each feature of a plot.
const Features = UInt64
const FEATURES = ("CUT", "VALUES", "PICTURE", "DASHES", "HARD", "CURVES", "RIM", "FIRST", "SECOND", "THIRD", "PRESENCE", "POINTS", "COLORS", "WRITTEN", "NUMBERS",
    "LIT", "WORLD", "LISTED", "THINNED", "SEE_THROUGH", "DEPTH", "VOXELS", "SURFACE", "HIGHEST", "SUMS", "SMOKE", "INDEXED", "SHELLS",
    "TESTS", "BLOCKS", "CHOOSES", "SOLID", "NEAREST", "FINDS", "MIXES", "SORTS", "DROPS", "DOTS", "SOME_LARGE", "ONE_PIXEL", "SPREADS", "DOWN", "PAINTED", "ROUND", "FROM_TEXTURE", "BALL", "LIMITS", "UNDER")
const CUT, VALUES, PICTURE, DASHES, HARD, CURVES, RIM, FIRST, SECOND, THIRD, PRESENCE, POINTS, COLORS, WRITTEN, NUMBERS,
    LIT, WORLD, LISTED, THINNED, SEE_THROUGH, DEPTH, VOXELS_FEATURE, SURFACE, HIGHEST, SUMS, SMOKE, INDEXED, SHELLS,
    TESTS, BLOCKS, CHOOSES, SOLID, NEAREST, FINDS, MIXES, SORTS, DROPS, DOTS, SOME_LARGE, ONE_PIXEL, SPREADS, DOWN, PAINTED, ROUND, FROM_TEXTURE, BALL, LIMITS, UNDER = ntuple(i -> Features(1) << (i - 1), length(FEATURES))

# A part of a shader's text, for a plot that has the features `with` and none of the features `without`.
# `Text` is a `String` while Julia compiles the core, and then the place of the text in the table of `constants.jl`.
struct ShaderPart{Text} <: Record
    with::Features
    without::Features
    text::Text
end

# `uses(CURVES)` becomes `uses(32u)`, with the bit of the feature.
function asks_for_feature(call)
    name, feature = match(r"(\w+)\((\w+)\)", call)
    return "$name($(1 << (findfirst(==(feature), FEATURES)::Int - 1))u)"
end

# Cut the file `name` into its parts, without comments and indentation. This runs while Julia compiles the package.
function shader_parts(name)
    path = joinpath(@__DIR__, "shaders", name)
    include_dependency(path)
    parts, open = ShaderPart{String}[], [(Features(0), Features(0))]
    text = IOBuffer()
    function cut!()
        size = position(text)
        size > 0 && push!(parts, ShaderPart(open[end]..., String(take!(text))))
        return
    end
    for line in eachline(path)
        line = strip(line)
        if startswith(line, "//#if ")
            cut!()
            bit = Features(1) << (findfirst(==(line[7:end]), FEATURES)::Int - 1)
            push!(open, (open[end][1] | bit, open[end][2]))
        elseif line == "//#else"
            cut!()
            with, without = pop!(open)
            bit = with & ~open[end][1]
            push!(open, (open[end][1], without | bit))
        elseif line == "//#end"
            cut!()
            pop!(open)
        else
            line = replace(strip(first(split(line, "//"))), r"\b(uses|lacks)\((\w+)\)" => asks_for_feature)
            isempty(line) || println(text, line)
        end
    end
    cut!()
    length(open) == 1 || error("$name has an open //#if")
    return parts
end

# ## Short names
#
# A page downloads the text of the shaders, and a browser reads it before it draws. So the core has them with short names and without the
# spaces that a shader doesn't need:
#
#     in `common.wgsl`    fn to_pixels(clip: vec4f) -> vec2f { return (0.5 * clip.xy / clip.w + 0.5) * scene.size; }
#     in the core         fn by(az:vec4f)->vec2f{return(0.5*az.xy/az.w+0.5)*J.size;}
#
# A name keeps its letters if something outside of these files uses it too: the language of shaders, or the lines that the core writes. To
# find out what a name in a message of the graphics card stands for, look it up in `SHORT_NAMES`.

const NAME = r"\b[A-Za-z_]\w*"
# The names in the lines that the core writes, beside those of the attributes: see `shader_text!`. `painted` is the function of a painter. The last three are the functions that the
# graphics card starts.
const WRITTEN_NAMES = ["plot", "Plot", "picture_size", "EACH_WIDTH", "given_color", "COVERS", "uses", "lacks", "lengths", "list", "farthest", "bits", "blocks", "Block", "pixels", "limits", "painted", "values", "mixer", "vs", "fs", "main"]

# Give each name that `texts` declare a short one, the shortest to those that come most often. `kept` keep theirs.
function short_names(texts::Vector{String}, kept)
    text = join(texts)
    found(pattern) = Set(String(only(m.captures)) for m in eachmatch(pattern, text))
    functions = found(r"\bfn\s+(\w+)")
    declared = functions ∪ found(r"\b(?:let|const|struct|var(?:<[^>]*>)?)\s+(\w+)") ∪ found(r"\b([A-Za-z_]\w*)\s*:")
    ## A function that is called and not declared belongs to the language, as do the words of `@builtin(position)`, and `.xyz`, the first three
    ## numbers of a vector.
    language = setdiff(found(r"\b(\w+)\("), functions) ∪ found(r"@(\w+)") ∪ Set(m.match for given in found(r"@\w+\(([^)]*)") for m in eachmatch(NAME, given)) ∪ filter(contains(r"^([xyzw]+|[rgba]+)$"), declared) ∪ ["default"]
    counts = Dict{String, Int}()
    for m in eachmatch(NAME, text)
        counts[m.match] = get(counts, m.match, 0) + 1
    end
    long = filter(name -> length(name) > 2, setdiff(declared, language, kept))
    letters = ['a':'z'; 'A':'Z']
    taken = keys(counts) ∪ kept ∪ ["if", "fn", "do", "as", "or", "of"]
    short = setdiff([string.(letters); vec([string(a, b) for b in letters, a in letters])], taken, ["x", "y", "z", "w", "r", "g", "b", "a"])
    filter!(name -> !contains(name, r"^([xyzw]+|[rgba]+)$"), short)
    return Dict(zip(sort!(collect(long); by = name -> (-counts[name], name)), short))
end
# Two signs next to each other can mean something else, such as `--`, so the space beside those stays.
shorten(text::String, names) = replace(replace(text, NAME => name -> get(names, name, name)), r" *([(){}\[\],;:=+*/<>]) *" => s"\1")

# ## Text as bytes

# Letters that the code itself writes, such as t"struct Plot". They are a part of the type, so that they can become a constant.
struct Letters{Bytes} end
Letters(text::String) = Letters{Tuple(codeunits(text))}()
macro t_str(text)
    return Letters(unescape_string(text))
end
@inline Base.length(::Letters{Bytes}) where {Bytes} = length(Bytes)
@inline @generated place_of(::Letters{Bytes}) where {Bytes} = table_code(UInt8[Bytes...])

text!(bytes::List{UInt8}, text::Letters) = add_bytes!(bytes, place_of(text), length(text))
text!(bytes::List{UInt8}, text::Constants{UInt8}) = add_bytes!(bytes, place_of(text, 1), length(text))
@noinline function add_bytes!(bytes::List{UInt8}, from::Address, count::Int)
    start = length(bytes) + 1
    set_length!(bytes, start - 1 + count)
    copy_bytes!(place_of(bytes, start), from, count)
    return nothing
end
function text!(bytes::List{UInt8}, number::Int)
    number >= 10 && text!(bytes, number ÷ 10)
    push!(bytes, 0x30 + (number % 10) % UInt8)
    return nothing
end
# Write several, one after the other. Julia writes a line for each one here, because it would look up the methods of a loop
# or a recursion over so many types only when it runs.
@inline @generated function text!(bytes::List{UInt8}, first, second, rest...)
    lines = [:(text!(bytes, rest[$i])) for i in 1:length(rest)]
    return quote
        text!(bytes, first)
        text!(bytes, second)
        $(lines...)
        return nothing
    end
end

# Write the parts for plots of which some have the features `with` and some lack the features `without`.
function text!(bytes::List{UInt8}, parts::Constants{<:ShaderPart}, with::Features, without::Features = ~with)
    for part in parts
        part.with & ~with == 0 && part.without & ~without == 0 && text!(bytes, part.text)
    end
    return nothing
end
