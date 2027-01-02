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
# whose shader finds what it covers of a pixel, shapes from curves, a stroke or a glow around shapes, the parts of a computation with several, such as `lengths.wgsl`, a plot
# that appears or disappears, a text that is written, and the numbers of
# the pieces in place of their colors: see `draw_numbers!`. The next row has light on surfaces, places in the scene for light
# or clip planes, plots that hide nothing behind them and leave the depths as they are (`order.jl`), depths that the shader finds itself, four colors in each pixel, and
# the ways to look at a volume: the surface at a value, the highest value, colors that add up, smoke, smoke whose values
# are places in the colormap, and surfaces inside each other. The last row is mostly for large plots (`large.jl`): a list of the pieces to draw, a list of the points of a line, three computations: which pieces are hidden, the blocks of a
# line, and the choice of its points; `SOLID`, a line or a marker that the graphics card fills as plain triangles; and at last a plot of which only the nearest
# marker at each place is drawn, the two computations that find those (the second one looks for places with several colors), the three of
# `sorted.wgsl`, the one that drops markers of the last frame that are no longer the nearest, and `pixels.wgsl`:
# whether it leaves out markers that are too large for it, whether each marker writes only one pixel, whether two more computations spread those,
# and the second of these two. `PAINTED` is a plot whose colors a function changes: see `paint.jl`. `FROM_TEXTURE` is a volume
# with its values in a texture, for which the graphics card mixes them. `ROUND` is a circle with sharp edges and no
# stroke. `BALL` is a mesh
# that is a sphere: see `meshes.wgsl`. `LIMITS` is the computation of `limits.wgsl`. `UNDER` is a plot whose last or nearest piece is drawn first, and each
# other one under those before it. `ORDERED` is a plot whose pieces are drawn in the order of their distance, and `MEASURES` the computation that finds how
# far away they are: see `order.jl`. `COUNTS` is a marker drawn under others that counts only where it surely covers the pixel: see `shapes.wgsl`.
# `TRANSPARENCY` is a plot whose colors are mixed without an order: see `draw_transparent!`. `EDGES` is an opaque line or marker
# that saves for each pixel where its edges are, so that `smooth.wgsl` can mix the pixel with its neighbors. `SHARP` is a plot with `fxaa = false` beside
# others whose edges `smooth.wgsl` smooths. `SAMPLES` is a figure with `msaa = true`, whose frame has four colors in each pixel.
# A bit for each feature of a plot.
const Features = UInt64
const FEATURES = ("CUT", "VALUES", "PICTURE", "DASHES", "HARD", "CURVES", "RIM", "FIRST", "SECOND", "THIRD", "PRESENCE", "WRITTEN", "NUMBERS",
    "LIT", "WORLD", "LISTED", "THINNED", "SEE_THROUGH", "DEPTH", "SAMPLES", "SURFACE", "HIGHEST", "SUMS", "SMOKE", "INDEXED", "SHELLS",
    "TESTS", "BLOCKS", "CHOOSES", "SOLID", "NEAREST", "FINDS", "MIXES", "SORTS", "DROPS", "DOTS", "SOME_LARGE", "ONE_PIXEL", "SPREADS", "DOWN", "PAINTED", "ROUND", "FROM_TEXTURE", "BALL", "LIMITS", "UNDER", "ORDERED", "MEASURES", "COUNTS", "TRANSPARENCY", "EDGES", "SHARP", "SCHEDULE", "SCHEDULE_RANGE", "GROUPS")
const CUT, VALUES, PICTURE, DASHES, HARD, CURVES, RIM, FIRST, SECOND, THIRD, PRESENCE, WRITTEN, NUMBERS,
    LIT, WORLD, LISTED, THINNED, SEE_THROUGH, DEPTH, SAMPLES, SURFACE, HIGHEST, SUMS, SMOKE, INDEXED, SHELLS,
    TESTS, BLOCKS, CHOOSES, SOLID, NEAREST, FINDS, MIXES, SORTS, DROPS, DOTS, SOME_LARGE, ONE_PIXEL, SPREADS, DOWN, PAINTED, ROUND, FROM_TEXTURE, BALL, LIMITS, UNDER, ORDERED, MEASURES, COUNTS, TRANSPARENCY, EDGES, SHARP, SCHEDULE, SCHEDULE_RANGE, GROUPS = ntuple(i -> Features(1) << (i - 1), length(FEATURES))

# The core has the text of each file once, and leaves out what a plot doesn't need when it writes a shader. In place of a line `//#if`, `//#else` or
# `//#end`, the text has *marks*, characters that a shader never has. `with` begins lines for plots that have a feature, `without` lines for those that
# lack it, and `end` ends both:
#
#     //#if DASHES          with DASHES
#     a                     a
#     //#else               end, without DASHES
#     b                     b
#     //#end                end
#
# While Julia compiles the core, a mark is a character for private use. In the core it is one byte: `END_MARK`, or the place of the feature in `FEATURES`
# after `WITH_MARK` or `WITHOUT_MARK`.
const END_MARK, WITH_MARK, WITHOUT_MARK = 0x01, 0x80, 0xc0
const PRIVATE = 0xe000
mark(byte) = Char(PRIVATE + byte)
as_bytes(text::String) = UInt8[c >= mark(0) ? UInt8(UInt32(c) - PRIVATE) : UInt8(c) for c in text]

# `uses(CURVES)` becomes `uses(32u)`, with the bit of the feature.
function asks_for_feature(call)
    name, feature = match(r"(\w+)\((\w+)\)", call)
    return "$name($(1 << (findfirst(==(feature), FEATURES)::Int - 1))u)"
end

# The text of the file `name`, with marks and without comments and indentation. This runs while Julia compiles the package.
function marked_text(name)
    path = joinpath(@__DIR__, "shaders", name)
    include_dependency(path)
    text, open = IOBuffer(), Int[]
    ## Where the function that is being read begins in `text`, or 0. Only the first and the last line of a function are not indented.
    begins = 0
    for given in eachline(path)
        line, is_outside = strip(given), !startswith(given, " ")
        if startswith(line, "//#if ")
            push!(open, findfirst(==(line[7:end]), FEATURES)::Int - 1)
            print(text, mark(WITH_MARK + open[end]))
        elseif line == "//#else"
            print(text, mark(END_MARK), mark(WITHOUT_MARK + open[end]))
        elseif line == "//#end"
            pop!(open)
            print(text, mark(END_MARK))
        else
            line = replace(strip(first(split(line, "//"))), r"\b(uses|lacks)\((\w+)\)" => asks_for_feature)
            isempty(line) && continue
            is_header = is_outside && contains(line, r"\bfn ")
            is_header && begins == 0 && (begins = position(text) + 1)
            println(text, line)
            if is_outside && begins > 0 && (is_header ? endswith(line, "}") : line == "}")
                all = take!(text)
                write(text, all[1:(begins - 1)], shorten_locals(String(all[begins:end])))
                begins = 0
            end
        end
    end
    isempty(open) || error("$name has an open //#if")
    begins == 0 || error("$name has a function without an end")
    return String(take!(text))
end

# ## Short names
#
# A browser downloads the text of the shaders, and reads it before it draws. So the core has them with short names and without the
# spaces that a shader doesn't need:
#
#     in `common.wgsl`    fn to_pixels(clip: vec4f) -> vec2f { return (0.5 * clip.xy / clip.w + 0.5) * scene.size; }
#     in the core         fn bW(a:vec4f)->vec2f{return(0.5*a.xy/a.w+0.5)*aj.size;}
#
# The variables of each function are called `a`, `b`, `c` and so on, in the order in which they come. So functions look alike, and compress better.
# A name keeps its letters if something outside of these files uses it too: the language of shaders, or the lines that the core writes. To
# find out what a name in a message of the graphics card stands for, look it up in `SHORT_NAMES`.

const NAME = r"\b[A-Za-z_]\w*"
# The names in the lines that the core writes, beside those of the attributes: see `shader_text!`. All those lines are outside of the
# functions in the files. `painted` is the function of a painter. The last three are the functions that the graphics card starts.
const EXTERNAL_NAMES = ["painted", "vs", "fs", "main"]
const RESERVED_SHORTS = ["P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z", "M"]
const FIXED_SHADER_NAMES = Dict(
    "plot" => "P", "Plot" => "Q", "Block" => "R", "COVERS" => "S",
    "EACH_WIDTH" => "T", "EACH_COLOR" => "U", "given_color" => "V",
    "picture_size" => "W", "uses" => "X", "lacks" => "Y", "values" => "Z", "mixer" => "M",
)

# A name that stands for itself, unlike the `x` in `at.x` and the `position` in `@builtin(position)`.
const OWN_NAME = r"(?<![\w.@]|@builtin\()[A-Za-z_]\w*"
const LOCAL_NAMES = setdiff([string.(['a':'z'; 'A':'Z']); vec([string(a, b) for b in 'a':'z', a in 'a':'z'])], ["if", "fn", "do", "as", "or", "of", RESERVED_SHORTS...])
# Give the arguments and the variables of a function short names. Two functions can use the same ones for different things. The function can have several first lines, for
# plots with different features.
function shorten_locals(text)
    headers = join(m.match for m in eachmatch(r"\bfn [^{]*\{", text))
    declared = Set(String(only(m.captures)) for (pattern, place) in ((r"\b(?:let|const|var(?:<[^>]*>)?)\s+(\w+)", text), (r"\b(\w+)\s*:", headers)) for m in eachmatch(pattern, place))
    names = unique(m.match for m in eachmatch(OWN_NAME, text))
    short = Dict(zip(filter(in(declared), names), setdiff(LOCAL_NAMES, setdiff(names, declared))))
    return replace(text, OWN_NAME => name -> get(short, name, name))
end

# Give each name that `texts` declare a short one, the shortest to those that come most often. `fixed` maps core-written names to stable short names.
function short_names(texts::Vector{String}, fixed::Dict{String, String})
    text = join(texts)
    found(pattern) = Set(String(only(m.captures)) for m in eachmatch(pattern, text))
    functions = found(r"\bfn\s+(\w+)")
    structs = found(r"\bstruct\s+(\w+)")
    declared = functions ∪ found(r"\b(?:let|const|struct|var(?:<[^>]*>)?)\s+(\w+)") ∪ found(r"\b([A-Za-z_]\w*)\s*:")
    ## A function that is called and not declared belongs to the language, as do the words of `@builtin(position)`, and `.xyz`, the first three
    ## numbers of a vector.
    language = setdiff(found(r"\b(\w+)\("), functions ∪ structs) ∪ found(r"@(\w+)") ∪ Set(m.match for given in found(r"@\w+\(([^)]*)") for m in eachmatch(NAME, given)) ∪ filter(contains(r"^([xyzw]+|[rgba]+)$"), declared) ∪ ["default"]
    kept = Set(EXTERNAL_NAMES) ∪ keys(fixed) ∪ values(fixed)
    counts = Dict{String, Int}()
    for m in eachmatch(NAME, text)
        counts[m.match] = get(counts, m.match, 0) + 1
    end
    long = filter(name -> length(name) > 2, setdiff(declared, language, kept))
    letters = ['a':'z'; 'A':'Z']
    taken = keys(counts) ∪ kept ∪ ["if", "fn", "do", "as", "or", "of", RESERVED_SHORTS...]
    short = setdiff([string.(letters); vec([string(a, b) for b in letters, a in letters])], taken, ["x", "y", "z", "w", "r", "g", "b", "a"])
    filter!(name -> !contains(name, r"^([xyzw]+|[rgba]+)$"), short)
    return merge(Dict(zip(sort!(collect(long); by = name -> (-counts[name], name)), short)), fixed)
end
# Two signs next to each other can mean something else, such as `--`, so the space beside `-` stays.
function shorten(text::String, names)
    text = replace(text, r"@(?:builtin|interpolate)\([^)]*\)|@\w+|\b[A-Za-z_]\w*\b" => s -> startswith(s, "@") ? s : get(names, s, s))
    text = replace(text, r" *([(){}\[\],;:=+*/<>!^~]) *" => s"\1")
    text = replace(text, r" *(&&|\|\||!=|\|=|&=|%=|%|&|\||<<|>>|<=|>=|==|\+=|\*=|/=) *" => s"\1")
    text = replace(text, r"([A-Za-z0-9_)\]]) - (?=[^-])" => s"\1-")
    text = replace(text, r",}" => "}")
    text = replace(text, r"(?<=[;{},])\n" => "")
    text = replace(text, r"\n(?=[\ue000-\ue0ff]*\{)" => "")
    text = replace(text, r"(?<=\w)\n(?=\w)" => " ")
    return replace(text, "\n" => "")
end

# Give identifiers shared across multiple files (or declared/used in `shared_indices`) one global short name,
# and rename each file's single-file declarations independently from the remaining short-name pool.
function shorten_shaders(texts::Vector{String}, fixed::Dict{String, String}, shared_indices)
    gnames = short_names(texts, fixed)
    file_sets = [Set(m.match for m in eachmatch(NAME, t)) for t in texts]
    file_freq = Dict{String, Int}()
    all_counts = Dict{String, Int}()
    for (t, s) in zip(texts, file_sets)
        for nm in s
            file_freq[nm] = get(file_freq, nm, 0) + 1
        end
        for m in eachmatch(NAME, t)
            all_counts[m.match] = get(all_counts, m.match, 0) + 1
        end
    end
    shared_names = reduce(union!, (file_sets[i] for i in shared_indices); init = Set{String}())
    multi_keys = [k for k in keys(gnames) if get(file_freq, k, 0) > 1 || k in shared_names || haskey(fixed, k)]
    letters = ['a':'z'; 'A':'Z']
    base_pool = setdiff([string.(letters); vec([string(a, b) for b in letters, a in letters])],
        ["if", "fn", "do", "as", "or", "of", "x", "y", "z", "w", "r", "g", "b", "a", RESERVED_SHORTS...])
    filter!(n -> !contains(n, r"^([xyzw]+|[rgba]+)$"), base_pool)
    nonfixed_multi = sort!([k for k in multi_keys if !haskey(fixed, k)]; by = k -> (-get(all_counts, k, 0), k))
    all_unrenamed = setdiff(keys(all_counts), keys(gnames))
    multi_pool = setdiff(base_pool, all_unrenamed, values(fixed))
    multi_fixed = merge(Dict(zip(nonfixed_multi, multi_pool)), fixed)
    local_pool = setdiff(multi_pool, values(multi_fixed))
    out = String[]
    for t in texts
        counts = Dict{String, Int}()
        for m in eachmatch(NAME, t)
            counts[m.match] = get(counts, m.match, 0) + 1
        end
        locals_here = sort!([k for k in keys(counts) if haskey(gnames, k) && !haskey(multi_fixed, k)]; by = k -> (-counts[k], k))
        avail = setdiff(local_pool, keys(counts))
        push!(out, shorten(t, merge(multi_fixed, Dict(zip(locals_here, avail)))))
    end
    return out
end

# Byte-pair encode shader bytes into unused control bytes `0x02..0x1f` (leaving `0x01` END_MARK and `>= 0x80` feature marks untouched).
function bpe_encode(shaders::Vector{Vector{UInt8}}, rules::Int = 30)
    @assert 1 <= rules <= 30
    for s in shaders
        @assert all(b -> !(0x02 <= b <= 0x1f), s) "Unexpected control byte in shortened WGSL shader"
    end
    encoded = [copy(s) for s in shaders]
    pairs = UInt8[]
    is_mark(b) = b == END_MARK || b >= WITH_MARK
    for step in 0:(rules - 1)
        counts = Dict{UInt16, Int}()
        for s in encoded, i in 1:(length(s) - 1)
            a, b = s[i], s[i + 1]
            (is_mark(a) || is_mark(b)) && continue
            pair = (UInt16(a) << 8) | UInt16(b)
            counts[pair] = get(counts, pair, 0) + 1
        end
        best_pair, best_cnt = UInt16(0), 0
        for (p, c) in counts
            if c > best_cnt
                best_pair, best_cnt = p, c
            end
        end
        best_cnt < 2 && break
        code = UInt8(0x02 + step)
        a, b = UInt8(best_pair >> 8), UInt8(best_pair & 0xff)
        push!(pairs, a, b)
        for idx in eachindex(encoded)
            s = encoded[idx]
            out = UInt8[]
            sizehint!(out, length(s))
            i, n = 1, length(s)
            while i <= n
                if i < n && s[i] == a && s[i + 1] == b
                    push!(out, code)
                    i += 2
                else
                    push!(out, s[i])
                    i += 1
                end
            end
            encoded[idx] = out
        end
    end
    return encoded, pairs
end

# ## Text as bytes

# Letters that the code itself writes, such as t"struct Plot". They are a part of the type, so that they can become a constant.
struct Letters{Bytes} end
Letters(text::String) = Letters{Tuple(codeunits(text))}()
macro t_str(text)
    return Letters(unescape_string(text))
end
@inline Base.length(::Letters{Bytes}) where {Bytes} = length(Bytes)
@inline @generated place_of(::Letters{Bytes}) where {Bytes} = table_code(UInt8[Bytes...], 1)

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

@noinline function emit_byte!(bytes::List{UInt8}, b::UInt8)
    if b < 0x20
        i = 2 * Int(b - 0x02) + 1
        emit_byte!(bytes, BPE_PAIRS[i])
        emit_byte!(bytes, BPE_PAIRS[i + 1])
    else
        push!(bytes, b)
    end
    return nothing
end

# Write the lines of a marked text for plots of which some have the features `with` and some lack the features `without`.
function text!(bytes::List{UInt8}, text::Constants{UInt8}, with::Features, without::Features = ~with)
    ## How many marks are open, and which one of them hides the lines, or 0.
    open = hiding = 0
    for byte in text
        if byte == END_MARK
            open == hiding && (hiding = 0)
            open -= 1
        elseif byte >= WITH_MARK
            open += 1
            features = byte < WITHOUT_MARK ? with : without
            hiding == 0 && (features >> (byte & 0x3f)) & 1 == 0 && (hiding = open)
        elseif hiding == 0
            byte < 0x20 ? emit_byte!(bytes, byte) : push!(bytes, byte)
        end
    end
    return nothing
end
