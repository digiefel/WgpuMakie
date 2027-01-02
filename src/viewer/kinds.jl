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
    default::Small{UInt8}
end
const ALL_DEFAULTS = NTuple{4, Float32}[]
place_of_default(value::NTuple{4, Float32}) = @something findfirst(==(value), ALL_DEFAULTS) length(push!(ALL_DEFAULTS, value))
Attribute(name::String, width, value::Tuple, stages = 0x0) =
    Attribute(place_of_name(name), startswith(name, "next_") ? place_of_name(name[6:end]) : 0, width, UInt8(stages), 0, name in STEPS,
        place_of_default(ntuple(i -> i <= length(value) ? Float32(value[i]) : 0.0f0, 4)))
Attribute(name::String, width, value::Real, stages = 0x0) = Attribute(name, width, (value,), stages)

# The names of the attributes, each one once: many kinds have the same.
const ALL_NAMES = String[]
place_of_name(name) = @something findfirst(==(name), ALL_NAMES) length(push!(ALL_NAMES, name))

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
    key::UInt32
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
        push!(all, Attribute(a.name, a.next_of, a.width, a.stages, row, a.steps, a.default))
        row += rows(a.width.value)
    end
    roles = Roles((something(findfirst(attribute -> ALL_NAMES[attribute.name.value] == string(role), all), 0) for role in fieldnames(Roles))...)
    return Kind(name_of(name), pieces, all, Small{UInt8}(row), shader, roles, shares)
end
pack!(table::Vector{UInt8}, kind::Kind, shader) =
    Kind(kind.key, kind.pieces, pack!(table, kind.attributes), kind.rows, shader, kind.roles, kind.shares)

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
], marked_text("shapes.wgsl"), VALUES | PICTURE | HARD | CURVES | RIM | LISTED)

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
], marked_text("triangles.wgsl"), CUT | VALUES | PICTURE | LIT | WORLD)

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
], marked_text("meshes.wgsl"), CUT | VALUES | PICTURE | LIT | WORLD | LISTED)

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
], marked_text("volume.wgsl"))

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
], marked_text("voxels.wgsl"))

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
], marked_text("melting.wgsl"))

const ALL_KINDS = [LINES, SHAPES, TRIANGLES_BETWEEN, MESHES, VOLUMES, VOXELS, MELTING]
# The shaders and parts of shaders that belong to no kind.
const SHARED_SHADER_NAMES = ("common", "curves", "lights", "boxes", "lengths", "mix", "together", "farthest", "hidden", "lists", "thinning", "sorted", "pixels", "filling", "limits", "newest", "distances", "order", "smooth", "again", "groups")
const SHARED_SHADERS = map(marked_text, ["$name.wgsl" for name in SHARED_SHADER_NAMES])
const ALL_BUFFERS = ["lengths", "list", "wave1", "farthest", "bits", "blocks", "pixels", "limits", "distances", "draws_buf", "schedule", "hiz_buf"]
const FIXED_NAMES = merge(
    copy(FIXED_SHADER_NAMES),
    Dict(name => "A$i" for (i, name) in enumerate(ALL_NAMES)),
    Dict("$(name)_at" => "B$i" for (i, name) in enumerate(ALL_NAMES)),
    Dict("$(name)_count" => "C$i" for (i, name) in enumerate(ALL_NAMES)),
    Dict(name => "D$(i - 1)" for (i, name) in enumerate(ALL_BUFFERS)),
)
const ALL_SHADER_NAMES = [SHARED_SHADER_NAMES..., "lines", "shapes", "triangles", "meshes", "volume", "voxels", "melting"]
const ALL_SHADER_TEXTS = [SHARED_SHADERS; [kind.shader for kind in ALL_KINDS]]
const SHARED_DECLARATION_INDICES = [findfirst(==(name), ALL_SHADER_NAMES)::Int for name in ("common", "lights", "boxes", "curves", "hidden", "distances", "sorted", "groups")]
const SHORTENED_SHADERS = shorten_shaders(ALL_SHADER_TEXTS, FIXED_NAMES, SHARED_DECLARATION_INDICES)
const ENCODED_SHADERS, RAW_BPE_PAIRS = bpe_encode(map(as_bytes, SHORTENED_SHADERS), 30)

const TABLE = UInt8[]
# Keep BPE dictionary outside every shader range so `keep_parts!` never clears it.
const BPE_PAIRS = pack!(TABLE, RAW_BPE_PAIRS)
# Pack shaders grouped by locality so related shaders share DEFLATE's 32 kB window.
const SHADER_PACK_ORDER = ("common", "lights", "boxes", "curves", "lines", "shapes", "melting", "meshes", "triangles", "volume", "voxels",
    "hidden", "thinning", "lists", "sorted", "farthest", "newest", "pixels", "order", "distances", "limits", "smooth", "mix", "together", "lengths", "filling", "again", "groups")
const PACKED_SHADERS = Dict(name => pack!(TABLE, ENCODED_SHADERS[findfirst(==(name), ALL_SHADER_NAMES)::Int]) for name in SHADER_PACK_ORDER)
# The build reads the kinds from here, because in a build for browsers an address has too few bits for the memory of the build itself.
# Preserve `ALL_KINDS` order so `plot.kind` and `MELTING_KIND` stay identical.
const KIND_SHADER_NAMES = ("lines", "shapes", "triangles", "meshes", "volume", "voxels", "melting")
const PACKED_KINDS = [pack!(TABLE, kind, PACKED_SHADERS[name]) for (kind, name) in zip(ALL_KINDS, KIND_SHADER_NAMES)]
const KINDS = pack!(TABLE, PACKED_KINDS)
const DEFAULTS = pack!(TABLE, ALL_DEFAULTS)
const NAME_KEYS = pack!(TABLE, UInt32[name_of(name) for name in ALL_NAMES])
@inline key(attribute::At{Attribute}) = NAME_KEYS[attribute.name]
macro attr_str(name)
    i = findfirst(==(name), ALL_NAMES)
    i === nothing && error("Unknown attribute: $name")
    return i
end
const MELTING_KIND = length(KINDS)
const COMMON, CURVES_SHADER, LIGHTS_SHADER, BOXES_SHADER, LENGTHS, MIX, TOGETHER, FARTHEST, HIDDEN, LISTS, THINNING, SORTED, PIXELS_SHADER, FILLING, FINDS_LIMITS, NEWEST, DISTANCES, ORDER, SMOOTH, AGAIN, GROUPED =
    [PACKED_SHADERS[name] for name in SHARED_SHADER_NAMES]

every_plot_at(name::String) = 4 * sum(rows(a.width.value) for a in EVERY_PLOT[1:(findfirst(a -> ALL_NAMES[a.name.value] == name, EVERY_PLOT)::Int - 1)]; init = 0)
const LOWCLIP_AT = every_plot_at("lowclip")
const HIGHCLIP_AT = every_plot_at("highclip")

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
## Coverage packs the array mask above the drawing features. Compute-only features above SHARP do not use Coverage.
const FIRST_ARRAY_BIT = trailing_zeros(SHARP) + 1
# Whether the attribute can be an array in a shader for several plots with these features. The first such attribute of the kind has the lowest bit. A shader for
# circles alone lacks what they don't have, and so does one for plain shapes.
is_shared_array(kind::At{<:Kind}, attribute::At{Attribute}, features::Features) = attribute.stages & UInt8(VERTEX | FRAGMENT) != 0 && attribute.name != attr"triangles" &&
    (kind.shares & CUT != 0 || attribute.name != attr"clip_planes") &&
    !(features & ROUND != 0 && attribute.name == attr"rotation") &&
    !(features & (ROUND | SOLID) != 0 && attribute.name in (attr"outline", attr"outlines", attr"region", attr"strokecolor"))
# The type of its values there. All plots with the shader have the same one. A color is one of 4 bytes, or a value for the colormap.
function shared_source(attribute::At{Attribute}, gives_values::Bool)
    attribute.name == attr"color" && gives_values && return Source(DECIMAL, 1)
    attribute.name in (attr"color", attr"colormap", attr"strokecolor") && return Source(BYTES, 4)
    attribute.name == attr"outline" && return Source(WHOLE, 1)
    return Source(DECIMAL, attribute.width)
end

"""
Write the text of a shader for several plots of `kind`. Some of them have the features and arrays `with`, and some lack those in `without`. All arrays that
the kind can have are bound, and the list of pieces, so that each such shader can take the place of another one.
"""
function shared_text!(bytes::List{UInt8}, kind::At{<:Kind}, with::UInt64, without::UInt64, covers::Bool)
    text!(bytes, t"const S=")
    covers ? text!(bytes, t"true;") : text!(bytes, t"false;")
    plot_text!(bytes, kind)
    text!(bytes, SHARED_USES)
    binding = 2
    for attribute in kind.attributes
        if !is_shared_array(kind, attribute, with)
            ## Circles and plain shapes have one value for it.
            (is_shared_array(kind, attribute, Features(0)) || with & SOLID != 0 && attribute.name == attr"triangles") && read_attribute!(bytes, attribute, ONE_VALUE, 0)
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
    with & LISTED != 0 && text!(bytes, t"@group(0)@binding(", binding, t")var<storage,read>D1:array<u32>;")
    with & PICTURE != 0 && text!(bytes, PICTURE_SIZE)
    text!(bytes, COMMON, with, without)
    with & CURVES != 0 && text!(bytes, CURVES_SHADER, with, without)
    with & LIT != 0 && text!(bytes, LIGHTS_SHADER, with, without)
    text!(bytes, kind.shader, with, without)
    return nothing
end
# A picture has no single color, so its size is there instead.
const PICTURE_SIZE = Letters("fn W()->vec2u{return vec2u(P.A$(findfirst(==("color"), ALL_NAMES)).xy);}")
const SHARED_USES = Letters("fn X(f:u32)->bool{return(u32(P.A$(findfirst(==("has"), ALL_NAMES)).x)&f)!=0;}fn Y(f:u32)->bool{return!X(f);}")
function plot_text!(bytes::List{UInt8}, kind::At{<:Kind})
    text!(bytes, t"struct Q{")
    for attribute in kind.attributes
        text!(bytes, t"@align(16) A", attribute.name, t":", VectorType(attribute.width), t",")
    end
    text!(bytes, t"}@group(0)@binding(1)var<uniform>P:Q;")
    return nothing
end

"""
Write the text of the shader for a plot of `kind` with these `sources` and `features`. The arrays follow the two uniforms
in the order of the attributes, but a computation has only those that say where the pieces are. After them come the buffers that the
core makes: see `added_buffers`, and the numbers of the `painter`, whose text follows. `covers` says that the colors of the plot replace what is behind them.
"""
function shader_text!(bytes::List{UInt8}, kind::At{<:Kind}, body::Constants{UInt8}, sources::List{Source}, features::Features, covers::Bool, painter::List{UInt8})
    text!(bytes, t"const S=")
    covers ? text!(bytes, t"true;") : text!(bytes, t"false;")
    plot_text!(bytes, kind)
    text!(bytes, t"fn X(f:u32)->bool{return true;}fn Y(f:u32)->bool{return true;}")
    binding = 2
    gate = is_dense_gate(features)
    for i in 1:length(kind.attributes)
        read = is_read(kind.attributes[i], features)
        read || gate || continue
        source = read ? sources[i] : ONE_VALUE
        read_attribute!(bytes, kind.attributes[i], source, binding)
        is_many(source) && (binding += 1)
    end
    for i in 1:ADDED_BUFFER_COUNT
        added = added_buffer(features, i)
        added.access == NO_ACCESS && continue
        text!(bytes, t"@group(0)@binding(", binding, t")var<storage,read")
        added.access == WRITES_BUFFER && text!(bytes, t"_write")
        text!(bytes, t">")
        name!(bytes, added.name, features)
        text!(bytes, t";")
        binding += 1
    end
    if features & PAINTED != 0
        text!(bytes, t"@group(0)@binding(", binding, t")var<uniform>")
        add_bytes!(bytes, place_of(painter, 1), length(painter))
        binding += 1
    end
    if features & FROM_TEXTURE != 0
        text!(bytes, t"@group(0)@binding(", binding, t")var Z:texture_3d<f32>;@group(0)@binding(", binding + 1, t")var M:sampler;")
    end
    features & PICTURE != 0 && text!(bytes, PICTURE_SIZE)
    text!(bytes, COMMON, features)
    if reinterpret(UInt64, body) == reinterpret(UInt64, kind.shader)
        features & CURVES != 0 && text!(bytes, CURVES_SHADER, features)
        features & LIT != 0 && text!(bytes, LIGHTS_SHADER, features)
        kind.pieces == ONE_BOX && text!(bytes, BOXES_SHADER, features)
    end
    features & SORTS == 0 && text!(bytes, body, features)
    features & TESTS != 0 && text!(bytes, features & MEASURES != 0 ? DISTANCES : features & SORTS != 0 ? SORTED : features & GROUPS != 0 ? GROUPED : HIDDEN, features)
    return nothing
end

const COMPUTES = FIRST | SECOND | THIRD | TESTS | BLOCKS | CHOOSES | LIMITS
is_dense_gate(features::Features) = (features & (TESTS | DROPS | FIRST)) == (TESTS | DROPS | FIRST)
is_dense_tests(features::Features) = (features & (TESTS | BLOCKS | THINNED | FIRST)) == (TESTS | BLOCKS | THINNED | FIRST) && (features & (FINDS | DROPS)) == 0
# The parts of a shader that read an attribute, for a plot with these features. A shape that is drawn as plain triangles,
# a circle and a sphere have their color from their corners.
function stages_of(attribute::At{Attribute}, features::Features)
    features & COMPUTES != 0 && return UInt8(COMPUTING)
    if features & (SOLID | ROUND | BALL) != 0
        attribute.name == attr"color" && return UInt8(VERTEX)
        ## A line has several colors between its corners.
        attribute.name == attr"colormap" && return UInt8(VERTEX | FRAGMENT)
    end
    ## The triangles that are drawn in an order come from a list, so their shader looks up their corners.
    attribute.name == attr"faces" && return UInt8(VERTEX)
    return attribute.stages & UInt8(VERTEX | FRAGMENT)
end
function is_read(attribute::At{Attribute}, features::Features)
    is_dense_gate(features) && return false
    features & SORTS != 0 && return attribute.name == attr"position"
    features & LIMITS != 0 && return attribute.name in (attr"position", attr"faces")
    features & BLOCKS != 0 && features & TESTS == 0 && return attribute.name == attr"position"
    features & CHOOSES != 0 && return attribute.name in (attr"position", attr"color") || (features & VALUES != 0 && attribute.name == attr"colormap")
    is_dense_tests(features) && return attribute.name in (attr"position", attr"width")
    ## A marker is left out only if all in its place have the same color. One without a color leaves its pixels to others.
    features & (FINDS | DOTS) != 0 && attribute.name in (attr"color", attr"colormap") && return true
    features & ORDERED != 0 && attribute.name == attr"faces" && return attribute.stages != 0
    ## A sphere needs no triangles.
    features & BALL != 0 && attribute.name in (attr"corner", attr"normal") && return false
    features & FROM_TEXTURE != 0 && attribute.name == attr"color" && return false
    ## Only light needs to know where a triangle faces.
    features & LIT == 0 && attribute.name == attr"normal" && return false
    ## A plain shape needs its triangles in place of its outline.
    features & SOLID != 0 && attribute.name in (attr"outline", attr"outlines") && return false
    features & SOLID == 0 && attribute.name == attr"triangles" && return false
    return attribute.stages & (features & COMPUTES != 0 ? COMPUTING : VERTEX | FRAGMENT) != 0
end

# The buffers that the core makes for a plot, and what a shader does with them: `stages` are the parts of a shader for drawing that read
# it. `NO_ACCESS` stands for one that the shader lacks.
@enum BufferName::UInt8 LENGTHS_BUFFER LIST_BUFFER WAVE1_BUFFER FARTHEST_BUFFER BITS_BUFFER BLOCKS_BUFFER PIXELS_BUFFER LIMITS_BUFFER DISTANCES_BUFFER DRAWS_BUFFER SCHEDULE_BUFFER HIZ_BUFFER
struct AddedBuffer
    name::BufferName
    access::Access
    stages::UInt8
end
const ADDED_BUFFER_COUNT = 12
@noinline function added_buffer(features::Features, i::Int)::AddedBuffer
    reads(name, mask, stages) = AddedBuffer(name, features & mask != 0 ? READS_BUFFER : NO_ACCESS, UInt8(stages))
    writes(name, mask) = AddedBuffer(name, features & mask != 0 ? WRITES_BUFFER : NO_ACCESS, UInt8(COMPUTING))
    gate = is_dense_gate(features)
    d_tests = is_dense_tests(features)
    tests = !gate && features & (FINDS | SORTS | MEASURES) == 0 ? TESTS : Features(0)
    i == 1 && return features & COMPUTES != 0 ? writes(PIXELS_BUFFER, DOTS) : reads(PIXELS_BUFFER, DOTS, VERTEX | FRAGMENT)
    i == 2 && return features & COMPUTES != 0 ? writes(LENGTHS_BUFFER, features & (TESTS | BLOCKS | CHOOSES | SORTS | DOTS | LIMITS) == 0 ? FIRST | SECOND | THIRD : Features(0)) : reads(LENGTHS_BUFFER, DASHES, VERTEX)
    i == 3 && return features & (SORTS | DROPS | MEASURES) != 0 && !gate || features & (GROUPS | TESTS) == GROUPS | TESTS ? AddedBuffer(LIST_BUFFER, WRITES_BUFFER, UInt8(COMPUTING)) : reads(LIST_BUFFER, features & COMPUTES == 0 ? LISTED | THINNED | ORDERED : d_tests ? THINNED : Features(0), features & COMPUTES != 0 ? COMPUTING : VERTEX)
    i == 4 && return reads(WAVE1_BUFFER, features & COMPUTES == 0 && (features & (THINNED | LISTED)) == (THINNED | LISTED) ? LISTED : Features(0), VERTEX)
    i == 5 && return features & FINDS != 0 ? AddedBuffer(FARTHEST_BUFFER, WRITES_BUFFER, UInt8(COMPUTING)) : gate ? AddedBuffer(FARTHEST_BUFFER, READS_BUFFER, UInt8(COMPUTING)) : reads(FARTHEST_BUFFER, tests, COMPUTING)
    i == 6 && return gate || (features & SORTS != 0) ? AddedBuffer(BLOCKS_BUFFER, NO_ACCESS, UInt8(COMPUTING)) :
        features & (LIMITS | DROPS | FINDS | CHOOSES) != 0 || d_tests || features & SCHEDULE_RANGE != 0 ? reads(BLOCKS_BUFFER, BLOCKS | CHOOSES, COMPUTING) : writes(BLOCKS_BUFFER, BLOCKS)
    i == 7 && return writes(BITS_BUFFER, (features & (SCHEDULE_RANGE | DROPS) == 0 ? tests : Features(0)) | CHOOSES | SORTS | SOME_LARGE)
    i == 8 && return writes(LIMITS_BUFFER, LIMITS)
    i == 9 && return writes(DISTANCES_BUFFER, MEASURES)
    i == 10 && return AddedBuffer(DRAWS_BUFFER, gate || features & SORTS != 0 || features & GROUPS != 0 && features & TESTS != 0 ? WRITES_BUFFER : d_tests ? READS_BUFFER : NO_ACCESS, UInt8(COMPUTING))
    i == 11 && return features & SCHEDULE_RANGE != 0 ? writes(SCHEDULE_BUFFER, SCHEDULE_RANGE) : reads(SCHEDULE_BUFFER, SCHEDULE, COMPUTING)
    return writes(HIZ_BUFFER, SCHEDULE_RANGE)
end
@noinline function name!(bytes::List{UInt8}, name::BufferName, features::Features)
    text!(bytes, t"D", Int(name))
    if name == LENGTHS_BUFFER || (name == FARTHEST_BUFFER && features & FINDS == 0)
        return text!(bytes, t":array<f32>")
    elseif name == BLOCKS_BUFFER
        return text!(bytes, t":array<R>")
    elseif name in (LIMITS_BUFFER, DISTANCES_BUFFER, HIZ_BUFFER) ||
           (name == LIST_BUFFER && (features & SORTS != 0 || features & (GROUPS | TESTS) == GROUPS | TESTS)) ||
           (name == BITS_BUFFER && features & GROUPS != 0) ||
           (name == FARTHEST_BUFFER && features & FINDS != 0) ||
           (name == PIXELS_BUFFER && features & (FIRST | THIRD) != 0) ||
           (name == BITS_BUFFER && features & SOME_LARGE != 0)
        return text!(bytes, t":array<atomic<u32>>")
    end
    return text!(bytes, t":array<u32>")
end

# Write the function that reads an attribute. If only some plots with the shader have it as an array, `bit` is its bit in `P.A<has>.y`. If only some give their
# colors as values, `mixes_values` is true.
function read_attribute!(bytes::List{UInt8}, attribute::At{Attribute}, source::Source, binding::Int, bit::Int = 0, mixes_values::Bool = false)
    id, type = attribute.name, VectorType(attribute.width)
    if !is_many(source)
        text!(bytes, t"fn B", id, t"(i:u32)->", type, t"{return P.A", id, t";}")
        id == attr"width" && text!(bytes, t"const T=", t"false;")
        id == attr"color" && text!(bytes, t"const U=", t"false;")
        id == attr"color" && text!(bytes, t"fn V(o:vec4f)->vec4f{return ", t"P.A", id, t";}")
        id == attr"position" && text!(bytes, t"fn C", id, t"()->u32{return 1;}")
        return nothing
    end
    id == attr"width" && text!(bytes, t"const T=", t"true;")
    id == attr"color" && text!(bytes, t"const U=", t"true;")
    ## The color of a pixel. If the plot has one color, a pixel needs none from its corners, which would take time.
    id == attr"color" && text!(bytes, t"fn V(o:vec4f)->vec4f{return ", t"o;}")
    text!(bytes, t"@group(0)@binding(", binding, t")var<storage,read>A", id, t":array<")
    source.element == DECIMAL ? text!(bytes, t"f32") : text!(bytes, t"u32")
    text!(bytes, t">;")
    if id == attr"position"
        ## The number of coordinates is in the place of the single value, so that plots in 2D and 3D have the same shader.
        text!(bytes, t"fn C", id, t"()->u32{return select(arrayLength(&A", id, t")/2,arrayLength(&A", id, t")/3,P.A", id, t".x>2);}")
        text!(bytes, t"fn B", id, t"(i:u32)->vec3f{let f=select(2*i,3*i,P.A", id, t".x>2);return vec3f(")
        for k in 0:2
            k == 2 && text!(bytes, t"select(0,")
            source.element == WHOLE && text!(bytes, t"f32")
            text!(bytes, t"(A", id, t"[f+", k, t"]),")
        end
        text!(bytes, t"P.A", id, t".x>2));}")
        return nothing
    end
    width = source.element == BYTES ? 1 : source.width
    text!(bytes, t"fn C", id, t"()->u32{")
    bit == 0 || text!(bytes, t"if((u32(P.A", attr"has", t".y)&", bit, t")==0){return 0;}")
    text!(bytes, t"return arrayLength(&A", id, t")/", width, t"u;}")
    text!(bytes, t"fn B", id, t"(i:u32)->", type, t"{")
    bit == 0 || text!(bytes, t"if((u32(P.A", attr"has", t".y)&", bit, t")==0){return P.A", id, t";}")
    mixes_values && id == attr"color" && text!(bytes, t"if((u32(P.A", attr"has", t".x)&", VALUES % Int, t")!=0){return vec4f(bitcast<f32>(A", id, t"[i]),0,0,1);}")
    text!(bytes, t"return ")
    if source.element == BYTES
        text!(bytes, t"unpack4x8unorm(A", id, t"[i]);}")
        return nothing
    end
    attribute.width == 1 || text!(bytes, type, t"(")
    for k in 1:attribute.width
        k == 1 || text!(bytes, t",")
        if k > width
            text!(bytes, k == 4 ? 1 : 0)
        else
            source.element == WHOLE && text!(bytes, t"f32")
            text!(bytes, t"(A", id, t"[", width, t"*i+", k - 1, t"])")
        end
    end
    attribute.width == 1 || text!(bytes, t")")
    text!(bytes, t";}")
    return nothing
end
