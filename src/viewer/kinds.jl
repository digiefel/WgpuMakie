# # Kinds of plot
#
# A *kind* is what a plot is drawn as, such as lines, shapes or triangles. Each kind is declared once, below, as a table of its
# attributes and the text of its shader. General code reads a plot from the figure description, makes its buffers, writes
# new values into them and builds its shader, from this table alone.
#
# In the description, an attribute has one value for the whole plot or many in an array. The core writes the lines of the
# shader that read it, so the shader calls `size_at(i)` in both cases:
#
#     size = 9                   fn size_at(i: u32) -> vec2f { return plot.size.xy; }
#     size = array 7             fn size_at(i: u32) -> vec2f { return vec2f(size[2 * i], size[2 * i + 1]); }

"""
An attribute of a [`Kind`](@ref): its `name`, how many numbers its value has, and the `value` that it has if the plot gives
none. `stages` are the parts of the shader that read an array of values: `VERTEX`, `FRAGMENT` or both. An attribute with
no stages has one value for the whole plot.
"""
struct Attribute
    name::String
    width::Int
    value::NTuple{4, Float32}
    stages::UInt8
end
Attribute(name, width, value::Tuple, stages = 0x0) = Attribute(name, width, ntuple(i -> i <= length(value) ? Float32(value[i]) : 0.0f0, 4), stages)
Attribute(name, width, value::Real, stages = 0x0) = Attribute(name, width, (value,), stages)

# How many pieces a plot has: a rectangle for each point, a rectangle for each segment between two points, triangles between
# the points whose numbers are in the array `faces`, a rectangle for each string of a text, those triangles once at each point,
# or a single box.
@enum Pieces::UInt8 EACH_POINT EACH_SEGMENT EACH_FACE EACH_STRING EACH_PLACE ONE_BOX

# The numbers of the attributes that the core itself looks at, or 0 for those that a kind lacks.
struct Roles
    position::Int
    color::Int
    colormap::Int
    clip_planes::Int
    faces::Int
    segments::Int
    pattern::Int
    shape::Int
    outlines::Int
    strokewidth::Int
    glowwidth::Int
    presence::Int
    model::Int
    space::Int
    transform_marker::Int
    outline::Int
    width::Int
    scale::Int
    written::Int
    share_of_width::Int
    moment::Int
    number::Int
    normal::Int
    shading::Int
    algorithm::Int
end

"""
A kind of plot. `places[i]` is where attribute `i` begins in the values that all pieces of a plot share, as a number of
rows of 4 values.
"""
struct Kind
    name::String
    pieces::Pieces
    attributes::Vector{Attribute}
    places::Vector{Int}
    rows::Int
    # Whether an attribute only has whole numbers, which can't be mixed between two figures.
    steps::Vector{Bool}
    shader::Vector{ShaderPart}
    roles::Roles
end
rows(attribute::Attribute) = attribute.width == 16 ? 4 : 1
function Kind(name, pieces, attributes, shader)
    all = Attribute[EVERY_PLOT; attributes]
    places = Int[sum(rows, all[1:(i - 1)]; init = 0) for i in eachindex(all)]
    roles = Roles((something(findfirst(attribute -> attribute.name == string(role), all), 0) for role in fieldnames(Roles))...)
    steps = Bool[attribute.name in STEPS for attribute in all]
    return Kind(name, pieces, all, places, sum(rows, all), steps, shader, roles)
end

const STEPS = ("space", "nearest", "interpolate", "cap", "segments", "markerspace", "transform_marker", "shape",
    "shading", "counts", "algorithm", "cells")

# The attributes of all kinds. `space` says in which units the points are: 0 for those of the data, 1 for pixels, 2 for a
# share of the scene from 0 to 1, 3 for the space of the picture itself, and 4 for the data as the camera has turned them.
# `model` moves and scales the points. `depth_shift` moves the plot nearer or farther. A clip plane has the direction in
# which it lets points show, and its distance from the origin. The rest turns a value into a color: see `color_of` in
# `common.wgsl`.
const EVERY_PLOT = [
    Attribute("model", 16, 0),
    Attribute("space", 1, 0),
    Attribute("depth_shift", 1, 0),
    Attribute("clip_planes", 4, 0, VERTEX | FRAGMENT),
    Attribute("colormap", 4, 0, FRAGMENT),
    Attribute("colorrange", 2, (0, 1)),
    Attribute("lowclip", 4, 0),
    Attribute("highclip", 4, 0),
    Attribute("nan_color", 4, 0),
    # 1 if a value takes the nearest color of the colormap, and 0 if it mixes the two next to it.
    Attribute("nearest", 1, 0),
    # Whether a picture is smooth between its places: 1 or 0.
    Attribute("interpolate", 1, 0),
    # How much of its opacity the plot or a piece of it has while it appears or disappears between two figures.
    Attribute("presence", 1, 1, FRAGMENT),
    # The number of the plot, which the core fills in.
    Attribute("number", 1, 0),
]

# `cap` is the shape of the ends: 0 for a cut at the point, 1 for a cut half a width behind it, 2 for round. With `segments`,
# each two points are a line of their own. `pattern` describes the dashes: see `distance_to_dash` in `lines.wgsl`.
const LINES = Kind("lines", EACH_SEGMENT, [
    Attribute("position", 3, 0, VERTEX),
    Attribute("color", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("width", 1, 1, VERTEX),
    Attribute("cap", 1, 0),
    Attribute("segments", 1, 0),
    Attribute("pattern", 1, 0, FRAGMENT),
    Attribute("pattern_length", 1, 1),
    # How much of its width a line has while it shrinks or grows.
    Attribute("share_of_width", 1, 1),
], shader_parts("lines.wgsl"))

# Markers and letters. The rectangle of a marker has its lower left corner at `offset` from the point, in the units of
# `markerspace`, and turns around the point by the quaternion `rotation`. `marker_offset` moves the point itself. `shape` is
# a formula: 0 a circle, 1 a rectangle, 2 one with round corners, 4 a triangle, 5 an ellipse. It fills the share `filled` of
# the marker's rectangle. For 3, the shape comes from curves: `outline` is where they begin in the array `outlines`. `region`
# is the part of a picture that the marker shows.
const SHAPES = Kind("shapes", EACH_POINT, [
    Attribute("position", 3, 0, VERTEX),
    Attribute("color", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("size", 2, (1, 1), VERTEX),
    Attribute("offset", 2, 0, VERTEX),
    Attribute("marker_offset", 3, 0, VERTEX),
    Attribute("rotation", 4, (0, 0, 0, 1), VERTEX),
    Attribute("markerspace", 1, 1),
    Attribute("scale", 3, (1, 1, 1)),
    Attribute("transform_marker", 1, 0),
    Attribute("shape", 1, 0),
    Attribute("filled", 1, 1),
    Attribute("outline", 1, 0, FRAGMENT),
    Attribute("outlines", 1, 0, FRAGMENT),
    Attribute("region", 4, (0, 0, 1, 1), FRAGMENT),
    Attribute("strokewidth", 1, 0),
    Attribute("strokecolor", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("glowwidth", 1, 0),
    Attribute("glowcolor", 4, 0),
    # 1 for a text that is written while it appears, instead of fading in.
    Attribute("written", 1, 0),
    # The strings of a text, for `melting.wgsl`.
    Attribute("strings", 1, 0),
], [shader_parts("curves.wgsl"); shader_parts("shapes.wgsl")])

# How a surface looks in the light, as Makie's attributes with these names say. `shading` is 1 if light falls on it. `normal`
# points away from the surface at each corner of a triangle.
const IN_LIGHT = [
    Attribute("shading", 1, 0),
    Attribute("diffuse", 3, 1),
    Attribute("specular", 3, 0),
    Attribute("shininess", 1, 1),
    Attribute("backlight", 1, 0),
]

# Meshes, surfaces, polygons, bands and images. `uv` is the place of each point in the picture, which `uv_transform` changes first.
const TRIANGLES_BETWEEN = Kind("triangles", EACH_FACE, [
    Attribute("position", 3, 0, VERTEX),
    Attribute("color", 4, (0, 0, 0, 1), VERTEX | FRAGMENT),
    Attribute("faces", 3, 0),
    Attribute("uv", 2, 0, VERTEX),
    Attribute("uv_transform", 16, 0),
    Attribute("normal", 3, 0, VERTEX),
    IN_LIGHT...,
], [shader_parts("lights.wgsl"); shader_parts("triangles.wgsl")])

# One mesh at many places. `corner` are the points of the mesh, which `faces`, `uv` and `normal` belong to, and all else has
# a value for each place.
const MESHES = Kind("meshes", EACH_PLACE, [
    Attribute("position", 3, 0, VERTEX),
    Attribute("color", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("size", 3, (1, 1, 1), VERTEX),
    Attribute("rotation", 4, (0, 0, 0, 1), VERTEX),
    Attribute("scale", 3, (1, 1, 1)),
    Attribute("transform_marker", 1, 0),
    Attribute("corner", 3, 0, VERTEX),
    Attribute("faces", 3, 0),
    Attribute("uv", 2, 0, VERTEX),
    Attribute("uv_transform", 16, 0),
    Attribute("normal", 3, 0, VERTEX),
    IN_LIGHT...,
], [shader_parts("lights.wgsl"); shader_parts("meshes.wgsl")])

# Values or colors in the box from `low` to `high`, `counts` of them along each side. `algorithm` is the number that Makie
# gives the way to look at them: see `look` in `frame.jl`.
const VOLUMES = Kind("volume", ONE_BOX, [
    Attribute("color", 4, 0, FRAGMENT),
    Attribute("low", 3, 0),
    Attribute("high", 3, (1, 1, 1)),
    Attribute("counts", 3, (1, 1, 1)),
    Attribute("algorithm", 1, 0),
    Attribute("samples", 1, 200),
    Attribute("absorption", 1, 1),
    Attribute("isovalue", 1, 0),
    Attribute("isorange", 1, 0),
    IN_LIGHT...,
], [shader_parts("lights.wgsl"); shader_parts("boxes.wgsl"); shader_parts("volume.wgsl")])

# Voxels in the box from `low` to `high`. `gap` is the room between two of them, as a share of a voxel.
const VOXELS = Kind("voxels", ONE_BOX, [
    Attribute("cells", 4, 0, FRAGMENT),
    Attribute("low", 3, 0),
    Attribute("high", 3, (1, 1, 1)),
    Attribute("counts", 3, (1, 1, 1)),
    Attribute("gap", 1, 0),
    IN_LIGHT...,
], [shader_parts("lights.wgsl"); shader_parts("boxes.wgsl"); shader_parts("voxels.wgsl")])

# A text that turns into another one, between two figures: `next_` stands before what belongs to the second text. The strings
# are in the arrays `strings`: see `melting.wgsl`.
# A browser allows a stage at most 8 arrays, and the vertex shader reads 8 already.
const MELTING = Kind("melting", EACH_STRING, [
    Attribute("position", 3, 0, VERTEX),
    Attribute("next_position", 3, 0, VERTEX),
    Attribute("rotation", 4, (0, 0, 0, 1), VERTEX),
    Attribute("next_rotation", 4, (0, 0, 0, 1), VERTEX),
    Attribute("color", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("next_color", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("strings", 1, 0, VERTEX | FRAGMENT),
    Attribute("next_strings", 1, 0, VERTEX | FRAGMENT),
    Attribute("outlines", 1, 0, VERTEX | FRAGMENT),
    Attribute("next_outlines", 1, 0, VERTEX | FRAGMENT),
    Attribute("markerspace", 1, 1),
    Attribute("moment", 1, 0),
], [shader_parts("curves.wgsl"); shader_parts("melting.wgsl")])

const KINDS = [LINES, SHAPES, TRIANGLES_BETWEEN, MESHES, VOLUMES, VOXELS, MELTING]

# ## The lines that read the attributes

# How an array holds its numbers: as decimal numbers, as whole ones, or as colors of 4 bytes.
@enum Element::UInt8 DECIMAL WHOLE BYTES

# An attribute as a plot has it: `width` numbers of type `element` for each point, or `width` 0 for one value.
struct Source
    element::Element
    width::Int
end
const ONE_VALUE = Source(DECIMAL, 0)
is_many(source::Source) = source.width != 0

vector_type(width) = width == 1 ? "f32" : width == 2 ? "vec2f" : width == 3 ? "vec3f" : width == 4 ? "vec4f" : "mat4x4f"

"""
Write the text of the shader for a plot of `kind` with these `sources` and `features`. The arrays follow the two uniforms
in the order of the attributes. A shader that draws or computes dashes has `lengths` after them.
"""
function shader_text!(bytes::Vector{UInt8}, kind::Kind, body::Vector{ShaderPart}, sources::Vector{Source}, features::UInt32)
    text!(bytes, "struct Plot {\n")
    for attribute in kind.attributes
        text!(bytes, "@align(16) ", attribute.name, ": ", vector_type(attribute.width), ",\n")
    end
    text!(bytes, "}\n@group(0) @binding(1) var<uniform> plot: Plot;\n")
    binding = 2
    for i in 1:length(kind.attributes)
        kind.attributes[i].stages == 0 && continue
        read_attribute!(bytes, kind.attributes[i], sources[i], binding)
        is_many(sources[i]) && (binding += 1)
    end
    if features & (DASHES | FIRST | SECOND | THIRD) != 0
        access = features & DASHES != 0 ? "read" : "read_write"
        text!(bytes, "@group(0) @binding(", binding, ") var<storage, ", access, "> lengths: array<f32>;\n")
    end
    if features & PICTURE != 0
        ## A picture has no single color, so its size is there instead.
        text!(bytes, "fn picture_size() -> vec2u { return vec2u(plot.color.xy); }\n")
    end
    text!(bytes, COMMON, features)
    text!(bytes, body, features)
    return nothing
end

function read_attribute!(bytes, attribute::Attribute, source::Source, binding::Int)
    name, type = attribute.name, vector_type(attribute.width)
    if !is_many(source)
        text!(bytes, "fn ", name, "_at(i: u32) -> ", type, " { return plot.", name, "; }\n")
        name == "width" && text!(bytes, "const EACH_WIDTH = false;\n")
        return nothing
    end
    name == "width" && text!(bytes, "const EACH_WIDTH = true;\n")
    word = source.element == DECIMAL ? "f32" : "u32"
    text!(bytes, "@group(0) @binding(", binding, ") var<storage, read> ", name, ": array<", word, ">;\n")
    width = source.element == BYTES ? 1 : source.width
    text!(bytes, "fn ", name, "_count() -> u32 { return arrayLength(&", name, ") / ", width, "u; }\n")
    text!(bytes, "fn ", name, "_at(i: u32) -> ", type, " { return ")
    if source.element == BYTES
        text!(bytes, "unpack4x8unorm(", name, "[i]); }\n")
        return nothing
    end
    attribute.width == 1 || text!(bytes, type, "(")
    for k in 1:attribute.width
        k == 1 || text!(bytes, ", ")
        if k > width
            text!(bytes, k == 4 ? "1" : "0")
        else
            text!(bytes, source.element == WHOLE ? "f32(" : "(", name, "[", width, " * i + ", k - 1, "])")
        end
    end
    text!(bytes, attribute.width == 1 ? "; }\n" : "); }\n")
    return nothing
end
