# The message about each plot, written from the attributes that Makie computes for it.

function _to_mat3(m::GeometryBasics.Mat{3, 3})
    return Makie.Mat3f(m)
end

function _to_mat3(m::GeometryBasics.Mat{2, 3})
    return Makie.Mat3f(m[1], m[2], 0, m[3], m[4], 0, m[5], m[6], 1)
end

function _to_mat3(m)
    return Makie.Mat3f(m)
end

function clip_planes!(batch, attr)
    count = haskey(attr, :uniform_num_clip_planes) ? Int(attr[:uniform_num_clip_planes][]) : 0
    name!(batch, "clip_planes")
    count <= 0 && return list!(batch, 0)
    planes = attr[:uniform_clip_planes][]
    count = min(count, length(planes), 8)
    list!(batch, count)
    for plane in 1:count
        list!(batch, 4)
        foreach(i -> value!(batch, part(planes[plane], i)), 1:4)
    end
    return
end

function colormap!(batch, attr)
    colors = haskey(attr, :alpha_colormap) && haskey(attr, :scaled_colorrange) ? attr[:alpha_colormap][] : nothing
    range = isnothing(colors) ? nothing : attr[:scaled_colorrange][]
    (isnothing(range) || isempty(colors)) && return field!(batch, "colormap", nothing)

    map = open!(batch, "colormap")
    name = haskey(attr, :colormap) ? attr[:colormap][] : nothing
    field!(batch, "name", name isa Symbol ? string(":", name) : name isa AbstractString ? String(name) : nothing)
    array_of!(batch, "rgba", UInt8, colors isa AbstractVector{<:Colorant} ? colors : RGBAf[rgbaf(color) for color in colors], 4)
    floats!(batch, "range", range, 2)
    for (field, attribute) in (("lowclip", :lowclip_color), ("highclip", :highclip_color), ("nan_color", :nan_color))
        color = haskey(attr, attribute) ? attr[attribute][] : nothing
        color!(batch, field, color isa Colorant ? color : RGBAf(0, 0, 0, 0))
    end
    kind = haskey(attr, :color_mapping_type) ? attr[:color_mapping_type][] : Makie.continuous
    field!(batch, "nearest", kind !== Makie.continuous)
    close!(batch, map)
    return
end

function _linecap_code(x)::UInt8
    x isa Symbol && return UInt8(x === :square ? 1 : (x === :round ? 2 : 0))
    return UInt8(Int(x))
end

function _joinstyle_code(x)::UInt8
    x isa Symbol && return UInt8(x === :bevel ? 1 : (x === :round ? 2 : 0))
    return UInt8(Int(x))
end

function _scalar_width_value(x)::Float32
    x isa Number && return Float32(x)
    x isa AbstractVector && !isempty(x) && return Float32(first(x))
    return 0.0f0
end

# The colors of a plot: one, one for each point, or a picture.
function colors!(batch, name, color; interpolate = true)
    source = open!(batch, name)
    color_source!(batch, color, interpolate)
    close!(batch, source)
    return
end
color_source!(batch, sampler::ShaderAbstractions.AbstractSampler, interpolate) = color_source!(batch, sampler.data, interpolate)
color_source!(batch, color, interpolate) = one_color!(batch, color)
color_source!(batch, colors::AbstractVector{<:Colorant}, interpolate) = colors_of_points!(batch, "per_vertex_rgba", colors, 4)
color_source!(batch, values::AbstractVector{<:Real}, interpolate) = colors_of_points!(batch, "per_vertex_scalar", values, 1)
color_source!(batch, colors::AbstractMatrix{<:Colorant}, interpolate) = picture!(batch, colors, "rgba8", UInt8, 4, interpolate)
color_source!(batch, values::AbstractMatrix{<:Real}, interpolate) = picture!(batch, values, "r32f", Float32, 1, interpolate)

function one_color!(batch, color)
    field!(batch, "kind", "uniform")
    color!(batch, "rgba", color isa Colorant ? color : try
        Makie.to_color(color)
    catch
        RGBAf(0, 0, 0, 1)
    end)
    return
end

# The colors of the plot whose computed attributes are `attr`. If its color is one number, the whole plot
# has one color, the one that the number has in the colormap.
plot_color(attr) = plot_color(attr, attr[:scaled_color][])
plot_color(attr, color) = color
plot_color(attr, color::Real) = Makie.sample_color(
    attr[:alpha_colormap][], color, attr[:scaled_colorrange][],
    attr[:lowclip_color][], attr[:highclip_color][], attr[:nan_color][], attr[:color_mapping_type][],
)

function colors_of_points!(batch, kind, values, width)
    field!(batch, "kind", kind)
    array!(batch, "data", values, width)
    return
end

function picture!(batch, values, format, T, width, interpolate)
    field!(batch, "kind", "texture_2d")
    field!(batch, "width", UInt32(size(values, 1)))
    field!(batch, "height", UInt32(size(values, 2)))
    field!(batch, "format", format)
    field!(batch, "interpolate", interpolate)
    array_of!(batch, "data", T, values, width)
    return
end

# What a tooltip shows about a point of the plot: the names of the axes, and the values of more fields.
function inspector!(batch, plot::AbstractPlot)
    (; label, xlabel, ylabel, zlabel, fields) = point_labels(plot)
    inspector = open!(batch, "inspector")
    field!(batch, "label", label)
    field!(batch, "xlabel", xlabel)
    field!(batch, "ylabel", ylabel)
    field!(batch, "zlabel", zlabel)
    name!(batch, "fields")
    list!(batch, length(fields))
    for (name, values) in fields
        list!(batch, 2)
        value!(batch, string(name))
        list!(batch, length(values))
        foreach(value -> value!(batch, string(value)), values)
    end
    close!(batch, inspector)
    return
end

# What the tooltips show about a point of `plot`: the label of the plot, the
# labels of the coordinates, and `fields`, pairs of a column's name and its values.
function point_labels(plot::AbstractPlot)
    hidden = haskey(plot, :inspectable) && plot.inspectable[] === false
    given = hidden ? nothing : inspector_label(plot)
    label = hidden ? "" : plot_label(plot, given)
    isnothing(given) && return (; label, xlabel = "x", ylabel = "y", zlabel = "z", fields = ())
    zlabel = hasproperty(given, :zlabel) ? string(given.zlabel) : "z"
    return (; label, xlabel = string(given.xlabel), ylabel = string(given.ylabel), zlabel, given.fields)
end

# The names and fields that the user gave the plot for its tooltip, or `nothing`. Makie computes the value
# of an attribute when something reads it, and keeps the type of the first value. So reading `automatic`
# from the plot would make Makie fail when the plot gets a label later, as each new plot of Grafico does.
function inspector_label(plot)
    haskey(plot.attributes, :inspector_label) || return nothing
    input = get(plot.attributes.inputs, :inspector_label, nothing)
    (isnothing(input) || Makie.to_value(input.value) === Makie.automatic) && return nothing
    label = plot.inspector_label[]
    return all(name -> hasproperty(label, name), (:fields, :xlabel, :ylabel)) ? label : nothing
end

function plot_label(plot, given)
    hasproperty(given, :label) && !isempty(string(given.label)) && return string(given.label)
    return haskey(plot, :label) ? string(something(plot.label[], "")) : string(Makie.plotkey(plot))
end

triangles(faces::Vector{GeometryBasics.GLTriangleFace}) = faces
triangles(faces) = GeometryBasics.decompose(GeometryBasics.GLTriangleFace, faces)

"""
    sync_atlas_glyphs!(screen, glyphs, fonts)

Collect SDF glyph patches that have not yet been uploaded to the Rust viewer
and return `UploadGlyphAtlas` message(s) for them.
"""
function _collect_atlas_patches!(tracker::Set{UInt32}, atlas::Makie.TextureAtlas, glyphs, fonts)
    _, new_glyphs = Makie.get_glyph_data(atlas, tracker, glyphs, fonts)
    isempty(new_glyphs) && return nothing

    # The outline of each new glyph, which the viewer draws in SVGs.
    outlines = Dict{UInt32, Vector{Any}}()
    for (i, marker) in enumerate(glyphs isa AbstractVector ? glyphs : (glyphs,))
        length(outlines) == length(new_glyphs) && break
        marker isa Union{Makie.BezierPath, UInt64, Char} || continue
        hash, tex_marker, font = Makie.get_marker_hash(atlas, marker, Makie.sv_getindex(fonts, i))
        (haskey(new_glyphs, hash) && !haskey(outlines, hash)) || continue
        outlines[hash] = _atlas_outline(atlas, tex_marker, font)
    end

    patches = Any[]
    metrics = Any[]
    for (hash, entry) in new_glyphs
        uv, sdf, w_bb, min_bb = entry
        x_range, y_range = Makie.sdf_uv_to_pixel(atlas, uv)
        x0 = UInt32(max(0, first(x_range) - 1))
        y0 = UInt32(max(0, first(y_range) - 1))
        pw = UInt32(length(x_range))
        ph = UInt32(length(y_range))
        sub = Float16.(atlas.data[x_range, y_range])
        push!(patches, Dict{String, Any}(
            "x" => x0,
            "y" => y0,
            "width" => pw,
            "height" => ph,
            "data" => pack_f16_buf(sub),
        ))
        push!(metrics, Dict{String, Any}(
            "char_code" => UInt32(hash),
            "uv_rect" => pack_vec4(uv),
            "bearing" => pack_vec2(min_bb),
            "scale" => pack_vec2(w_bb),
            "advance" => Float32(w_bb[1]),
            "outline" => get(outlines, hash, Any[]),
        ))
    end
    aw, ah = size(atlas.data)
    return Dict{String, Any}(
        "op" => "upload_glyph_atlas",
        "atlas_size" => UInt32[UInt32(aw), UInt32(ah)],
        "patches" => patches,
        "metrics" => metrics,
    )
end

# The outline of a glyph or marker in the atlas, as path segments in the texture coordinates of the
# quad that draws it: (0, 0) at its top left and (1, 1) at its bottom right. Each method places the
# outline in the quad as Makie sizes that quad.
function _atlas_outline(atlas::Makie.TextureAtlas, path::Makie.BezierPath, ::Makie.NativeFont)
    # Makie centers a path marker in its quad, as `offset_bezierpath` does.
    bb = Makie.bbox(path)
    size = Makie.bezierpath_pad_scale_factor(atlas, path) * maximum(Makie.widths(bb))
    lo = Makie.origin(bb) .+ 0.5 .* Makie.widths(bb) .- 0.5 .* size
    uv(p) = Float32[(p[1] - lo[1]) / size[1], 1 - (p[2] - lo[2]) / size[2]]
    segments = Any[]
    for c in Makie.replace_nonfreetype_commands(path).commands
        if c isa Makie.MoveTo
            push!(segments, Dict{String, Any}("kind" => "move", "to" => uv(c.p)))
        elseif c isa Makie.LineTo
            push!(segments, Dict{String, Any}("kind" => "line", "to" => uv(c.p)))
        elseif c isa Makie.CurveTo
            push!(segments, Dict{String, Any}("kind" => "cubic", "control1" => uv(c.c1), "control2" => uv(c.c2), "to" => uv(c.p)))
        end
    end
    return segments
end

function _atlas_outline(atlas::Makie.TextureAtlas, glyph::UInt64, font::Makie.NativeFont)
    # Makie pads the ink box of the glyph by `glyph_padding` pixels of the atlas, as in `text.jl`.
    ink_size, ink_lo = map(Vec2f, Makie.glyph_boundingbox(glyph, font))::Tuple{Vec2f, Vec2f}
    pad = Float32(atlas.glyph_padding / atlas.pix_per_glyph)
    lo, size = ink_lo .- pad, ink_size .+ 2pad
    uv(p) = Float32[(p[1] - lo[1]) / size[1], 1 - (p[2] - lo[2]) / size[2]]
    segments = Any[]
    for (kind, points) in _glyph_outline(font, glyph)
        names = kind === :cubic ? ("control1", "control2", "to") : kind === :quad ? ("control", "to") : ("to",)
        seg = Dict{String, Any}("kind" => string(kind))
        for (name, p) in zip(names, points)
            seg[name] = uv(p)
        end
        push!(segments, seg)
    end
    return segments
end

# The outline of a glyph as FreeType stores it, in ems with y up: a list of segments, each a kind
# (`:move`, `:line`, `:quad`, `:cubic` or `:close`) and its points.
function _glyph_outline(font::Makie.NativeFont, glyph::UInt64)
    FT = Makie.FreeTypeAbstraction.FreeType
    segments = Tuple{Symbol, Vector{Point2f}}[]
    ## Makie shows nothing for a character that the font lacks, such as a line break. The font has a box for it.
    glyph == 0 && return segments
    @lock font.lock begin
        ## CairoMakie leaves its last rotation in the font.
        FT.FT_Load_Glyph(font, glyph, FT.FT_LOAD_NO_SCALE | FT.FT_LOAD_IGNORE_TRANSFORM) == 0 || return segments
        outline = unsafe_load(font.glyph).outline
        em = Float32(font.units_per_EM)
        points = [Point2f(p.x, p.y) / em for p in unsafe_wrap(Array, outline.points, outline.n_points)]
        tags = unsafe_wrap(Array, outline.tags, outline.n_points)
        ends = unsafe_wrap(Array, outline.contours, outline.n_contours)
        first = 1
        for last in Int.(ends) .+ 1
            # A point is on the curve, or controls a quadratic curve, or one of the two controls of
            # a cubic curve. Two quadratic controls in a row have an implied point halfway.
            on(k) = isodd(tags[k])
            # Start at a point on the curve.
            if on(first)
                start, order = points[first], first+1:last
            elseif on(last)
                start, order = points[last], first:last-1
            else
                start, order = (points[first] + points[last]) / 2, first:last
            end
            push!(segments, (:move, [start]))
            controls = Point2f[]
            for k in Iterators.flatten((order, (0,)))
                # Index 0 closes the contour at its start.
                p, is_on, is_cubic = k == 0 ? (start, true, false) : (points[k], on(k), (tags[k] & 0x02) != 0)
                if is_on
                    kind = isempty(controls) ? :line : length(controls) == 1 ? :quad : :cubic
                    push!(segments, (kind, [controls..., p]))
                    empty!(controls)
                elseif !is_cubic && length(controls) == 1
                    mid = (controls[1] + p) / 2
                    push!(segments, (:quad, [controls[1], mid]))
                    controls = [p]
                else
                    push!(controls, p)
                end
            end
            push!(segments, (:close, Point2f[]))
            first = last + 1
        end
    end
    return segments
end

# The clip planes of a plot in world space, where the shaders of every primitive test them.
function _ensure_clip_planes!(attr)
    haskey(attr, :uniform_clip_planes) || Makie.add_computation!(attr, Val(:uniform_clip_planes))
end

# The attributes of a plot, which keep the value of each one that a message reads. `payload_changed` uses
# these values to leave out the message when they are still the same.
struct ReadAttributes
    graph::Makie.ComputePipeline.ComputeGraph
    values::Dict{Symbol, Any}
end
Base.haskey(attr::ReadAttributes, name::Symbol) = haskey(attr.graph, name)
function Base.getindex(attr::ReadAttributes, name::Symbol)
    computed = attr.graph[name]
    ## The id of the points changes with the points, which are compared themselves.
    name === :wgpu_points_id || keep!(attr.values, name, computed[])
    return computed
end

# Whether the viewer needs a new message about `plot`, after Makie changed the attributes `names`. A new
# size of the window or new limits of an axis change the camera of every plot, but the viewer gets the
# camera with the scene. So a plot in the units of its data, such as an image, stays as it is.
function payload_changed(screen, plot, names)
    values = get(screen.sent_values, UInt64(objectid(plot)), nothing)
    isnothing(values) && return true
    for name in names
        haskey(values, name) && !same_value(values[name], plot.attributes[name][]) && return true
    end
    return false
end

# Keep a value to compare it with later. An array can be the same object as before and still have other
# contents, so a small one is copied, over the last copy if that has the same size. A large one counts
# as changed: comparing it would take as long as sending it.
keep!(values, name, @nospecialize(value)) = (values[name] = value; nothing)
function keep!(values, name, value::Array{T, N}) where {T, N}
    (isbitstype(T) || T === Makie.NativeFont) && sizeof(value) <= LARGEST_KEPT || return (values[name] = TooLarge(); nothing)
    last = get(values, name, nothing)
    if last isa Array{T, N} && size(last) == size(value)
        copyto!(last, value)
    else
        values[name] = copy(value)
    end
    return
end
const LARGEST_KEPT = 2^16 # bytes
struct TooLarge end

same_value(old, new) = isbits(old) && old === new
same_value(old::Array{T, N}, new::Array{T, N}) where {T, N} = isequal(old, new)

const POINTS_ID = Threads.Atomic{UInt64}(0)

# The points of a line or scatter plot, with an id that changes whenever they do. The viewer keeps
# the points that it has when a message gives their id without them, so points whose id is
# `sent_id` are left out.
function points!(batch, plot_id::UInt64, attr::ReadAttributes, sent_id::UInt64)
    if !haskey(attr, :wgpu_points_id)
        # Makie runs this only when the points change.
        Makie.ComputePipeline.register_computation!(attr.graph, [:positions_transformed_f32c], [:wgpu_points_id]) do _, _, _
            return (Threads.atomic_add!(POINTS_ID, UInt64(1)) + UInt64(1),)
        end
    end
    # The id is read first: if the points change in between, they are sent again with the next id.
    id = attr[:wgpu_points_id][]::UInt64
    points = attr[:positions_transformed_f32c][]
    array!(batch, "positions", points, 3; id, has = id == sent_id)
    push!(batch.points, plot_id => id)
    return
end

# Add the message about `plot` to `batch`. With `sent_points`, the id of the points that the viewer has
# for the plot, the message leaves out those points. Only an update of a plot that the viewer already
# shows can use it.
function plot_message!(batch::Batch, screen, scene::Scene, @nospecialize(plot::Makie.ComputePlots), plot_id::UInt64, z_order::Int32; inspectable_override::Union{Nothing, Bool} = nothing, sent_points::UInt64 = UInt64(0))
    drawn_by_viewer(plot) || return
    attr = ReadAttributes(plot.attributes, get!(Dict{Symbol, Any}, screen.sent_values, plot_id))
    try
        prepare!(batch, screen, scene, plot, attr)

        message = open_message!(batch, "upsert_plot")
        payload = open!(batch, "plot")
        field!(batch, "id", plot_id)
        field!(batch, "scene_id", UInt64(objectid(scene)))
        field!(batch, "z_order", z_order)
        field!(batch, "visible", Bool(attr[:visible][]))
        field!(batch, "inspectable", isnothing(inspectable_override) ? Bool(attr[:inspectable][]) : inspectable_override)
        field!(batch, "overdraw", Bool(attr[:overdraw][]))
        field!(batch, "transparency", Bool(attr[:transparency][]))
        field!(batch, "depth_shift", Float32(attr[:depth_shift][]))
        field!(batch, "space", pack_coord_space(attr[:space][]))
        field!(batch, "markerspace", pack_coord_space(attr[haskey(attr, :markerspace) ? :markerspace : :space][]))
        floats!(batch, "model", attr[haskey(attr, :model_f32c) ? :model_f32c : :model][], 16)
        floats!(batch, "world_normal_matrix", haskey(attr, :world_normalmatrix) && has_normals(plot) ? attr[:world_normalmatrix][] : Makie.Mat3f(Makie.I), 9)
        clip_planes!(batch, attr)
        primitive = open!(batch, "primitive")
        primitive!(batch, scene, plot, plot_id, attr, sent_points)
        close!(batch, primitive)
        inspector!(batch, plot)
        ## The inspector reads these from the plot itself.
        foreach(name -> haskey(attr, name) && attr[name], (:label, :inspectable))
        attr.values[:inspector_label] = inspector_label(plot)
        close!(batch, payload)
        close!(batch, message)
    catch
        ## The next update tries again.
        delete!(screen.sent_values, plot_id)
        rethrow()
    end
    return
end

const MeshPlots = Union{Makie.Surface, Heatmap, Image, Makie.Mesh}
# Each look at a figure asks this for every plot. To compare a type of plot with this union takes Julia a microsecond, so
# `DRAWN` remembers the answers.
const DrawnPlots = Union{Lines, LineSegments, Scatter, Makie.Text, MeshPlots, MeshScatter, Makie.Volume, Makie.Voxels}
const DRAWN = IdDict{DataType, Bool}()
drawn_by_viewer(@nospecialize(plot)) = get!(() -> plot isa DrawnPlots, DRAWN, typeof(plot))::Bool
has_normals(@nospecialize(plot)) = plot isa Union{MeshPlots, MeshScatter}

# Before the message of a plot, add the computations that it reads to the attributes of the plot, and
# send the letters and markers that it draws for the first time.
prepare!(batch, screen, scene, @nospecialize(plot::Union{Makie.Volume, Makie.Voxels}), attr) = _ensure_clip_planes!(attr.graph)

function prepare!(batch, screen, scene, @nospecialize(plot::Union{Lines, LineSegments}), attr)
    graph = attr.graph
    haskey(attr, :uniform_pattern) || Makie.add_computation!(graph, :uniform_pattern, :uniform_pattern_length)
    _ensure_clip_planes!(graph)
    plot isa Lines && !haskey(attr, :gl_miter_limit) && Makie.add_computation!(graph, :gl_miter_limit)
    return
end

function primitive!(batch, scene, @nospecialize(plot::Union{Lines, LineSegments}), plot_id, attr, sent_points)
    field!(batch, "kind", "lines")
    field!(batch, "is_segments", plot isa LineSegments)
    points!(batch, plot_id, attr, sent_points)
    colors!(batch, "colors", plot_color(attr))
    each_or_all!(batch, "linewidth", attr[:uniform_linewidth][], 1)
    field!(batch, "linecap", _linecap_code(attr[:linecap][]))
    field!(batch, "joinstyle", plot isa Lines ? _joinstyle_code(attr[:joinstyle][]) : UInt8(0))
    field!(batch, "miter_limit", plot isa Lines ? Float32(attr[:gl_miter_limit][]) : 4.0f0)
    pattern!(batch, attr[:uniform_pattern][])
    field!(batch, "pattern_length", Float32(attr[:uniform_pattern_length][]))
    colormap!(batch, attr)
    return
end

pattern!(batch, pattern::ShaderAbstractions.AbstractSampler) = pattern!(batch, pattern.data)
pattern!(batch, pattern) = floats!(batch, "pattern", vec(pattern), length(pattern))
pattern!(batch, ::Union{Nothing, Bool}) = field!(batch, "pattern", nothing)

function marker_name(attr)
    attr[:marker][] isa Makie.FastPixel || return :marker
    haskey(attr, :fast_pixel_marker) || map!(_ -> Rect, graph_of(attr), :marker, :fast_pixel_marker)
    return :fast_pixel_marker
end
# The Rust viewer reads the attributes through `ReadAttributes`, and the Julia viewer reads them directly.
graph_of(attr::ReadAttributes) = attr.graph
graph_of(graph::Makie.ComputePipeline.ComputeGraph) = graph

function prepare!(batch, screen, scene, @nospecialize(plot::Scatter), attr)
    marker = marker_name(attr)
    haskey(attr, :sdf_marker_shape) || Makie.all_marker_computations!(attr.graph, marker)
    haskey(attr, :f32c_scale) || Makie.add_computation!(attr.graph, scene, Val(:meshscatter_f32c_scale))
    _ensure_clip_planes!(attr.graph)
    if UInt32(attr[:sdf_marker_shape][]) == 3
        letters = _collect_atlas_patches!(screen.atlas_tracker, attr[:atlas][], attr[marker][], attr[:font][])
        isnothing(letters) || push!(batch, letters)
    end
    return
end

# The fields that a scatter plot and a text have in common: each letter is a marker too.
function markers!(batch, attr, rotation)
    each_or_all!(batch, "quad_scale", attr[:quad_scale][], 2)
    each_or_all!(batch, "quad_offset", attr[:quad_offset][], 2)
    each_or_all!(batch, "marker_offset", attr[:marker_offset][], 3)
    each_or_all!(batch, "rotation", rotation isa Number ? Makie.to_rotation(Float32(rotation)) : rotation, 4)
    each_or_all!(batch, "sdf_uv", attr[:sdf_uv][], 4)
    color!(batch, "glowcolor", attr[:glowcolor][])
    field!(batch, "transform_marker", Bool(attr[:transform_marker][]))
    floats!(batch, "f32c_scale", attr[:f32c_scale][], 3)
    colormap!(batch, attr)
    return
end

rotation_name(attr) = haskey(attr, :converted_rotation) ? :converted_rotation : :rotation

function primitive!(batch, scene, @nospecialize(plot::Scatter), plot_id, attr, sent_points)
    field!(batch, "kind", "scatter")
    points!(batch, plot_id, attr, sent_points)
    ## The picture that the markers show, or several in one, if their marker is a picture.
    image = attr[:image][]
    colors!(batch, "colors", isnothing(image) ? plot_color(attr) : image)
    markers!(batch, attr, attr[rotation_name(attr)][])
    field!(batch, "sdf_shape", UInt32(attr[:sdf_marker_shape][]))
    field!(batch, "strokewidth", Float32(attr[:strokewidth][]))
    colors!(batch, "strokecolor", attr[:strokecolor][])
    field!(batch, "glowwidth", Float32(attr[:glowwidth][]))
    field!(batch, "billboard", Bool(attr[:billboard][]))
    return
end

function prepare!(batch, screen, scene, @nospecialize(plot::Makie.Text), attr)
    haskey(attr, :f32c_scale) || Makie.add_computation!(attr.graph, scene, Val(:meshscatter_f32c_scale))
    _ensure_clip_planes!(attr.graph)
    glyphs = attr[:glyphindices][]
    isempty(glyphs) && return
    letters = _collect_atlas_patches!(screen.atlas_tracker, attr[:atlas][], glyphs, attr[:font_per_char][])
    isnothing(letters) || push!(batch, letters)
    return
end

function primitive!(batch, scene, @nospecialize(plot::Makie.Text), plot_id, attr, sent_points)
    field!(batch, "kind", "text")
    array!(batch, "positions", attr[:per_char_positions_transformed_f32c][], 3)
    colors!(batch, "colors", attr[:text_color][])
    markers!(batch, attr, attr[:text_rotation][])
    field!(batch, "strokewidth", _scalar_width_value(attr[:strokewidth][]))
    colors!(batch, "strokecolor", attr[:text_strokecolor][])
    field!(batch, "glowwidth", _scalar_width_value(attr[:glowwidth][]))
    return
end

function add_mesh_computations!(attr)
    haskey(attr, :world_normalmatrix) || Makie.register_world_normalmatrix!(attr.graph)
    _ensure_clip_planes!(attr.graph)
    return
end

function prepare!(batch, screen, scene, @nospecialize(plot::Makie.Surface), attr)
    haskey(attr, :positions_transformed_f32c) || Makie.add_computation!(attr.graph, Val(:surface_as_mesh))
    haskey(attr, :pattern_uv_transform) || Makie.add_computation!(attr.graph, scene, Val(:pattern_uv_transform))
    return add_mesh_computations!(attr)
end

function prepare!(batch, screen, scene, @nospecialize(plot::Union{Heatmap, Image}), attr)
    haskey(attr, :model_f32c) || Makie.register_model_f32c!(attr.graph)
    plot isa Heatmap && add_cells!(attr.graph)
    return add_mesh_computations!(attr)
end

prepare!(batch, screen, scene, @nospecialize(plot::Makie.Mesh), attr) = add_mesh_computations!(attr)

value_or(attr, name, default) = haskey(attr, name) ? attr[name][] : default

# The corners and triangles of a mesh. The names of the fields of a mesh scatter begin with `prefix`.
function write_mesh!(batch, positions, faces, normals, uvs, prefix = "")
    array!(batch, prefix * "positions", positions, 3)
    array_of!(batch, prefix * "faces", UInt32, triangles(faces), 3)
    isnothing(normals) ? field!(batch, prefix * "normals", nothing) : array!(batch, prefix * "normals", normals, 3)
    isnothing(uvs) ? field!(batch, prefix * "uvs", nothing) : array!(batch, prefix * "uvs", uvs, 2)
    return
end

function light!(batch, attr)
    field!(batch, "shading", Bool(attr[:use_shading][]))
    floats!(batch, "diffuse", attr[:diffuse][], 3)
    floats!(batch, "specular", attr[:specular][], 3)
    field!(batch, "shininess", Float32(attr[:shininess][]))
    field!(batch, "backlight", Float32(attr[:backlight][]))
    return
end

function primitive!(batch, scene, @nospecialize(plot::Makie.Surface), plot_id, attr, sent_points)
    uvt = _to_mat3(attr[:pattern_uv_transform][])
    if !Bool(attr[:fetch_pixel][])
        sz = size(attr[:z][])
        uvt = uvt * Makie.uv_transform(Vec2f(0.5 ./ sz), Vec2f((sz .- 1) ./ sz))
    end
    field!(batch, "kind", "mesh")
    write_mesh!(batch, attr[:positions_transformed_f32c][], attr[:faces][], attr[:normals][], attr[:texturecoordinates][])
    colors!(batch, "colors", plot_color(attr); interpolate = Bool(value_or(attr, :interpolate, true)))
    colormap!(batch, attr)
    floats!(batch, "uv_transform", uvt, 9)
    light!(batch, attr)
    field!(batch, "interpolate_in_fragment", true)
    return
end

function primitive!(batch, scene, @nospecialize(plot::Makie.Mesh), plot_id, attr, sent_points)
    field!(batch, "kind", "mesh")
    write_mesh!(batch, attr[:positions_transformed_f32c][], attr[:faces][], value_or(attr, :normals, nothing), value_or(attr, :texturecoordinates, nothing))
    colors!(batch, "colors", plot_color(attr); interpolate = Bool(value_or(attr, :interpolate, false)))
    colormap!(batch, attr)
    floats!(batch, "uv_transform", haskey(attr, :pattern_uv_transform) ? _to_mat3(attr[:pattern_uv_transform][]) : Makie.Mat3f(Makie.I), 9)
    light!(batch, attr)
    field!(batch, "interpolate_in_fragment", true)
    return
end

function primitive!(batch, scene, @nospecialize(plot::Union{Heatmap, Image}), plot_id, attr, sent_points)
    positions, faces, uvs, uvt = picture_mesh(scene, plot, attr)
    field!(batch, "kind", "mesh")
    write_mesh!(batch, positions, faces, nothing, uvs)
    colors!(batch, "colors", plot_color(attr); interpolate = Bool(value_or(attr, :interpolate, false)))
    colormap!(batch, attr)
    floats!(batch, "uv_transform", uvt, 9)
    field!(batch, "shading", false)
    floats!(batch, "diffuse", 0, 3)
    floats!(batch, "specular", 0, 3)
    field!(batch, "shininess", 0.0f0)
    field!(batch, "backlight", 0.0f0)
    field!(batch, "interpolate_in_fragment", true)
    return
end

function picture_mesh(scene, @nospecialize(plot::Image), attr)
    rect = GeometryBasics.Rect2f(0, 0, 1, 1)
    uvt = haskey(attr, :uv_transform) ? _to_mat3(attr[:uv_transform][]) : Makie.Mat3f(Makie.I)
    return attr[:positions_transformed_f32c][], GeometryBasics.decompose(GeometryBasics.GLTriangleFace, rect), GeometryBasics.decompose_uv(rect), uvt
end

picture_mesh(scene, @nospecialize(plot::Heatmap), attr) =
    attr[:cell_corners][], attr[:cell_triangles][], attr[:cell_places][], _to_mat3(Makie.uv_transform(:flip_y))

# The triangles of a heatmap. If all cells have the same size, the heatmap is one rectangle, and the graphics card finds the cell of each
# pixel in the picture of the values. Otherwise, each cell is a rectangle of its own:
#
#     x = 0:4                         x = [0, 1, 4]
#     ┌───┬───┬───┬───┐               ┌───┬───────────┐
#     │   ╎   ╎   ╎   │               │   │           │
#     │   ╎   ╎   ╎   │  2 triangles  │   │           │  2 triangles for each cell
#     └───┴───┴───┴───┘               └───┴───────────┘
#
# Makie keeps the triangles until the edges of the cells change, because a zoom or new values need no other ones.
function add_cells!(graph)
    haskey(graph, :cell_corners) && return
    register! = Makie.ComputePipeline.register_computation!
    register!((input, _, _) -> (size(input.image),), graph, [:image], [:cell_counts])
    register!(graph, [:x, :y, :cell_counts, :transform_func, :f32c, :space], [:cell_corners, :cell_triangles, :cell_places]) do input, _, _
        (; x, y, cell_counts, transform_func, f32c, space) = input
        is_even = Makie.is_identity_transform(transform_func) && has_even_steps(x) && has_even_steps(y)
        across, up = is_even ? ([first(x), last(x)], [first(y), last(y)]) : (cell_edges(x, cell_counts[1]), cell_edges(y, cell_counts[2]))
        corners = Makie.apply_transform(transform_func, [Point2d(x, y) for x in across, y in up])
        return (vec(Makie.to_ndim.(Point3f, Makie.f32_convert(f32c, corners, space), 0)), cell_triangles(length(across), length(up)),
            vec([Vec2f(u, v) for u in LinRange(0, 1, length(across)), v in LinRange(1, 0, length(up))]))
    end
    return
end

has_even_steps(::Union{Makie.EndPoints, AbstractRange}) = true
function has_even_steps(edges)
    even = LinRange(first(edges), last(edges), length(edges))
    ## Nobody sees a thousandth of a cell.
    return all(((edge, other),) -> abs(edge - other) <= abs(step(even)) / 1000, zip(edges, even))
end
cell_edges(ends::Makie.EndPoints, count) = LinRange(ends..., count + 1)
cell_edges(edges, count) = edges

# `across` and `up` count the edges of the cells.
function cell_triangles(across, up)
    corner = LinearIndices((across, up))
    triangles = Matrix{GeometryBasics.GLTriangleFace}(undef, 2, (across - 1) * (up - 1))
    for (cell, at) in enumerate(CartesianIndices((across - 1, up - 1)))
        i, j = Tuple(at)
        triangles[1, cell] = (corner[i, j], corner[i + 1, j], corner[i + 1, j + 1])
        triangles[2, cell] = (corner[i, j], corner[i + 1, j + 1], corner[i, j + 1])
    end
    return vec(triangles)
end

function prepare!(batch, screen, scene, @nospecialize(plot::MeshScatter), attr)
    haskey(attr, :f32c_scale) || Makie.add_computation!(attr.graph, scene, Val(:meshscatter_f32c_scale))
    return add_mesh_computations!(attr)
end

function primitive!(batch, scene, @nospecialize(plot::MeshScatter), plot_id, attr, sent_points)
    field!(batch, "kind", "mesh_scatter")
    write_mesh!(batch, attr[:vertex_position][], attr[:faces][], value_or(attr, :normal, nothing), value_or(attr, :uv, nothing), "mesh_")
    array!(batch, "instance_positions", attr[:positions_transformed_f32c][], 3)
    each_or_all!(batch, "instance_scales", attr[:markersize][], 3)
    rotation = attr[rotation_name(attr)][]
    each_or_all!(batch, "instance_rotations", rotation isa Number ? Makie.to_rotation(Float32(rotation)) : rotation, 4)
    colors!(batch, "colors", plot_color(attr))
    colormap!(batch, attr)
    light!(batch, attr)
    field!(batch, "transform_marker", Bool(attr[:transform_marker][]))
    floats!(batch, "f32c_scale", attr[:f32c_scale][], 3)
    return
end

# The box of a volume, and the number of its values along each side.
function box!(batch, attr, values)
    sides = (attr[:x][], attr[:y][], attr[:z][])
    floats!(batch, "bounds_min", map(first, sides), 3)
    floats!(batch, "bounds_max", map(last, sides), 3)
    name!(batch, "dims")
    list!(batch, 3)
    foreach(count -> value!(batch, UInt32(count)), size(values))
    return
end

function primitive!(batch, scene, @nospecialize(plot::Makie.Volume), plot_id, attr, sent_points)
    values = attr[:volume][]
    field!(batch, "kind", "volume")
    box!(batch, attr, values)
    array!(batch, "data", values, 1)
    field!(batch, "algorithm", UInt32(max(0, Int(attr[:algorithm][]))))
    if haskey(attr, :alpha_colormap) && !isnothing(value_or(attr, :scaled_colorrange, nothing)) && !isempty(attr[:alpha_colormap][])
        colormap!(batch, attr)
    else
        map = open!(batch, "colormap")
        array_of!(batch, "rgba", UInt8, RGBAf[RGBAf(0, 0, 0, 0), RGBAf(1, 1, 1, 1)], 4)
        floats!(batch, "range", (0, 1), 2)
        color!(batch, "lowclip", RGBAf(0, 0, 0, 0))
        color!(batch, "highclip", RGBAf(1, 1, 1, 1))
        color!(batch, "nan_color", RGBAf(0, 0, 0, 0))
        field!(batch, "nearest", false)
        close!(batch, map)
    end
    field!(batch, "isovalue", Float32(attr[:isovalue][]))
    field!(batch, "isorange", Float32(attr[:isorange][]))
    field!(batch, "absorption", Float32(attr[:absorption][]))
    light!(batch, attr)
    field!(batch, "samples", UInt32(haskey(attr, :samples) ? clamp(Int(attr[:samples][]), 16, 512) : 128))
    return
end

function primitive!(batch, scene, @nospecialize(plot::Makie.Voxels), plot_id, attr, sent_points)
    chunk = attr[haskey(attr, :chunk_u8) ? :chunk_u8 : :chunk][]
    colors = haskey(attr, :voxel_color) ? attr[:voxel_color][] : value_or(attr, :voxel_colormap, RGBAf[])
    is_air = value_or(attr, :is_air, id -> id == 0x00)
    field!(batch, "kind", "voxels")
    box!(batch, attr, chunk)
    array_of!(batch, "data", UInt8, Array{UInt8, 3}(chunk), 1)
    field!(batch, "gap", Float32(value_or(attr, :gap, 0.0f0)))
    ## The colors of the ids from 0 to 255. Air has none.
    name!(batch, "palette_rgba")
    list!(batch, 256)
    for id in 0x00:0xff
        air = id == 0 || id > length(colors) || try
            Bool(is_air(id))
        catch
            false
        end
        color = air ? RGBAf(0, 0, 0, 0) : rgbaf(colors[id])
        list!(batch, 4)
        foreach(i -> value!(batch, part(color, i)), 1:4)
    end
    field!(batch, "colormap", nothing)
    light!(batch, attr)
    return
end
