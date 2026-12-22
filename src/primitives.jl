# Extract Makie 0.24 ComputePipeline attributes into wire protocol plot payloads.

function _to_mat3(m::GeometryBasics.Mat{3, 3})
    return Makie.Mat3f(m)
end

function _to_mat3(m::GeometryBasics.Mat{2, 3})
    return Makie.Mat3f(m[1], m[2], 0, m[3], m[4], 0, m[5], m[6], 1)
end

function _to_mat3(m)
    return Makie.Mat3f(m)
end

function _extract_clip_planes(attr)
    n = haskey(attr, :uniform_num_clip_planes) ? Int(attr[:uniform_num_clip_planes][]) : 0
    n <= 0 && return Vector{Float32}[]
    raw = attr[:uniform_clip_planes][]
    out = Vector{Float32}[]
    for i in 1:min(n, length(raw), 8)
        p = raw[i]
        push!(out, Float32[Float32(p[1]), Float32(p[2]), Float32(p[3]), Float32(p[4])])
    end
    return out
end

function _extract_colormap(attr)
    haskey(attr, :alpha_colormap) || return nothing
    haskey(attr, :scaled_colorrange) || return nothing
    crange = attr[:scaled_colorrange][]
    isnothing(crange) && return nothing

    cmap = attr[:alpha_colormap][]
    n = length(cmap)
    n == 0 && return nothing
    rgba_bytes = Vector{UInt8}(undef, n * 4)
    @inbounds for i in 1:n
        c = rgbaf(cmap[i])
        base = (i - 1) * 4
        rgba_bytes[base + 1] = round(UInt8, clamp(c.r, 0.0f0, 1.0f0) * 255.0f0)
        rgba_bytes[base + 2] = round(UInt8, clamp(c.g, 0.0f0, 1.0f0) * 255.0f0)
        rgba_bytes[base + 3] = round(UInt8, clamp(c.b, 0.0f0, 1.0f0) * 255.0f0)
        rgba_bytes[base + 4] = round(UInt8, clamp(c.alpha, 0.0f0, 1.0f0) * 255.0f0)
    end

    lowc = haskey(attr, :lowclip_color) ? attr[:lowclip_color][] : RGBAf(0, 0, 0, 0)
    highc = haskey(attr, :highclip_color) ? attr[:highclip_color][] : RGBAf(0, 0, 0, 0)
    nanc = haskey(attr, :nan_color) ? attr[:nan_color][] : RGBAf(0, 0, 0, 0)
    ctype = haskey(attr, :color_mapping_type) ? attr[:color_mapping_type][] : Makie.continuous
    raw_cm = haskey(attr, :colormap) ? attr[:colormap][] : nothing
    cm_name = raw_cm isa Symbol ? ":$(raw_cm)" : (raw_cm isa AbstractString ? string(raw_cm) : nothing)

    return Dict{String, Any}(
        "name" => cm_name,
        "rgba" => pack_u8_buf(rgba_bytes),
        "range" => Float32[Float32(crange[1]), Float32(crange[2])],
        "lowclip" => lowc isa Colorant ? pack_rgba(lowc) : Float32[0, 0, 0, 0],
        "highclip" => highc isa Colorant ? pack_rgba(highc) : Float32[0, 0, 0, 0],
        "nan_color" => nanc isa Colorant ? pack_rgba(nanc) : Float32[0, 0, 0, 0],
        "nearest" => (ctype !== Makie.continuous),
    )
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

# The pixels of a picture as 8-bit red, green, blue and opacity. Callers hide the function with
# `inferencebarrier`, as `rgbaf` explains.
function _pixel_bytes(colors::AbstractMatrix{<:Colorant})
    bytes = Vector{UInt8}(undef, 4length(colors))
    for (i, color) in enumerate(colors)
        c = Colors.RGBA{Float32}(color)
        for (part, value) in enumerate((c.r, c.g, c.b, c.alpha))
            bytes[4i - 4 + part] = round(UInt8, clamp(value, 0.0f0, 1.0f0) * 255.0f0)
        end
    end
    return bytes
end

function _pack_color_source(color; interpolate::Bool = true)
    if color isa ShaderAbstractions.AbstractSampler
        color = color.data
    end
    if color isa AbstractMatrix{<:Colorant}
        w, h = size(color)
        bytes = Base.inferencebarrier(_pixel_bytes)(color)::Vector{UInt8}
        return Dict{String, Any}(
            "kind" => "texture_2d",
            "width" => UInt32(w),
            "height" => UInt32(h),
            "format" => "rgba8",
            "interpolate" => interpolate,
            "data" => pack_u8_buf(bytes),
        )
    elseif color isa AbstractMatrix{<:Real}
        w, h = size(color)
        flat = Vector{Float32}(undef, w * h)
        idx = 1
        @inbounds for j in 1:h, i in 1:w
            flat[idx] = Float32(color[i, j])
            idx += 1
        end
        return Dict{String, Any}(
            "kind" => "texture_2d",
            "width" => UInt32(w),
            "height" => UInt32(h),
            "format" => "r32f",
            "interpolate" => interpolate,
            "data" => Dict{String, Any}(
                "dtype" => "f32",
                "len" => UInt32(length(flat)),
                "bytes" => _raw_bytes(flat),
            ),
        )
    elseif color isa AbstractVector{<:Colorant}
        return Dict{String, Any}(
            "kind" => "per_vertex_rgba",
            "data" => pack_f32_buf(color),
        )
    elseif color isa AbstractVector{<:Real}
        return Dict{String, Any}(
            "kind" => "per_vertex_scalar",
            "data" => pack_f32_buf(color),
        )
    elseif color isa Colorant
        return Dict{String, Any}(
            "kind" => "uniform",
            "rgba" => pack_rgba(color),
        )
    else
        c = try
            Makie.to_color(color)
        catch
            RGBAf(0, 0, 0, 1)
        end
        return Dict{String, Any}(
            "kind" => "uniform",
            "rgba" => pack_rgba(c),
        )
    end
end

# The colors of the plot whose computed attributes are `attr`: `color` is its `:scaled_color`. When
# that is one number, the whole plot has one color, the one that the number has in the colormap.
_pack_plot_color(attr, color; interpolate::Bool = true) = _pack_color_source(color; interpolate)
function _pack_plot_color(attr, color::Real; interpolate::Bool = true)
    return _pack_color_source(Makie.sample_color(
        attr[:alpha_colormap][], color, attr[:scaled_colorrange][],
        attr[:lowclip_color][], attr[:highclip_color][], attr[:nan_color][], attr[:color_mapping_type][],
    ))
end

# What the user or Grafico set as the `inspector_label` of a plot, or `automatic`. Makie computes the value
# of an attribute when something reads it, and keeps the type of the first value. So reading `automatic`
# from the plot would make Makie fail when the plot gets a label later, as each new plot of Grafico does.
function inspector_label(plot)
    input = get(plot.attributes.inputs, :inspector_label, nothing)
    unset = isnothing(input) || Makie.to_value(input.value) === Makie.automatic
    return unset ? Makie.automatic : plot.inspector_label[]
end

function _extract_inspector_meta(plot::AbstractPlot)
    if haskey(plot, :inspectable) && plot.inspectable[] === false
        return Dict{String, Any}(
            "label" => "",
            "xlabel" => "x",
            "ylabel" => "y",
            "zlabel" => "z",
            "fields" => Any[],
        )
    end
    insp = inspector_label(plot)
    if hasproperty(insp, :fields) && hasproperty(insp, :xlabel) && hasproperty(insp, :ylabel)
        lbl = hasproperty(insp, :label) && !isempty(string(insp.label)) ?
            string(insp.label) :
            (haskey(plot, :label) ? string(something(plot.label[], "")) : string(Makie.plotkey(plot)))
        xlabel = string(insp.xlabel)
        ylabel = string(insp.ylabel)
        zlabel = hasproperty(insp, :zlabel) ? string(insp.zlabel) : "z"
        fields = Any[]
        for (name, vals) in insp.fields
            push!(fields, Any[string(name), String[string(v) for v in vals]])
        end
        return Dict{String, Any}(
            "label" => lbl,
            "xlabel" => xlabel,
            "ylabel" => ylabel,
            "zlabel" => zlabel,
            "fields" => fields,
        )
    end
    lbl = haskey(plot, :label) ? string(something(plot.label[], "")) : string(Makie.plotkey(plot))
    return Dict{String, Any}(
        "label" => lbl,
        "xlabel" => "x",
        "ylabel" => "y",
        "zlabel" => "z",
        "fields" => Any[],
    )
end

function _zero_based_faces(faces)
    raw = reinterpret(UInt32, GeometryBasics.decompose(GeometryBasics.GLTriangleFace, faces))
    return pack_u32_buf(collect(UInt32, raw))
end

"""
    sync_atlas_glyphs!(screen, glyphs, fonts)

Collect SDF glyph patches that have not yet been uploaded to the Rust viewer
and return `UploadGlyphAtlas` message(s) for them.
"""
function _collect_atlas_patches!(tracker::Set{UInt32}, atlas::Makie.TextureAtlas, glyphs, fonts)
    insert_drawn_letters!(atlas, glyphs, fonts)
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
    @lock font.lock begin
        FT.FT_Load_Glyph(font, glyph, FT.FT_LOAD_NO_SCALE) == 0 || return segments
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
ReadAttributes(graph) = ReadAttributes(graph, Dict{Symbol, Any}())
Base.haskey(attr::ReadAttributes, name::Symbol) = haskey(attr.graph, name)
function Base.getindex(attr::ReadAttributes, name::Symbol)
    computed = attr.graph[name]
    ## The id of the points changes with the points, which are compared themselves.
    name === :wgpu_points_id || (attr.values[name] = kept(computed[]))
    return computed
end

# Whether the viewer needs a new message about `plot`, after Makie changed the attributes `names`. A new
# size of the window or new limits of an axis change the camera of every plot, but the viewer gets the
# camera with the scene. So a plot in the units of its data, such as an image, stays as it is.
function payload_changed(screen, plot, names)
    values = get(screen.sent_values, UInt64(objectid(plot)), nothing)
    isnothing(values) && return true
    return any(name -> haskey(values, name) && !same_value(values[name], plot.attributes[name][]), names)
end

# What to keep of a value to compare it with later. An array can be the same object as before and still
# have other contents, so a small one is copied. A large one counts as changed: comparing it would take
# as long as sending it.
kept(value) = value
kept(value::Array{T}) where {T} = isbitstype(T) && sizeof(value) <= LARGEST_KEPT ? copy(value) : TooLarge()
kept(fonts::Vector{Makie.NativeFont}) = copy(fonts)
const LARGEST_KEPT = 2^16 # bytes
struct TooLarge end

same_value(old, new) = isbits(old) && old === new
same_value(old::Array{T, N}, new::Array{T, N}) where {T, N} = isequal(old, new)

const POINTS_ID = Threads.Atomic{UInt64}(0)

# The points of a line or scatter plot, with an id that changes whenever they do. The viewer keeps
# the points that it has when a message gives their id without them, so points whose id is
# `sent_id` are left out.
function _pack_points(attr::ReadAttributes, sent_id::UInt64)
    if !haskey(attr, :wgpu_points_id)
        # Makie runs this only when the points change.
        Makie.ComputePipeline.register_computation!(attr.graph, [:positions_transformed_f32c], [:wgpu_points_id]) do _, _, _
            return (Threads.atomic_add!(POINTS_ID, UInt64(1)) + UInt64(1),)
        end
    end
    # The id is read first: if the points change in between, they are sent again with the next id.
    id = attr[:wgpu_points_id][]::UInt64
    points = attr[:positions_transformed_f32c][]
    buffer = id == sent_id ? Dict{String, Any}("dtype" => "f32", "len" => UInt32(3 * length(points)), "bytes" => Binary(UInt8[])) :
             pack_vec3_buf(points)
    buffer["id"] = id
    return buffer
end

# With `sent_points`, the id of the points that the viewer has for `plot`, the message leaves out
# those points. Only an update of a plot that the viewer already shows can use it.
function _build_plot_payload(screen, scene::Scene, plot::Makie.ComputePlots, plot_id::UInt64, scene_id::UInt64, z_order::Int32; inspectable_override::Union{Nothing, Bool} = nothing, sent_points::UInt64 = UInt64(0))
    graph = plot.attributes
    attr = ReadAttributes(graph)
    extra_msgs = Dict{String, Any}[]

    if plot isa Union{Lines, LineSegments}
        haskey(attr, :uniform_pattern) || Makie.add_computation!(graph, :uniform_pattern, :uniform_pattern_length)
        _ensure_clip_planes!(graph)
        if plot isa Lines && !haskey(attr, :gl_miter_limit)
            Makie.add_computation!(graph, :gl_miter_limit)
        end
        points = _pack_points(attr, sent_points)
        scolor = attr[:scaled_color][]
        cmap = _extract_colormap(attr)
        lw = attr[:uniform_linewidth][]
        pat = attr[:uniform_pattern][]
        pat_arr = if isnothing(pat) || pat === false
            nothing
        elseif pat isa ShaderAbstractions.AbstractSampler
            Float32[x for x in vec(pat.data)]
        else
            Float32[x for x in pat]
        end
        pat_len = Float32(attr[:uniform_pattern_length][])
        prim = Dict{String, Any}(
            "kind" => "lines",
            "is_segments" => (plot isa LineSegments),
            "positions" => points,
            "colors" => _pack_plot_color(attr, scolor),
            "linewidth" => pack_scalar_or_f32_buf(lw),
            "linecap" => _linecap_code(attr[:linecap][]),
            "joinstyle" => plot isa Lines ? _joinstyle_code(attr[:joinstyle][]) : UInt8(0),
            "miter_limit" => Float32(plot isa Lines ? attr[:gl_miter_limit][] : 4.0f0),
            "pattern" => pat_arr,
            "pattern_length" => pat_len,
            "colormap" => cmap,
        )
        nm = Float32[1, 0, 0, 0, 1, 0, 0, 0, 1]
    elseif plot isa Scatter
        markersym = :marker
        if attr[:marker][] isa Makie.FastPixel
            if !haskey(attr, :fast_pixel_marker)
                map!(graph, :marker, :fast_pixel_marker) do _
                    return Rect
                end
            end
            markersym = :fast_pixel_marker
        end
        haskey(attr, :sdf_marker_shape) || Makie.all_marker_computations!(graph, markersym)
        haskey(attr, :f32c_scale) || Makie.add_computation!(graph, scene, Val(:meshscatter_f32c_scale))
        _ensure_clip_planes!(graph)

        shape = UInt32(attr[:sdf_marker_shape][])
        if shape == 3
            atlas = attr[:atlas][]
            atlas_msg = _collect_atlas_patches!(screen.atlas_tracker, atlas, attr[markersym][], attr[:font][])
            !isnothing(atlas_msg) && push!(extra_msgs, atlas_msg)
        end

        points = _pack_points(attr, sent_points)
        ## The picture that the markers show, or several in one, if their marker is a picture.
        image = attr[:image][]
        scolor = isnothing(image) ? attr[:scaled_color][] : image
        cmap = _extract_colormap(attr)
        strokecol = attr[:strokecolor][]
        rot = haskey(attr, :converted_rotation) ? attr[:converted_rotation][] : attr[:rotation][]

        prim = Dict{String, Any}(
            "kind" => "scatter",
            "positions" => points,
            "colors" => _pack_plot_color(attr, scolor),
            "quad_scale" => pack_scalar_or_vec2_buf(attr[:quad_scale][]),
            "quad_offset" => pack_scalar_or_vec2_buf(attr[:quad_offset][]),
            "marker_offset" => pack_scalar_or_vec3_buf(attr[:marker_offset][]),
            "rotation" => pack_scalar_or_quat_buf(rot),
            "sdf_uv" => pack_scalar_or_vec4_buf(attr[:sdf_uv][]),
            "sdf_shape" => shape,
            "strokewidth" => Float32(attr[:strokewidth][]),
            "strokecolor" => _pack_color_source(strokecol),
            "glowwidth" => Float32(attr[:glowwidth][]),
            "glowcolor" => pack_rgba(attr[:glowcolor][]),
            "billboard" => Bool(attr[:billboard][]),
            "transform_marker" => Bool(attr[:transform_marker][]),
            "f32c_scale" => pack_vec3(attr[:f32c_scale][]),
            "colormap" => cmap,
        )
        nm = Float32[1, 0, 0, 0, 1, 0, 0, 0, 1]
    elseif plot isa Makie.Text
        haskey(attr, :f32c_scale) || Makie.add_computation!(graph, scene, Val(:meshscatter_f32c_scale))
        _ensure_clip_planes!(graph)

        glyphs = attr[:glyphindices][]
        fonts = attr[:font_per_char][]
        atlas = attr[:atlas][]
        if !isempty(glyphs)
            atlas_msg = _collect_atlas_patches!(screen.atlas_tracker, atlas, glyphs, fonts)
            !isnothing(atlas_msg) && push!(extra_msgs, atlas_msg)
        end

        positions = attr[:per_char_positions_transformed_f32c][]
        if isempty(positions) || isempty(glyphs)
            prim = Dict{String, Any}(
                "kind" => "text",
                "positions" => pack_vec3_buf(Point3f[]),
                "colors" => _pack_color_source(RGBAf(0, 0, 0, 1)),
                "quad_scale" => pack_scalar_or_vec2_buf(Vec2f(1, 1)),
                "quad_offset" => pack_scalar_or_vec2_buf(Vec2f(0, 0)),
                "marker_offset" => pack_scalar_or_vec3_buf(Vec3f(0, 0, 0)),
                "rotation" => pack_scalar_or_quat_buf(Makie.Quaternionf(0, 0, 0, 1)),
                "sdf_uv" => pack_scalar_or_vec4_buf(Vec4f(0, 0, 1, 1)),
                "strokewidth" => Float32(0.0f0),
                "strokecolor" => _pack_color_source(RGBAf(0, 0, 0, 0)),
                "glowwidth" => Float32(0.0f0),
                "glowcolor" => Float32[0, 0, 0, 0],
                "transform_marker" => false,
                "f32c_scale" => Float32[1, 1, 1],
                "colormap" => nothing,
            )
        else
            prim = Dict{String, Any}(
                "kind" => "text",
                "positions" => pack_vec3_buf(positions),
                "colors" => _pack_color_source(attr[:text_color][]),
                "quad_scale" => pack_scalar_or_vec2_buf(attr[:quad_scale][]),
                "quad_offset" => pack_scalar_or_vec2_buf(attr[:quad_offset][]),
                "marker_offset" => pack_scalar_or_vec3_buf(attr[:marker_offset][]),
                "rotation" => pack_scalar_or_quat_buf(attr[:text_rotation][]),
                "sdf_uv" => pack_scalar_or_vec4_buf(attr[:sdf_uv][]),
                "strokewidth" => _scalar_width_value(attr[:strokewidth][]),
                "strokecolor" => _pack_color_source(attr[:text_strokecolor][]),
                "glowwidth" => _scalar_width_value(attr[:glowwidth][]),
                "glowcolor" => pack_rgba(attr[:glowcolor][]),
                "transform_marker" => Bool(attr[:transform_marker][]),
                "f32c_scale" => pack_vec3(attr[:f32c_scale][]),
                "colormap" => _extract_colormap(attr),
            )
        end
        nm = Float32[1, 0, 0, 0, 1, 0, 0, 0, 1]
    elseif plot isa Makie.Surface
        haskey(attr, :positions_transformed_f32c) || Makie.add_computation!(graph, Val(:surface_as_mesh))
        haskey(attr, :world_normalmatrix) || Makie.register_world_normalmatrix!(graph)
        haskey(attr, :pattern_uv_transform) || Makie.add_computation!(graph, scene, Val(:pattern_uv_transform))
        _ensure_clip_planes!(graph)

        positions = attr[:positions_transformed_f32c][]
        faces = attr[:faces][]
        normals = attr[:normals][]
        uvs = attr[:texturecoordinates][]
        scolor = attr[:scaled_color][]
        zs = attr[:z][]
        uvt = _to_mat3(attr[:pattern_uv_transform][])
        is_pat = Bool(attr[:fetch_pixel][])
        if !is_pat
            sz = size(zs)
            sc = Vec2f((sz .- 1) ./ sz)
            tr = Vec2f(0.5 ./ sz)
            uvt = uvt * Makie.uv_transform(tr, sc)
        end
        interp = haskey(attr, :interpolate) ? Bool(attr[:interpolate][]) : true
        prim = Dict{String, Any}(
            "kind" => "mesh",
            "positions" => pack_vec3_buf(positions),
            "faces" => _zero_based_faces(faces),
            "normals" => isnothing(normals) ? nothing : pack_vec3_buf(normals),
            "uvs" => isnothing(uvs) ? nothing : pack_vec2_buf(uvs),
            "colors" => _pack_plot_color(attr, scolor; interpolate = interp),
            "colormap" => _extract_colormap(attr),
            "uv_transform" => pack_mat3(uvt),
            "shading" => Bool(attr[:use_shading][]),
            "diffuse" => pack_vec3(attr[:diffuse][]),
            "specular" => pack_vec3(attr[:specular][]),
            "shininess" => Float32(attr[:shininess][]),
            "backlight" => Float32(attr[:backlight][]),
            "interpolate_in_fragment" => true,
        )
        nm = pack_mat3(attr[:world_normalmatrix][])
    elseif plot isa Union{Heatmap, Image}
        _ensure_clip_planes!(graph)
        haskey(attr, :model_f32c) || Makie.register_model_f32c!(graph)
        haskey(attr, :world_normalmatrix) || Makie.register_world_normalmatrix!(graph)
        interp = haskey(attr, :interpolate) ? Bool(attr[:interpolate][]) : false
        scolor = attr[:scaled_color][]

        if plot isa Image
            uvt = haskey(attr, :uv_transform) ? _to_mat3(attr[:uv_transform][]) : Makie.Mat3f(Makie.I)
            positions = attr[:positions_transformed_f32c][]
            rect_uv = GeometryBasics.Rect2f(0, 0, 1, 1)
            faces = GeometryBasics.decompose(GeometryBasics.GLTriangleFace, rect_uv)
            uvs = GeometryBasics.decompose_uv(rect_uv)
        else
            uvt = Makie.uv_transform(:flip_y)
            rect = attr[:data_limits][]
            xs = attr[:x][]
            ys = attr[:y][]
            t = attr[:transform_func][]
            z_img = attr[:image][]
            if xs isa Makie.EndPoints && ys isa Makie.EndPoints && Makie.is_identity_transform(t)
                faces = GeometryBasics.decompose(GeometryBasics.GLTriangleFace, GeometryBasics.Rect2f(rect))
                uvs = GeometryBasics.decompose_uv(GeometryBasics.Rect2f(rect))
                if haskey(attr, :positions_transformed_f32c)
                    positions = attr[:positions_transformed_f32c][]
                else
                    pts = GeometryBasics.decompose(GeometryBasics.Point2d, GeometryBasics.Rect2d(rect))
                    pts_t = Makie.apply_transform(t, pts)
                    positions = isnothing(scene.float32convert) ? Point3f.(Makie.to_ndim.(Point3f, pts_t, 0)) : Makie.f32_convert(scene.float32convert, pts_t)
                end
            else
                px = xs isa Makie.EndPoints ? collect(LinRange(xs..., size(z_img, 1) + 1)) : xs
                py = ys isa Makie.EndPoints ? collect(LinRange(ys..., size(z_img, 2) + 1)) : ys
                nx, ny = length(px), length(py)
                grid_ps = Makie.matrix_grid(px, py, zeros(Float64, nx, ny))
                pts_t = Makie.apply_transform(t, grid_ps)
                positions = isnothing(scene.float32convert) ? Point3f.(Makie.to_ndim.(Point3f, pts_t, 0)) : Makie.f32_convert(scene.float32convert, pts_t)
                idx_lin = LinearIndices((nx, ny))
                faces = Vector{GeometryBasics.GLTriangleFace}(undef, 2 * (nx - 1) * (ny - 1))
                fi = 1
                @inbounds for j in 1:(ny - 1), i in 1:(nx - 1)
                    a, b, c, d = idx_lin[i, j], idx_lin[i + 1, j], idx_lin[i + 1, j + 1], idx_lin[i, j + 1]
                    faces[fi] = GeometryBasics.GLTriangleFace(a, b, c)
                    faces[fi + 1] = GeometryBasics.GLTriangleFace(a, c, d)
                    fi += 2
                end
                xr = LinRange(0.0f0, 1.0f0, nx)
                yr = LinRange(1.0f0, 0.0f0, ny)
                uvs = [Vec2f(u, v) for v in yr for u in xr]
            end
        end

        prim = Dict{String, Any}(
            "kind" => "mesh",
            "positions" => pack_vec3_buf(positions),
            "faces" => _zero_based_faces(faces),
            "normals" => nothing,
            "uvs" => pack_vec2_buf(uvs),
            "colors" => _pack_plot_color(attr, scolor; interpolate = interp),
            "colormap" => _extract_colormap(attr),
            "uv_transform" => pack_mat3(uvt),
            "shading" => false,
            "diffuse" => Float32[0, 0, 0],
            "specular" => Float32[0, 0, 0],
            "shininess" => Float32(0),
            "backlight" => Float32(0),
            "interpolate_in_fragment" => true,
        )
        nm = pack_mat3(attr[:world_normalmatrix][])
    elseif plot isa Makie.Mesh
        _ensure_clip_planes!(graph)
        haskey(attr, :world_normalmatrix) || Makie.register_world_normalmatrix!(graph)
        uvt = haskey(attr, :pattern_uv_transform) ? _to_mat3(attr[:pattern_uv_transform][]) : Makie.Mat3f(Makie.I)
        positions = attr[:positions_transformed_f32c][]
        faces = attr[:faces][]
        normals = haskey(attr, :normals) ? attr[:normals][] : nothing
        uvs = haskey(attr, :texturecoordinates) ? attr[:texturecoordinates][] : nothing
        interp = haskey(attr, :interpolate) ? Bool(attr[:interpolate][]) : false
        scolor = attr[:scaled_color][]
        prim = Dict{String, Any}(
            "kind" => "mesh",
            "positions" => pack_vec3_buf(positions),
            "faces" => _zero_based_faces(faces),
            "normals" => isnothing(normals) ? nothing : pack_vec3_buf(normals),
            "uvs" => isnothing(uvs) ? nothing : pack_vec2_buf(uvs),
            "colors" => _pack_plot_color(attr, scolor; interpolate = interp),
            "colormap" => _extract_colormap(attr),
            "uv_transform" => pack_mat3(uvt),
            "shading" => Bool(attr[:use_shading][]),
            "diffuse" => pack_vec3(attr[:diffuse][]),
            "specular" => pack_vec3(attr[:specular][]),
            "shininess" => Float32(attr[:shininess][]),
            "backlight" => Float32(attr[:backlight][]),
            "interpolate_in_fragment" => true,
        )
        nm = pack_mat3(attr[:world_normalmatrix][])
    elseif plot isa MeshScatter
        _ensure_clip_planes!(graph)
        haskey(attr, :f32c_scale) || Makie.add_computation!(graph, scene, Val(:meshscatter_f32c_scale))
        haskey(attr, :world_normalmatrix) || Makie.register_world_normalmatrix!(graph)

        mpos = attr[:vertex_position][]
        mfaces = attr[:faces][]
        mnormals = haskey(attr, :normal) ? attr[:normal][] : nothing
        muvs = haskey(attr, :uv) ? attr[:uv][] : nothing
        ipos = attr[:positions_transformed_f32c][]
        rot = haskey(attr, :converted_rotation) ? attr[:converted_rotation][] : attr[:rotation][]

        prim = Dict{String, Any}(
            "kind" => "mesh_scatter",
            "mesh_positions" => pack_vec3_buf(mpos),
            "mesh_faces" => _zero_based_faces(mfaces),
            "mesh_normals" => isnothing(mnormals) ? nothing : pack_vec3_buf(mnormals),
            "mesh_uvs" => isnothing(muvs) ? nothing : pack_vec2_buf(muvs),
            "instance_positions" => pack_vec3_buf(ipos),
            "instance_scales" => pack_scalar_or_vec3_buf(attr[:markersize][]),
            "instance_rotations" => pack_scalar_or_quat_buf(rot),
            "colors" => _pack_plot_color(attr, attr[:scaled_color][]),
            "colormap" => _extract_colormap(attr),
            "shading" => Bool(attr[:use_shading][]),
            "diffuse" => pack_vec3(attr[:diffuse][]),
            "specular" => pack_vec3(attr[:specular][]),
            "shininess" => Float32(attr[:shininess][]),
            "backlight" => Float32(attr[:backlight][]),
            "transform_marker" => Bool(attr[:transform_marker][]),
            "f32c_scale" => pack_vec3(attr[:f32c_scale][]),
        )
        nm = pack_mat3(attr[:world_normalmatrix][])
    elseif plot isa Makie.Volume
        _ensure_clip_planes!(graph)
        xs = attr[:x][]
        ys = attr[:y][]
        zs = attr[:z][]
        vol = Array{Float32, 3}(attr[:volume][])
        nx, ny, nz = size(vol)
        flat = vec(vol)
        cmap = _extract_colormap(attr)
        if isnothing(cmap)
            gray_bytes = UInt8[255 * i for i in 0:1 for _ in 1:4]
            cmap = Dict{String, Any}(
                "rgba" => pack_u8_buf(gray_bytes),
                "range" => Float32[0.0f0, 1.0f0],
                "lowclip" => Float32[0, 0, 0, 0],
                "highclip" => Float32[1, 1, 1, 1],
                "nan_color" => Float32[0, 0, 0, 0],
                "nearest" => false,
            )
        end
        nsamples = haskey(attr, :samples) ? clamp(Int(attr[:samples][]), 16, 512) : 128
        prim = Dict{String, Any}(
            "kind" => "volume",
            "bounds_min" => Float32[Float32(xs[1]), Float32(ys[1]), Float32(zs[1])],
            "bounds_max" => Float32[Float32(xs[2]), Float32(ys[2]), Float32(zs[2])],
            "dims" => UInt32[UInt32(nx), UInt32(ny), UInt32(nz)],
            "data" => Dict{String, Any}(
                "dtype" => "f32",
                "len" => UInt32(length(flat)),
                "bytes" => _raw_bytes(flat),
            ),
            "algorithm" => UInt32(max(0, Int(attr[:algorithm][]))),
            "colormap" => cmap,
            "isovalue" => Float32(attr[:isovalue][]),
            "isorange" => Float32(attr[:isorange][]),
            "absorption" => Float32(attr[:absorption][]),
            "shading" => Bool(attr[:use_shading][]),
            "diffuse" => pack_vec3(attr[:diffuse][]),
            "specular" => pack_vec3(attr[:specular][]),
            "shininess" => Float32(attr[:shininess][]),
            "backlight" => Float32(attr[:backlight][]),
            "samples" => UInt32(nsamples),
        )
        nm = pack_mat3(Makie.Mat3f(Makie.I))
    elseif plot isa Makie.Voxels
        _ensure_clip_planes!(graph)
        xs = attr[:x][]
        ys = attr[:y][]
        zs = attr[:z][]
        chunk = Array{UInt8, 3}(haskey(attr, :chunk_u8) ? attr[:chunk_u8][] : attr[:chunk][])
        nx, ny, nz = size(chunk)
        is_air_fn = haskey(attr, :is_air) ? attr[:is_air][] : (x -> x == 0x00)
        vcols = if haskey(attr, :voxel_color)
            attr[:voxel_color][]
        elseif haskey(attr, :voxel_colormap)
            attr[:voxel_colormap][]
        else
            RGBAf[]
        end
        palette = Vector{Vector{Float32}}(undef, 256)
        palette[1] = Float32[0.0f0, 0.0f0, 0.0f0, 0.0f0]
        for idx in 1:255
            id = UInt8(idx)
            air = try
                Bool(is_air_fn(id))
            catch
                false
            end
            if air || idx > length(vcols)
                palette[idx + 1] = Float32[0.0f0, 0.0f0, 0.0f0, 0.0f0]
            else
                palette[idx + 1] = pack_rgba(vcols[idx])
            end
        end
        prim = Dict{String, Any}(
            "kind" => "voxels",
            "bounds_min" => Float32[Float32(xs[1]), Float32(ys[1]), Float32(zs[1])],
            "bounds_max" => Float32[Float32(xs[2]), Float32(ys[2]), Float32(zs[2])],
            "dims" => UInt32[UInt32(nx), UInt32(ny), UInt32(nz)],
            "data" => pack_u8_buf(vec(chunk)),
            "gap" => Float32(haskey(attr, :gap) ? attr[:gap][] : 0.0f0),
            "palette_rgba" => palette,
            "colormap" => nothing,
            "shading" => Bool(attr[:use_shading][]),
            "diffuse" => pack_vec3(attr[:diffuse][]),
            "specular" => pack_vec3(attr[:specular][]),
            "shininess" => Float32(attr[:shininess][]),
            "backlight" => Float32(attr[:backlight][]),
        )
        nm = pack_mat3(Makie.Mat3f(Makie.I))
    else
        return nothing, extra_msgs
    end

    mspace = haskey(attr, :markerspace) ? attr[:markerspace][] : attr[:space][]
    model_mat = haskey(attr, :model_f32c) ? attr[:model_f32c][] : attr[:model][]
    payload = Dict{String, Any}(
        "id" => plot_id,
        "scene_id" => scene_id,
        "z_order" => z_order,
        "visible" => Bool(attr[:visible][]),
        "inspectable" => isnothing(inspectable_override) ? Bool(attr[:inspectable][]) : inspectable_override,
        "overdraw" => Bool(attr[:overdraw][]),
        "transparency" => Bool(attr[:transparency][]),
        "depth_shift" => Float32(attr[:depth_shift][]),
        "space" => pack_coord_space(attr[:space][]),
        "markerspace" => pack_coord_space(mspace),
        "model" => pack_mat4(model_mat),
        "world_normal_matrix" => nm,
        "clip_planes" => _extract_clip_planes(attr),
        "primitive" => prim,
        "inspector" => _extract_inspector_meta(plot),
    )
    ## The inspector and the points read these from the plot itself.
    foreach(name -> haskey(attr, name) && attr[name], (:label, :inspectable, :positions_transformed_f32c))
    attr.values[:inspector_label] = inspector_label(plot)
    screen.sent_values[plot_id] = attr.values
    msg = Dict{String, Any}("op" => "upsert_plot", "plot" => payload)
    return msg, extra_msgs
end
