# # Shaders put together from pieces
#
# A browser compiles a shader in a time that grows with its text, and Safari takes long for a large one. So a shader has
# only what its plot needs. The files in `shaders` mark the lines for a *feature*, something that not every plot has:
#
#     //#if DASHES
#     edge = max(edge, distance_to_dash(…));
#     //#end

# The features, one bit each: clip planes, colors from a colormap, colors from a picture, dashes, sharp edges for a plot
# without transparency, shapes from curves, a stroke or a glow around shapes, the three computations of `lengths.wgsl`, a plot
# that appears or disappears, what `mix.wgsl` mixes (places of points or colors), a text that is written, and the numbers of
# the pieces in place of their colors: see `draw_numbers!`. The last row has light on surfaces, places in the scene for light
# or clip planes, plots that are see-through in any order (`draw_transparent!`), depths that the shader finds itself, voxels, and
# the ways to look at a volume: the surface at a value, the highest value, colors that add up, smoke, smoke whose values
# are places in the colormap, and surfaces inside each other.
const FEATURES = ("CUT", "VALUES", "PICTURE", "DASHES", "HARD", "CURVES", "RIM", "FIRST", "SECOND", "THIRD", "PRESENCE", "POINTS", "COLORS", "WRITTEN", "NUMBERS",
    "LIT", "WORLD", "SEE_THROUGH", "DEPTH", "VOXELS", "SURFACE", "HIGHEST", "SUMS", "SMOKE", "INDEXED", "SHELLS")
const CUT, VALUES, PICTURE, DASHES, HARD, CURVES, RIM, FIRST, SECOND, THIRD, PRESENCE, POINTS, COLORS, WRITTEN, NUMBERS,
    LIT, WORLD, SEE_THROUGH, DEPTH, VOXELS_FEATURE, SURFACE, HIGHEST, SUMS, SMOKE, INDEXED, SHELLS = ntuple(i -> UInt32(1) << (i - 1), length(FEATURES))

# A part of a shader's text, for a plot that has the features `with` and none of the features `without`.
struct ShaderPart
    with::UInt32
    without::UInt32
    text::String
end

# Cut the file `name` into its parts, without comments and indentation. This runs while Julia compiles the package.
function shader_parts(name)
    path = joinpath(@__DIR__, "shaders", name)
    include_dependency(path)
    parts, open = ShaderPart[], [(UInt32(0), UInt32(0))]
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
            bit = UInt32(1) << (findfirst(==(line[7:end]), FEATURES)::Int - 1)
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
            line = strip(first(split(line, "//")))
            isempty(line) || println(text, line)
        end
    end
    cut!()
    length(open) == 1 || error("$name has an open //#if")
    return parts
end

const COMMON = shader_parts("common.wgsl")
const LENGTHS = shader_parts("lengths.wgsl")
const MIX = shader_parts("mix.wgsl")
const TOGETHER = shader_parts("together.wgsl")

# ## Text as bytes

function text!(bytes::Vector{UInt8}, text::String)
    for i in 1:ncodeunits(text)
        push!(bytes, codeunit(text, i))
    end
    return nothing
end
function text!(bytes::Vector{UInt8}, number::Int)
    number >= 10 && text!(bytes, number ÷ 10)
    push!(bytes, 0x30 + (number % 10) % UInt8)
    return nothing
end
text!(bytes::Vector{UInt8}, first, second, rest...) = (text!(bytes, first); text!(bytes, second, rest...))

function text!(bytes::Vector{UInt8}, parts::Vector{ShaderPart}, features::UInt32)
    for part in parts
        part.with & ~features == 0 && part.without & features == 0 && text!(bytes, part.text)
    end
    return nothing
end
