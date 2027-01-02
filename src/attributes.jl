# What a plot looks like, from the attributes that Makie computes for it: its color, the outlines of its letters and markers, the text of its
# tooltip and the triangles of a heatmap. `describe.jl` writes them for the viewer.

"""
    rgbaf(color)

The value of an attribute, such as `:red`, as an `RGBAf`.

`inferencebarrier` hides that the type of `color` is unknown. Otherwise Julia compiles every caller
again after a package such as Dictionaries adds a method to `Base.Broadcast.materialize`.
"""
rgbaf(color) = Base.inferencebarrier(Colors.RGBA{Float32})(Makie.to_color(color))::Colors.RGBA{Float32}
rgbaf(color::Colors.RGBA{Float32}) = color

function _to_mat3(m::GeometryBasics.Mat{3, 3})
    return Makie.Mat3f(m)
end

function _to_mat3(m::GeometryBasics.Mat{2, 3})
    return Makie.Mat3f(m[1], m[2], 0, m[3], m[4], 0, m[5], m[6], 1)
end

function _to_mat3(m)
    return Makie.Mat3f(m)
end

function _linecap_code(x)::UInt8
    x isa Symbol && return UInt8(x === :square ? 1 : (x === :round ? 2 : 0))
    return UInt8(Int(x))
end

function _scalar_width_value(x)::Float32
    x isa Number && return Float32(x)
    x isa AbstractVector && !isempty(x) && return Float32(first(x))
    return 0.0f0
end

# The colors of the plot whose computed attributes are `attr`. If its color is one number, the whole plot
# has one color, the one that the number has in the colormap.
plot_color(attr) = plot_color(attr, attr[:scaled_color][])
plot_color(attr, color) = color
plot_color(attr, color::Real) = Makie.sample_color(
    attr[:alpha_colormap][], color, attr[:scaled_colorrange][],
    attr[:lowclip_color][], attr[:highclip_color][], attr[:nan_color][], attr[:color_mapping_type][],
)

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

const MeshPlots = Union{Makie.Surface, Heatmap, Image, Makie.Mesh}
# Each look at a figure asks this for every plot. To compare a type of plot with this union takes Julia a microsecond, so
# `DRAWN` remembers the answers.
const DrawnPlots = Union{Lines, LineSegments, Scatter, Makie.Text, MeshPlots, MeshScatter, Makie.Volume, Makie.Voxels}
const DRAWN = IdDict{DataType, Bool}()
drawn_by_viewer(@nospecialize(plot)) = get!(() -> plot isa DrawnPlots && !(plot isa MeshWithMaterials), DRAWN, typeof(plot))::Bool
# A mesh with materials, as in an OBJ file. Makie makes a mesh plot in it for each material, and only those are drawn.
const MeshWithMaterials = Makie.Mesh{<:Tuple{<:GeometryBasics.MetaMesh}}

function marker_name(attr)
    attr[:marker][] isa Makie.FastPixel || return :marker
    haskey(attr, :fast_pixel_marker) || map!(_ -> Rect, attr, :marker, :fast_pixel_marker)
    return :fast_pixel_marker
end

rotation_name(attr) = haskey(attr, :converted_rotation) ? :converted_rotation : :rotation

value_or(attr, name, default) = haskey(attr, name) ? attr[name][] : default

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
