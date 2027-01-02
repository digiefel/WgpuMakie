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

const STEPS = ("space", "interpolate", "cap", "segments", "markerspace", "transform_marker", "shape",
    "shading", "counts", "algorithm", "cells")

"""
An attribute of a [`Kind`](@ref): its `name`, how many numbers its value has, and the `value` that it has if the plot gives
none. `stages` are the parts of the shader that read an array of values: `VERTEX`, `FRAGMENT` or both, and `COMPUTING` for the
computations that need to know where the pieces of a plot are, see `large.jl`. Browsers allow 8 arrays for each stage. An
attribute with no stages has one value for the whole plot.
"""
struct Attribute <: Record
    # The place of its name in `NAMES`. For `next_position` of a melting text, `next_of` is the place of `position`, and otherwise 0.
    name::Small{UInt8}
    next_of::Small{UInt8}
    width::Small{UInt8}
    stages::UInt8
    # Where it begins in the values that all pieces of a plot share, as a number of rows of 4 values: `Kind` counts them.
    place::Small{UInt8}
    # Whether it only has whole numbers, which can't be mixed between two figures.
    steps::Bool
    value::NTuple{4, Float32}
end
Attribute(name::String, width, value::Tuple, stages = 0x0) =
    Attribute(place_of_name(name), startswith(name, "next_") ? place_of_name(name[6:end]) : 0, width, UInt8(stages), 0, name in STEPS,
        ntuple(i -> i <= length(value) ? Float32(value[i]) : 0.0f0, 4))
Attribute(name::String, width, value::Real, stages = 0x0) = Attribute(name, width, (value,), stages)

# The names of the attributes, each one once: many kinds have the same.
const ALL_NAMES = String[]
place_of_name(name) = @something findfirst(==(name), ALL_NAMES) length(push!(ALL_NAMES, name))
struct AttributeName{Text} <: Record
    key::UInt64
    text::Text
end
pack!(table::Vector{UInt8}, name::AttributeName{String}) = AttributeName(name.key, pack!(table, name.text))
key(attribute::At{Attribute}) = NAMES[attribute.name].key

pack_shader!(table::Vector{UInt8}, text::String) = pack!(table, as_bytes(shorten(text, SHORT_NAMES)))

# How many pieces a plot has: a rectangle for each point, a rectangle for each segment between two points, triangles between
# the points whose numbers are in the array `faces`, a rectangle for each string of a text, those triangles once at each point,
# or a single box.
@enum Pieces::UInt8 EACH_POINT EACH_SEGMENT EACH_FACE EACH_STRING EACH_PLACE ONE_BOX

# The numbers of the attributes that the core itself looks at, or 0 for those that a kind lacks.
struct Roles <: Record
    position::Small{UInt8}
    color::Small{UInt8}
    colormap::Small{UInt8}
    clip_planes::Small{UInt8}
    strings::Small{UInt8}
    faces::Small{UInt8}
    segments::Small{UInt8}
    pattern::Small{UInt8}
    shape::Small{UInt8}
    outlines::Small{UInt8}
    strokewidth::Small{UInt8}
    glowwidth::Small{UInt8}
    size::Small{UInt8}
    offset::Small{UInt8}
    marker_offset::Small{UInt8}
    rotation::Small{UInt8}
    filled::Small{UInt8}
    presence::Small{UInt8}
    model::Small{UInt8}
    space::Small{UInt8}
    transform_marker::Small{UInt8}
    outline::Small{UInt8}
    triangles::Small{UInt8}
    width::Small{UInt8}
    scale::Small{UInt8}
    written::Small{UInt8}
    share_of_width::Small{UInt8}
    moment::Small{UInt8}
    number::Small{UInt8}
    overdraw::Small{UInt8}
    hard_edges::Small{UInt8}
    before::Small{UInt8}
    normal::Small{UInt8}
    shading::Small{UInt8}
    algorithm::Small{UInt8}
    interpolate::Small{UInt8}
    counts::Small{UInt8}
    layers::Small{UInt8}
    last_first::Small{UInt8}
    first_in_order::Small{UInt8}
    corners::Small{UInt8}
    faintest::Small{UInt8}
    largest::Small{UInt8}
    cap::Small{UInt8}
    markerspace::Small{UInt8}
    depth_shift::Small{UInt8}
    first_space::Small{UInt8}
    first_model::Small{UInt8}
    ball::Small{UInt8}
    has::Small{UInt8}
end

# A kind of plot. All pieces of a plot share `rows` rows of 4 values. Two of its fields are vectors while
# Julia compiles the core, and then their places in the table.
struct Kind{Attributes, Shader} <: Record
    key::UInt64
    pieces::Pieces
    attributes::Attributes
    rows::Small{UInt8}
    shader::Shader
    roles::Roles
    # The features that only some of the plots with one shader need to have. 0 if each plot of this kind has a shader for itself.
    shares::Features
end
rows(width) = width == 16 ? 4 : 1
all_differ(a, others) = all(b -> b.name != a.name, others)
function Kind(name::String, pieces, attributes, shader, shares = Features(0))
    row, all = 0, Attribute[]
    ## An attribute that a kind has under the name of one of `EVERY_PLOT` takes its place.
    own(a) = something(findfirst(b -> b.name == a.name, attributes), 0)
    shared = [own(a) == 0 ? a : attributes[own(a)] for a in EVERY_PLOT]
    for a in [shared; filter(a -> all_differ(a, EVERY_PLOT), attributes)]
        push!(all, Attribute(a.name, a.next_of, a.width, a.stages, row, a.steps, a.value))
        row += rows(a.width.value)
    end
    roles = Roles((something(findfirst(attribute -> ALL_NAMES[attribute.name.value] == string(role), all), 0) for role in fieldnames(Roles))...)
    return Kind(name_of(name), pieces, all, Small{UInt8}(row), shader, roles, shares)
end
pack!(table::Vector{UInt8}, kind::Kind) =
    Kind(kind.key, kind.pieces, pack!(table, kind.attributes), kind.rows, pack_shader!(table, kind.shader), kind.roles, kind.shares)

# The attributes of all kinds. `space` says in which units the points are: 0 for those of the data, 1 for pixels, 2 for a
# share of the scene from 0 to 1, 3 for the space of the picture itself, and 4 for the data as the camera has turned them.
# `model` moves and scales the points. `depth_shift` moves the plot nearer or farther. A clip plane has the direction in
# which it lets points show, and its distance from the origin. The rest turns a value into a color: see `color_of` in
# `common.wgsl`.
const EVERY_PLOT = [
    Attribute("model", 16, 0),
    Attribute("space", 1, 0),
    Attribute("depth_shift", 1, 0),
    Attribute("clip_planes", 4, 0, VERTEX | FRAGMENT | COMPUTING),
    Attribute("colormap", 4, 0, FRAGMENT),
    Attribute("colorrange", 2, (0, 1)),
    Attribute("lowclip", 4, 0),
    Attribute("highclip", 4, 0),
    Attribute("nan_color", 4, 0),
    # Whether a picture is smooth between its places: 1 or 0.
    Attribute("interpolate", 1, 0),
    # How much of its opacity the plot or a piece of it has while it appears or disappears between two figures.
    Attribute("presence", 1, 1, FRAGMENT),
    # The number of the plot, which the core fills in.
    Attribute("number", 1, 0),
    # 1 if it is in front of all other plots, whatever their depths are.
    Attribute("overdraw", 1, 0),
    # The layer of its first piece, as 65536 times the first number plus the second, and its depth without layers: see `large.jl`. Without
    # layers, the first number is -1.
    Attribute("layers", 3, -1),
    # 1 if its last piece is drawn first.
    Attribute("last_first", 1, 0),
    # The place of its first piece among those of all plots that are drawn in the order of their distance: see `order.jl`.
    Attribute("first_in_order", 1, 0),
    # The features of the plot and its arrays, each as the sum of their bits, for a shader that draws several plots.
    Attribute("has", 2, 0),
]
const SHARED_ATTRIBUTES = length(EVERY_PLOT)

# `cap` is the shape of the ends: 0 for a cut at the point, 1 for a cut half a width behind it, 2 for round. With `segments`,
# each two points are a line of their own. `pattern` describes the dashes: see `distance_to_dash` in `lines.wgsl`.
const LINES = Kind("lines", EACH_SEGMENT, [
    Attribute("position", 3, 0, VERTEX | COMPUTING),
    Attribute("color", 4, (0, 0, 0, 1), VERTEX | FRAGMENT),
    Attribute("width", 1, 1, VERTEX | COMPUTING),
    Attribute("cap", 1, 0),
    Attribute("segments", 1, 0),
    Attribute("pattern", 1, 0, FRAGMENT),
    Attribute("pattern_length", 1, 1),
    # How much of its width a line has while it shrinks or grows.
    Attribute("share_of_width", 1, 1),
    # The largest of the widths.
    Attribute("largest", 1, 1),
    # How many corners a segment has, which the core fills in.
    Attribute("corners", 1, 4),
    # The least opacity that a point has, times the share of the line that its dashes cover. 0 if it isn't known.
    Attribute("faintest", 1, 0),
    # 1 if the shader makes no soft edges, because the user has turned them off.
    Attribute("hard_edges", 1, 0),
], marked_text("lines.wgsl"), CUT | VALUES | WORLD)

# Markers and letters. The rectangle of a marker has its lower left corner at `offset` from the point, in the units of
# `markerspace`, and turns around the point by the quaternion `rotation`. `marker_offset` moves the point itself. `shape` is
# a formula: 0 a circle, 1 a rectangle, 2 one with round corners, 4 a triangle, 5 an ellipse, 6 the rectangle of
# `FastPixel()`: see `pixels.wgsl`. It fills the share `filled` of the marker's rectangle. For 3, the shape comes from curves: `outline` is
# where they begin in the array `outlines`. If that shape has only straight sides and is the same for all markers, `triangles` has the corners of
# the triangles that fill it, three for each. `region` is the part of a picture that the marker shows. A browser allows 8 arrays for the corners, so markers
# with clip planes have shaders of their own.
const SHAPES = Kind("shapes", EACH_POINT, [
    Attribute("position", 3, 0, VERTEX | COMPUTING),
    Attribute("color", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("size", 2, (1, 1), VERTEX | COMPUTING),
    Attribute("offset", 2, 0, VERTEX | COMPUTING),
    Attribute("marker_offset", 3, 0, VERTEX | COMPUTING),
    Attribute("rotation", 4, (0, 0, 0, 1), VERTEX | COMPUTING),
    Attribute("markerspace", 1, 1),
    Attribute("scale", 3, (1, 1, 1)),
    Attribute("transform_marker", 1, 0),
    Attribute("shape", 1, 0),
    Attribute("filled", 1, 1),
    Attribute("outline", 1, 0, VERTEX | FRAGMENT),
    Attribute("outlines", 1, 0, VERTEX | FRAGMENT),
    Attribute("triangles", 3, 0, VERTEX),
    Attribute("region", 4, (0, 0, 1, 1), FRAGMENT),
    Attribute("strokewidth", 1, 0),
    Attribute("strokecolor", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("glowwidth", 1, 0),
    Attribute("glowcolor", 4, 0),
    # 1 for a text that is written while it appears, instead of fading in.
    Attribute("written", 1, 0),
    # The strings of a text, for `melting.wgsl`.
    Attribute("strings", 1, 0),
    # The least opacity that a marker has, 0 if it isn't known.
    Attribute("faintest", 1, 0),
    # 1 if the shader makes no soft edges, because the user has turned them off.
    Attribute("hard_edges", 1, 0),
    # How many markers `FastPixel()` the plots before this one have that share its pixels, and how many this plot has, each as two numbers: see `share_pixels!`.
    Attribute("before", 4, 0),
], marked_text("curves.wgsl") * marked_text("shapes.wgsl"), VALUES | PICTURE | HARD | CURVES | RIM | LISTED)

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
    Attribute("position", 3, 0, VERTEX | COMPUTING),
    Attribute("color", 4, (0, 0, 0, 1), VERTEX | FRAGMENT),
    Attribute("faces", 3, 0, COMPUTING),
    Attribute("uv", 2, 0, VERTEX),
    Attribute("uv_transform", 16, 0),
    Attribute("normal", 3, 0, VERTEX),
    IN_LIGHT...,
], marked_text("lights.wgsl") * marked_text("triangles.wgsl"), CUT | VALUES | PICTURE | LIT | WORLD)

# One mesh at many places. `corner` are the points of the mesh, which `faces`, `uv` and `normal` belong to, and all else has
# a value for each place. Only the shader for the pixels uses the clip planes, because a browser may allow no more than 8 arrays in each shader.
const MESHES = Kind("meshes", EACH_PLACE, [
    Attribute("position", 3, 0, VERTEX | COMPUTING),
    Attribute("color", 4, (0, 0, 0, 1), VERTEX | FRAGMENT),
    Attribute("clip_planes", 4, 0, FRAGMENT | COMPUTING),
    Attribute("size", 3, (1, 1, 1), VERTEX | COMPUTING),
    Attribute("rotation", 4, (0, 0, 0, 1), VERTEX | COMPUTING),
    Attribute("scale", 3, (1, 1, 1)),
    Attribute("transform_marker", 1, 0),
    Attribute("corner", 3, 0, VERTEX),
    Attribute("faces", 3, 0),
    Attribute("uv", 2, 0, VERTEX),
    Attribute("uv_transform", 16, 0),
    Attribute("normal", 3, 0, VERTEX),
    # The box around the points of the mesh.
    Attribute("low", 3, 0),
    Attribute("high", 3, 0),
    # If the mesh is the sphere inside this box, the middle of the places and the usual radius of a sphere there. The radius is 0 for other meshes.
    Attribute("ball", 4, 0),
    # The least opacity that a mesh has, 0 if it isn't known.
    Attribute("faintest", 1, 0),
    IN_LIGHT...,
], marked_text("lights.wgsl") * marked_text("meshes.wgsl"), CUT | VALUES | PICTURE | LIT | WORLD | LISTED)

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
], marked_text("lights.wgsl") * marked_text("boxes.wgsl") * marked_text("volume.wgsl"))

# Voxels in the box from `low` to `high`. `gap` is the room between two of them, as a share of a voxel.
const VOXELS = Kind("voxels", ONE_BOX, [
    Attribute("cells", 4, 0, FRAGMENT),
    Attribute("low", 3, 0),
    Attribute("high", 3, (1, 1, 1)),
    Attribute("counts", 3, (1, 1, 1)),
    Attribute("gap", 1, 0),
    # A picture for the sides of the voxels, and the part of it for each side: see `voxels.wgsl`.
    Attribute("color", 4, 0, FRAGMENT),
    Attribute("sides", 2, 0, FRAGMENT),
    IN_LIGHT...,
], marked_text("lights.wgsl") * marked_text("boxes.wgsl") * marked_text("voxels.wgsl"))

# A text that turns into another one, between two figures: `next_` stands before what belongs to the second text. The strings
# are in the arrays `strings`: see `melting.wgsl`.
const MELTING = Kind("melting", EACH_STRING, [
    Attribute("position", 3, 0, VERTEX),
    Attribute("next_position", 3, 0, VERTEX),
    Attribute("rotation", 4, (0, 0, 0, 1), VERTEX),
    Attribute("next_rotation", 4, (0, 0, 0, 1), VERTEX),
    Attribute("color", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("next_color", 4, (0, 0, 0, 1), FRAGMENT),
    Attribute("strings", 1, 0, VERTEX | FRAGMENT),
    Attribute("next_strings", 1, 0, VERTEX | FRAGMENT),
    Attribute("outlines", 1, 0, FRAGMENT),
    Attribute("next_outlines", 1, 0, FRAGMENT),
    Attribute("markerspace", 1, 1),
    Attribute("moment", 1, 0),
    # The units of `position`, as `space` and `model` are those of `next_position`. They differ if a transition begins in the middle of another one,
    # whose points are places in the picture already.
    Attribute("first_space", 1, 0),
    Attribute("first_model", 16, 0),
], marked_text("curves.wgsl") * marked_text("melting.wgsl"))

const ALL_KINDS = [LINES, SHAPES, TRIANGLES_BETWEEN, MESHES, VOLUMES, VOXELS, MELTING]
# The shaders and parts of shaders that belong to no kind.
const SHARED_SHADERS = map(marked_text, ["$name.wgsl" for name in ("common", "lengths", "mix", "together", "farthest", "hidden", "lists", "thinning", "sorted", "pixels", "filling", "limits", "newest", "distances", "order", "smooth", "again")])
const SHORT_NAMES = short_names([SHARED_SHADERS; [kind.shader for kind in ALL_KINDS]],
    [WRITTEN_NAMES; [name * ending for name in ALL_NAMES for ending in ("", "_at", "_count")]])

const TABLE = UInt8[]
# The build reads the kinds from here, because in a build for browsers an address has too few bits for the memory of the build itself.
const PACKED_KINDS = [pack!(TABLE, kind) for kind in ALL_KINDS]
const KINDS = pack!(TABLE, PACKED_KINDS)
const NAMES = pack!(TABLE, [AttributeName(name_of(name), name) for name in ALL_NAMES])
const MELTING_KIND = length(KINDS)
const COMMON, LENGTHS, MIX, TOGETHER, FARTHEST, HIDDEN, LISTS, THINNING, SORTED, PIXELS_SHADER, FILLING, FINDS_LIMITS, NEWEST, DISTANCES, ORDER, SMOOTH, AGAIN = [pack_shader!(TABLE, text) for text in SHARED_SHADERS]

@eval @noinline table() = $(table_code(TABLE))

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

# The type of a value with this many numbers in the language of shaders, for `text!`.
struct VectorType
    width::Int
end
function text!(bytes::List{UInt8}, type::VectorType)
    width = type.width
    width == 1 && return text!(bytes, t"f32")
    width == 2 && return text!(bytes, t"vec2f")
    width == 3 && return text!(bytes, t"vec3f")
    width == 4 && return text!(bytes, t"vec4f")
    return text!(bytes, t"mat4x4f")
end

# The bits for the features come first, so there can be 52 of them, and up to 12 arrays.
const FIRST_ARRAY_BIT = length(FEATURES)
# Whether the attribute can be an array in a shader for several plots with these features. The first such attribute of the kind has the lowest bit. A shader for
# circles alone lacks what they don't have, and so does one for plain shapes.
is_shared_array(kind::At{<:Kind}, attribute::At{Attribute}, features::Features) = attribute.stages & UInt8(VERTEX | FRAGMENT) != 0 && key(attribute) != name"triangles" &&
    (kind.shares & CUT != 0 || key(attribute) != name"clip_planes") &&
    !(features & ROUND != 0 && key(attribute) == name"rotation") &&
    !(features & (ROUND | SOLID) != 0 && key(attribute) in (name"outline", name"outlines", name"region", name"strokecolor"))
# The type of its values there. All plots with the shader have the same one. A color is one of 4 bytes, or a value for the colormap.
function shared_source(attribute::At{Attribute}, gives_values::Bool)
    key(attribute) == name"color" && gives_values && return Source(DECIMAL, 1)
    key(attribute) in (name"color", name"colormap", name"strokecolor") && return Source(BYTES, 4)
    key(attribute) == name"outline" && return Source(WHOLE, 1)
    return Source(DECIMAL, attribute.width)
end

"""
Write the text of a shader for several plots of `kind`. Some of them have the features and arrays `with`, and some lack those in `without`. All arrays that
the kind can have are bound, and the list of pieces, so that each such shader can take the place of another one.
"""
function shared_text!(bytes::List{UInt8}, kind::At{<:Kind}, with::UInt64, without::UInt64, covers::Bool)
    covers ? text!(bytes, t"const COVERS = true;\n") : text!(bytes, t"const COVERS = false;\n")
    plot_text!(bytes, kind)
    text!(bytes, t"fn uses(feature: u32) -> bool { return (u32(plot.has.x) & feature) != 0; }\nfn lacks(feature: u32) -> bool { return !uses(feature); }\n")
    binding = 2
    for attribute in kind.attributes
        if !is_shared_array(kind, attribute, with)
            ## Circles and plain shapes have one value for it.
            (is_shared_array(kind, attribute, Features(0)) || with & SOLID != 0 && key(attribute) == name"triangles") && read_attribute!(bytes, attribute, ONE_VALUE, 0)
            continue
        end
        bit = UInt64(1) << (FIRST_ARRAY_BIT + binding - 2)
        if with & bit == 0
            read_attribute!(bytes, attribute, ONE_VALUE, binding)
        else
            read_attribute!(bytes, attribute, shared_source(attribute, without & VALUES == 0), binding, without & bit == 0 ? 0 : 1 << (binding - 2), with & without & VALUES != 0)
        end
        binding += 1
    end
    with & LISTED != 0 && text!(bytes, t"@group(0) @binding(", binding, t") var<storage, read> list: array<u32>;\n")
    with & PICTURE != 0 && text!(bytes, PICTURE_SIZE)
    text!(bytes, COMMON, with, without)
    text!(bytes, kind.shader, with, without)
    return nothing
end
# A picture has no single color, so its size is there instead.
const PICTURE_SIZE = t"fn picture_size() -> vec2u { return vec2u(plot.color.xy); }\n"
function plot_text!(bytes::List{UInt8}, kind::At{<:Kind})
    text!(bytes, t"struct Plot {\n")
    for attribute in kind.attributes
        text!(bytes, t"@align(16) ", NAMES[attribute.name].text, t": ", VectorType(attribute.width), t",\n")
    end
    text!(bytes, t"}\n@group(0) @binding(1) var<uniform> plot: Plot;\n")
    return nothing
end

"""
Write the text of the shader for a plot of `kind` with these `sources` and `features`. The arrays follow the two uniforms
in the order of the attributes, but a computation has only those that say where the pieces are. After them come the buffers that the
core makes: see `added_buffers`, and the numbers of the `painter`, whose text follows. `covers` says that the colors of the plot replace what is behind them.
"""
function shader_text!(bytes::List{UInt8}, kind::At{<:Kind}, body::Constants{UInt8}, sources::List{Source}, features::Features, covers::Bool, painter::List{UInt8})
    covers ? text!(bytes, t"const COVERS = true;\n") : text!(bytes, t"const COVERS = false;\n")
    plot_text!(bytes, kind)
    text!(bytes, t"fn uses(feature: u32) -> bool { return true; }\nfn lacks(feature: u32) -> bool { return true; }\n")
    binding = 2
    cull = is_cull_blocks(features) || is_dense_gate(features)
    for i in 1:length(kind.attributes)
        read = is_read(kind.attributes[i], features)
        read || cull || continue
        source = read ? sources[i] : ONE_VALUE
        read_attribute!(bytes, kind.attributes[i], source, binding)
        is_many(source) && (binding += 1)
    end
    for added in added_buffers(features)
        added.access == NO_ACCESS && continue
        text!(bytes, t"@group(0) @binding(", binding, t") var<storage, read")
        added.access == WRITES_BUFFER && text!(bytes, t"_write")
        text!(bytes, t"> ")
        name!(bytes, added.name, features)
        text!(bytes, t";\n")
        binding += 1
    end
    if features & PAINTED != 0
        text!(bytes, t"@group(0) @binding(", binding, t") var<uniform> ")
        add_bytes!(bytes, place_of(painter, 1), length(painter))
        binding += 1
    end
    if features & FROM_TEXTURE != 0
        text!(bytes, t"@group(0) @binding(", binding, t") var values: texture_3d<f32>;\n@group(0) @binding(", binding + 1, t") var mixer: sampler;\n")
    end
    features & PICTURE != 0 && text!(bytes, PICTURE_SIZE)
    text!(bytes, COMMON, features)
    text!(bytes, body, features)
    features & TESTS != 0 && text!(bytes, features & MEASURES != 0 ? DISTANCES : features & SORTS != 0 ? SORTED : HIDDEN, features)
    return nothing
end

const COMPUTES = FIRST | SECOND | THIRD | TESTS | BLOCKS | CHOOSES | LIMITS
is_dense_gate(features::Features) = (features & (TESTS | BLOCKS | DROPS | FIRST | UNDER)) == (TESTS | BLOCKS | DROPS | FIRST | UNDER)
is_cull_blocks(features::Features) = (features & (TESTS | BLOCKS | DROPS | FIRST)) == (TESTS | BLOCKS | DROPS | FIRST) && (features & UNDER) == 0
is_dense_finds(features::Features) = (features & (TESTS | BLOCKS | FINDS | FIRST)) == (TESTS | BLOCKS | FINDS | FIRST)
is_dense_tests(features::Features) = (features & (TESTS | BLOCKS | THINNED | FIRST)) == (TESTS | BLOCKS | THINNED | FIRST) && (features & (FINDS | DROPS)) == 0
is_thinning(features::Features) = (features & (BLOCKS | CHOOSES)) != 0 && (features & TESTS) == 0
has_dispatch_buf(features::Features) = (features & (TESTS | BLOCKS | LISTED)) == (TESTS | BLOCKS | LISTED) && (features & (THINNED | DROPS)) == 0 && ((features & FIRST) == 0 || (features & SORTS) != 0)
# The parts of a shader that read an attribute, for a plot with these features. A shape that is drawn as plain triangles,
# a circle and a sphere have their color from their corners.
function stages_of(attribute::At{Attribute}, features::Features)
    features & COMPUTES != 0 && return UInt8(COMPUTING)
    if features & (SOLID | ROUND | BALL) != 0
        key(attribute) == name"color" && return UInt8(VERTEX)
        ## A line has several colors between its corners.
        key(attribute) == name"colormap" && return UInt8(VERTEX | FRAGMENT)
    end
    ## The triangles that are drawn in an order come from a list, so their shader looks up their corners.
    key(attribute) == name"faces" && return UInt8(VERTEX)
    return attribute.stages & UInt8(VERTEX | FRAGMENT)
end
function is_read(attribute::At{Attribute}, features::Features)
    is_dense_gate(features) && return false
    features & LIMITS != 0 && return key(attribute) in (name"position", name"faces")
    is_thinning(features) && return key(attribute) in (name"position", name"color") || (features & VALUES != 0 && key(attribute) == name"colormap")
    is_cull_blocks(features) && return key(attribute) == name"position"
    is_dense_finds(features) && return key(attribute) in (name"position", name"color", name"width") || (features & VALUES != 0 && key(attribute) == name"colormap")
    is_dense_tests(features) && return key(attribute) in (name"position", name"width")
    ## A marker is left out only if all in its place have the same color. One without a color leaves its pixels to others.
    features & (FINDS | DOTS) != 0 && key(attribute) in (name"color", name"colormap") && return true
    features & ORDERED != 0 && key(attribute) == name"faces" && return attribute.stages != 0
    ## A sphere needs no triangles.
    features & BALL != 0 && key(attribute) in (name"corner", name"normal") && return false
    features & FROM_TEXTURE != 0 && key(attribute) == name"color" && return false
    ## Only light needs to know where a triangle faces.
    features & LIT == 0 && key(attribute) == name"normal" && return false
    ## A plain shape needs its triangles in place of its outline.
    features & SOLID != 0 && key(attribute) in (name"outline", name"outlines") && return false
    features & SOLID == 0 && key(attribute) == name"triangles" && return false
    return attribute.stages & (features & COMPUTES != 0 ? COMPUTING : VERTEX | FRAGMENT) != 0
end

# The buffers that the core makes for a plot, and what a shader does with them: `stages` are the parts of a shader for drawing that read
# it. `NO_ACCESS` stands for one that the shader lacks.
@enum BufferName::UInt8 LENGTHS_BUFFER LIST_BUFFER WAVE1_BUFFER FARTHEST_BUFFER BITS_BUFFER BLOCKS_BUFFER PIXELS_BUFFER LIMITS_BUFFER DISTANCES_BUFFER DRAWS_BUFFER DISPATCH_BUFFER HIZ_BUFFER NEAR_BUFFER
struct AddedBuffer
    name::BufferName
    access::Access
    stages::UInt8
end
function added_buffers(features::Features)
    reads(name, mask, stages) = AddedBuffer(name, features & mask != 0 ? READS_BUFFER : NO_ACCESS, UInt8(stages))
    writes(name, mask) = AddedBuffer(name, features & mask != 0 ? WRITES_BUFFER : NO_ACCESS, UInt8(COMPUTING))
    cull = is_cull_blocks(features)
    gate = is_dense_gate(features)
    d_finds = is_dense_finds(features)
    d_tests = is_dense_tests(features)
    ## `FINDS`, `SORTS`, `DROPS` and `MEASURES` need where the pieces are, as `TESTS` do, but other buffers.
    tests = !cull && !gate && features & (FINDS | SORTS | MEASURES) == 0 ? TESTS : Features(0)
    lengths = features & (TESTS | BLOCKS | CHOOSES | SORTS | DOTS | LIMITS) == 0 ? FIRST | SECOND | THIRD : Features(0)
    list_read = features & COMPUTES == 0 ? LISTED | THINNED | ORDERED : d_finds || d_tests ? THINNED : Features(0)
    wave1_read = features & COMPUTES == 0 && (features & (THINNED | LISTED)) == (THINNED | LISTED) ? LISTED : Features(0)
    boxes = gate || (features & SORTS != 0) ? AddedBuffer(BLOCKS_BUFFER, NO_ACCESS, UInt8(COMPUTING)) :
        features & (LIMITS | DROPS | FINDS) != 0 || d_tests ? reads(BLOCKS_BUFFER, BLOCKS, COMPUTING) : writes(BLOCKS_BUFFER, BLOCKS)
    cull_bit = cull ? BLOCKS : Features(0)
    draws_access = cull || gate ? WRITES_BUFFER : d_finds || d_tests ? READS_BUFFER : NO_ACCESS
    dispatch_access = cull || gate ? WRITES_BUFFER : has_dispatch_buf(features) ? READS_BUFFER : NO_ACCESS
    farthest_read = cull || gate ? AddedBuffer(FARTHEST_BUFFER, READS_BUFFER, UInt8(COMPUTING)) : reads(FARTHEST_BUFFER, tests, COMPUTING)
    return (
        features & COMPUTES != 0 ? writes(PIXELS_BUFFER, DOTS) : reads(PIXELS_BUFFER, DOTS, VERTEX | FRAGMENT),
        reads(LENGTHS_BUFFER, DASHES, VERTEX), writes(LENGTHS_BUFFER, lengths), reads(LIST_BUFFER, list_read, features & COMPUTES != 0 ? COMPUTING : VERTEX),
        reads(WAVE1_BUFFER, wave1_read, VERTEX),
        farthest_read, writes(FARTHEST_BUFFER, FINDS), boxes, reads(BLOCKS_BUFFER, CHOOSES, COMPUTING),
        writes(BITS_BUFFER, (features & DROPS == 0 ? tests : Features(0)) | CHOOSES | SORTS | SOME_LARGE), writes(LIST_BUFFER, SORTS | DROPS | MEASURES), writes(LIMITS_BUFFER, LIMITS), writes(DISTANCES_BUFFER, MEASURES),
        AddedBuffer(DRAWS_BUFFER, draws_access, UInt8(COMPUTING)), AddedBuffer(DISPATCH_BUFFER, dispatch_access, UInt8(COMPUTING)),
        writes(HIZ_BUFFER, cull_bit), writes(NEAR_BUFFER, cull && features & NEAREST != 0 ? BLOCKS : Features(0)),
    )
end
function name!(bytes::List{UInt8}, name::BufferName, features::Features)
    name == LENGTHS_BUFFER && return text!(bytes, t"lengths: array<f32>")
    name == LIST_BUFFER && features & SORTS != 0 && return text!(bytes, t"list: array<atomic<u32>>")
    name == LIST_BUFFER && return text!(bytes, t"list: array<u32>")
    name == WAVE1_BUFFER && return text!(bytes, t"wave1: array<u32>")
    name == FARTHEST_BUFFER && features & FINDS != 0 && return text!(bytes, t"farthest: array<atomic<u32>>")
    name == FARTHEST_BUFFER && return text!(bytes, t"farthest: array<f32>")
    name == PIXELS_BUFFER && features & (FIRST | THIRD) != 0 && return text!(bytes, t"pixels: array<atomic<u32>>")
    name == PIXELS_BUFFER && return text!(bytes, t"pixels: array<u32>")
    name == BITS_BUFFER && features & SOME_LARGE != 0 && return text!(bytes, t"bits: array<atomic<u32>>")
    name == BITS_BUFFER && return text!(bytes, t"bits: array<u32>")
    name == DISTANCES_BUFFER && return text!(bytes, t"distances: array<atomic<u32>>")
    name == LIMITS_BUFFER && return text!(bytes, t"limits: array<atomic<u32>>")
    name == DRAWS_BUFFER && return text!(bytes, t"draws_buf: array<u32>")
    name == DISPATCH_BUFFER && return text!(bytes, t"dispatch_buf: array<u32>")
    name == HIZ_BUFFER && return text!(bytes, t"hiz_buf: array<u32>")
    name == NEAR_BUFFER && return text!(bytes, t"near_buf: array<u32>")
    return text!(bytes, t"blocks: array<Block>")
end

# Write the function that reads an attribute. If only some plots with the shader have it as an array, `bit` is its bit in `plot.has.y`. If only some give their
# colors as values, `mixes_values` is true.
function read_attribute!(bytes::List{UInt8}, attribute::At{Attribute}, source::Source, binding::Int, bit::Int = 0, mixes_values::Bool = false)
    name, type = NAMES[attribute.name].text, VectorType(attribute.width)
    if !is_many(source)
        text!(bytes, t"fn ", name, t"_at(i: u32) -> ", type, t" { return plot.", name, t"; }\n")
        key(attribute) == name"width" && text!(bytes, t"const EACH_WIDTH = false;\n")
        key(attribute) == name"color" && text!(bytes, t"const EACH_COLOR = false;\n")
        key(attribute) == name"color" && text!(bytes, t"fn given_color(own: vec4f) -> vec4f { return plot.color; }\n")
        key(attribute) == name"position" && text!(bytes, t"fn position_count() -> u32 { return 1; }\n")
        return nothing
    end
    key(attribute) == name"width" && text!(bytes, t"const EACH_WIDTH = true;\n")
    key(attribute) == name"color" && text!(bytes, t"const EACH_COLOR = true;\n")
    ## The color of a pixel. If the plot has one color, a pixel needs none from its corners, which would take time.
    key(attribute) == name"color" && text!(bytes, t"fn given_color(own: vec4f) -> vec4f { return own; }\n")
    text!(bytes, t"@group(0) @binding(", binding, t") var<storage, read> ", name, t": array<")
    source.element == DECIMAL ? text!(bytes, t"f32") : text!(bytes, t"u32")
    text!(bytes, t">;\n")
    if key(attribute) == name"position"
        ## The number of coordinates is in the place of the single value, so that plots in 2D and 3D have the same shader.
        text!(bytes, t"fn position_count() -> u32 { return select(arrayLength(&position) / 2, arrayLength(&position) / 3, plot.position.x > 2); }\n")
        text!(bytes, t"fn position_at(i: u32) -> vec3f { let first = select(2 * i, 3 * i, plot.position.x > 2); return vec3f(")
        for k in 0:2
            k == 2 && text!(bytes, t"select(0, ")
            source.element == WHOLE && text!(bytes, t"f32")
            text!(bytes, t"(position[first + ", k, t"]), ")
        end
        text!(bytes, t"plot.position.x > 2)); }\n")
        return nothing
    end
    width = source.element == BYTES ? 1 : source.width
    text!(bytes, t"fn ", name, t"_count() -> u32 { ")
    bit == 0 || text!(bytes, t"if ((u32(plot.has.y) & ", bit, t") == 0) { return 0; } ")
    text!(bytes, t"return arrayLength(&", name, t") / ", width, t"u; }\n")
    text!(bytes, t"fn ", name, t"_at(i: u32) -> ", type, t" { ")
    bit == 0 || text!(bytes, t"if ((u32(plot.has.y) & ", bit, t") == 0) { return plot.", name, t"; } ")
    mixes_values && key(attribute) == name"color" && text!(bytes, t"if ((u32(plot.has.x) & ", VALUES % Int, t") != 0) { return vec4f(bitcast<f32>(color[i]), 0, 0, 1); } ")
    text!(bytes, t"return ")
    if source.element == BYTES
        text!(bytes, t"unpack4x8unorm(", name, t"[i]); }\n")
        return nothing
    end
    attribute.width == 1 || text!(bytes, type, t"(")
    for k in 1:attribute.width
        k == 1 || text!(bytes, t", ")
        if k > width
            text!(bytes, k == 4 ? 1 : 0)
        else
            source.element == WHOLE && text!(bytes, t"f32")
            text!(bytes, t"(", name, t"[", width, t" * i + ", k - 1, t"])")
        end
    end
    attribute.width == 1 || text!(bytes, t")")
    text!(bytes, t"; }\n")
    return nothing
end
