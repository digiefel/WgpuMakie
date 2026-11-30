# Bi-directional synchronization between the Rust editor panel and a Grafico plot or a Makie figure.

function _eval_wgpu_expr(expr_text::AbstractString)
    parsed = Meta.parse(expr_text)
    if parsed isa Symbol
        parsed === :nothing && return nothing
        parsed === :true && return true
        parsed === :false && return false
        isdefined(Makie, parsed) && return getfield(Makie, parsed)
        isdefined(Colors, parsed) && return getfield(Colors, parsed)
        isdefined(Base, parsed) && return getfield(Base, parsed)
    elseif parsed isa QuoteNode
        return parsed.value
    end
    return Base.invokelatest(Core.eval, Makie, parsed)
end

function _primary_axis_id(screen::Screen)::Union{Nothing, UInt64}
    fig = screen.figure
    if !isnothing(fig)
        for blk in fig.content
            blk isa Makie.Axis && return UInt64(objectid(blk))
        end
    end
    isempty(screen.id_to_axis) && return nothing
    return first(sort!(collect(keys(screen.id_to_axis))))
end

# The plot that the editor changes: the Observable of the `Graphic` that a Grafico figure draws, or
# `nothing` for a plain Makie figure or a plot that takes its input when drawn.
function _editable_graphic(screen::Screen)
    fig = screen.figure
    (isnothing(fig) || !haskey(fig.attributes, :_grafico_compilation)) && return nothing
    G = parentmodule(typeof(fig.attributes[:_grafico_compilation][]))
    return G.graphic(fig)
end
_grafico(source) = parentmodule(typeof(source[]))

# The place, among the lines of the Grafico plot, of the line that drew a Makie plot or its parent,
# and `nothing` for other plots.
function _layer_id(screen::Screen, plot)
    source = _editable_graphic(screen)
    isnothing(source) && return nothing
    G = _grafico(source)
    while plot isa AbstractPlot && !haskey(G.DRAWN_LINES, plot)
        plot = plot.parent
    end
    plot isa AbstractPlot || return nothing
    lines = source[].lines
    ## TODO: Grafico knows a line such as `f * visual(Lines)` by `f`, so the first line that draws `f` is found.
    return findfirst(i -> something(lines[i].layers.result, Symbol("line ", i)) === G.DRAWN_LINES[plot], eachindex(lines))
end

# A module in which the editor evaluates the code typed in the GUI, with the names of Makie and
# Grafico. A name defined in neither, such as the curve of a fit, comes from `Main`.
const _EDITOR_MODULES = Dict{Module, Module}()
function _editor_module(G::Module)
    get!(_EDITOR_MODULES, G) do
        m = Module(:WgpuMakieEditor)
        Core.eval(m, :(const Makie = $Makie; const Grafico = $G; using .Makie, .Grafico))
        m
    end
end
function _eval_editor(G::Module, text::AbstractString)
    m = _editor_module(G)
    ## The name of a keyword, such as `color` in `visual(; color = :red)`, stays a name.
    function from_main(e)
        e isa Symbol && return !isdefined(m, e) && isdefined(Main, e) ? GlobalRef(Main, e) : e
        (e isa Expr && e.head !== :quote) || return e
        e.head in (:kw, :(=)) && return Expr(e.head, e.args[1], map(from_main, e.args[2:end])...)
        return Expr(e.head, map(from_main, e.args)...)
    end
    return Base.invokelatest(Core.eval, m, from_main(Meta.parse(text)))
end

# The value of a line typed in the GUI, such as `linear() * visual(Lines)` or `fit(curve, (a = 1,))`:
# what the line adds to the header of a `@plot` block, with its paths, such as `:data.V`, as values.
_eval_line(G::Module, text::AbstractString) =
    only(_eval_editor(G, "@plot mapping() begin\n$text\nend").lines).layers.layer

# The value of a mapping typed in the GUI, such as `:data.V => log10 => "V (log)"`.
_eval_mapped(G::Module, text::AbstractString) = only(_eval_editor(G, "@plot mapping($text)").lines).layers.layer.positional[1]

# The code of a value and whether it is a literal, such as a number or a symbol.
function _entry(G::Module, value)
    literal = value isa Union{Number, Symbol, AbstractString, Bool, Nothing} ||
        value isa Tuple && all(v -> v isa Union{Number, Symbol, AbstractString, Bool}, value)
    return Dict{String, Any}("expr" => G.code(value), "is_literal" => literal)
end
_entries(G::Module, settings) = Any[Any[string(k), _entry(G, v)] for (k, v) in pairs(settings)]

# The roles of a layer's mapping, each with its value, its label and its function after `=>`.
function _mapping_entries(G::Module, layer)
    layer isa G.Layer || return Any[]
    roles = Tuple{Symbol, Any}[(G.POSITIONAL_ROLES[i], v) for (i, v) in enumerate(layer.positional) if i <= 3 && v !== nothing]
    append!(roles, [(k, v) for (k, v) in pairs(layer.named)])
    entries = Any[]
    for (role, value) in roles
        label, transform = nothing, nothing
        if value isa Pair
            value, rest = first(value), last(value)
            rest isa Pair ? ((transform, label) = (first(rest), last(rest))) :
                rest isa AbstractString ? (label = rest) : (transform = rest)
        end
        push!(entries, Dict{String, Any}("role" => string(role), "value_expr" => G.code(value),
            "label" => label === nothing ? nothing : string(label),
            "transform_expr" => transform === nothing ? nothing : G.code(transform)))
    end
    return entries
end

# A line of the plot as the editor's layers list shows it. `id` is its place among the lines, and
# after them come the named lines, such as `f = fit(...)`.
function _layer_entry(G::Module, id::Int, name, line, visible::Bool, header)
    layer = line.layer
    found = layer isa G.Layer ? G.steps(layer.transformation) : Any[]
    visual = findlast(step -> step isa G.Visual, found)
    analyses = layer isa G.Layer ? filter(step -> !(step isa G.Visual), found) : Any[layer]
    ## A line that draws a named result, such as `f * visual(Lines)`, starts with its name.
    analysis = String[line.result === nothing ? String[] : [string(line.result)]; map(G.code, analyses)]
    data = layer isa G.Layer && layer.data !== nothing && (header === nothing || layer.data !== header.data) ?
        G.code(G.Layer(; data = layer.data)) : nothing
    return Dict{String, Any}(
        "id" => UInt32(id),
        "name" => name === nothing ? nothing : string(name),
        "visible" => visible,
        "data_expr" => data,
        "mapping" => _mapping_entries(G, layer),
        "analysis_expr" => isempty(analysis) ? nothing : join(analysis, " * "),
        "plottype_expr" => visual === nothing || found[visual].plottype === Makie.Plot{Makie.plot} ? "" : G.code(found[visual].plottype),
        "visual_kwargs" => visual === nothing ? Any[] : _entries(G, found[visual].attributes),
        "is_statement_only" => name !== nothing,
    )
end

# Each mark line of the plot, such as `T(4.2, 1.6) * TextMark("peak")`, with the handles that the
# editor drags. A handle coordinate is `(value, relative)`, or `nothing` on an axis it does not move.
function _serialize_marks(G::Module, plot, axis_id)
    out = Any[]
    for (id, line) in enumerate(plot.lines)
        mark = line.layers.layer
        mark isa G.AbstractMark || continue
        coord(c) = c === nothing ? nothing : Any[c[1], c[2] === :relative]
        push!(out, Dict{String, Any}(
            "id" => UInt32(id),
            "code" => G.code(mark),
            "visible" => line.drawn,
            "axis_id" => axis_id,
            "handles" => Any[Dict{String, Any}("name" => string(h.name), "x" => coord(h.x), "y" => coord(h.y))
                for h in G.mark_handles(mark)],
        ))
    end
    return out
end

function _serialize_insets(G::Module, plot)
    floats(v) = v === nothing ? nothing : Float64[Float64(x) for x in v]
    return Any[Dict{String, Any}(
        "id" => UInt32(i),
        "visible" => ins.visible,
        "bbox" => floats(ins.bbox),
        "xlimits" => floats(ins.xlimits),
        "ylimits" => floats(ins.ylimits),
        "kwargs" => _entries(G, ins.kwargs),
    ) for (i, ins) in enumerate(plot.insets)]
end

# The table of the plot's data: that of the header, or else of its first line with data.
function _plot_table(G::Module, plot)
    for layer in (plot.header, (line.layers.layer for line in plot.lines)...)
        layer isa G.Layer && layer.data isa G.Columns && return layer.data.columns
    end
    return nothing
end

# Each column of the plot's data with its kind and its first few distinct values, for the
# editor's column picker. Reads at most 200 rows of each column.
function _editor_columns(G::Module, table)
    out = Any[]
    table === nothing && return out
    cols = G.Tables.columns(table)
    for name in sort!(string.(collect(G.Tables.columnnames(cols))))
        col = G.Tables.getcolumn(cols, Symbol(name))
        T = nonmissingtype(eltype(col))
        kind = T <: Number ? "number" :
            T <: Union{AbstractString, Symbol, AbstractChar} ? "text" :
            nameof(parentmodule(T)) === :Dates ? "time" : "other"
        samples = String[]
        for v in Iterators.take(col, 200)
            s = first(string(v isa AbstractFloat ? round(v; sigdigits = 3) : v), 24)
            s in samples || push!(samples, s)
            length(samples) == 3 && break
        end
        push!(out, Dict{String, Any}("name" => name, "kind" => kind, "samples" => samples))
    end
    return out
end

# The code of the plot, with `using` and the drawing of the figure when the editor asks for them.
function _editor_code(screen::Screen, plot)
    code = repr(plot)
    screen.editor_include_figure && (code = "plot = $code\nfig = figure(plot)")
    screen.editor_include_imports && (code = "using Makie, Grafico\n\n$code")
    return code
end

function _build_editor_snapshot(screen::Screen; error::Union{Nothing, String} = screen.last_editor_error)
    source = _editable_graphic(screen)
    if source !== nothing
        plot = source[]
        G = _grafico(source)
        n = length(plot.lines)
        layers = Any[_layer_entry(G, id, nothing, line.layers, line.drawn, plot.header)
            for (id, line) in enumerate(plot.lines) if !(line.layers.layer isa G.AbstractMark)]
        append!(layers, [_layer_entry(G, n + k, name, line, true, plot.header) for (k, (name, line)) in enumerate(plot.steps)])
        coords = Any[]
        for step in plot.coords, (k, v) in pairs(step)
            k in (:x, :y) ? append!(coords, [Any[string(k, sk), _entry(G, sv)] for (sk, sv) in pairs(v)]) :
                push!(coords, Any[string(k), _entry(G, v)])
        end
        theme = plot.theme === nothing ? nothing : Dict{String, Any}(
            "base" => plot.theme.base === nothing ? nothing : string(plot.theme.base),
            "settings" => _entries(G, plot.theme.settings))
        ins = plot.inspector
        inspector = ins === nothing ? nothing : Dict{String, Any}(
            "show" => ins.show, "title" => ins.title, "fields" => String[string(f) for f in ins.fields],
            "show_coords" => ins.show_coords, "digits" => UInt32(ins.digits), "has_callback" => ins.callback !== nothing)
        table = _plot_table(G, plot)
        columns = _editor_columns(G, table)
        return Dict{String, Any}(
            ## The revision changes with each new plot.
            "revision" => UInt64(objectid(plot)),
            "has_grafico" => true,
            "available_columns" => String[c["name"] for c in columns],
            "columns" => columns,
            "header_data_expr" => plot.header isa G.Layer && plot.header.data !== nothing ? G.code(G.Layer(; data = plot.header.data)) : nothing,
            "header_mapping" => _mapping_entries(G, plot.header),
            "layers" => layers,
            "scales" => Any[Any[string(role), _entries(G, settings)] for (role, settings) in plot.scales],
            "coords" => coords,
            "legend" => [_entries(G, plot.legend); _entries(G, plot.texts)],
            "theme" => theme,
            "inspector" => inspector,
            "marks" => _serialize_marks(G, plot, _primary_axis_id(screen)),
            "insets" => _serialize_insets(G, plot),
            "layout_settings" => plot.layout === nothing ? Any[] : _entries(G, plot.layout.settings),
            "colorbar" => _entries(G, plot.colorbar),
            "code" => _editor_code(screen, plot),
            "error" => error,
        )
    end

    ## A Grafico figure that the editor cannot change, such as a plot that takes its input, shows its code.
    readonly_code = ""
    fig = screen.figure
    if !isnothing(fig) && haskey(fig.attributes, :_grafico_compilation)
        plot = fig.attributes[:_grafico_compilation][].declaration
        plot = plot isa Makie.Observable ? plot[] : plot
        readonly_code = try
            _editor_code(screen, plot)
        catch
            ""
        end
    end

    return Dict{String, Any}(
        "revision" => UInt64(0),
        "has_grafico" => false,
        "available_columns" => String[],
        "header_data_expr" => nothing,
        "header_mapping" => Any[],
        "layers" => Any[],
        "scales" => Any[],
        "coords" => Any[],
        "legend" => Any[],
        "theme" => nothing,
        "inspector" => nothing,
        "marks" => Any[],
        "insets" => Any[],
        "layout_settings" => Any[],
        "colorbar" => Any[],
        "code" => readonly_code,
        "error" => error,
    )
end

"""
    sync_timeline_state!(screen)

Publish the attached animation `MotionPlan` metadata and playhead state to the Rust viewer.
"""
function sync_timeline_state!(screen::Screen)
    (isnothing(screen.viewer) || !screen.open) && return nothing
    tl = screen.timeline
    msg = if isnothing(tl)
        Dict{String, Any}(
            "op" => "sync_timeline_state",
            "timeline" => Dict{String, Any}(
                "has_timeline" => false,
                "duration" => 0.0,
                "current_time" => 0.0,
                "playing" => false,
                "looping" => true,
                "speed" => 1.0f0,
                "channels" => Any[],
            ),
        )
    else
        channels = Any[]
        for (idx, ch) in enumerate(tl.channels)
            segs = Any[]
            for seg in ch.segments
                push!(segs, Dict{String, Any}(
                    "start" => Float64(seg.start),
                    "stop" => Float64(seg.stop),
                    "label" => "$(round(seg.start; digits=2))..$(round(seg.stop; digits=2))s",
                ))
            end
            push!(channels, Dict{String, Any}(
                "id" => UInt32(idx),
                "label" => "obs_$idx",
                "segments" => segs,
            ))
        end
        Dict{String, Any}(
            "op" => "sync_timeline_state",
            "timeline" => Dict{String, Any}(
                "has_timeline" => true,
                "duration" => Float64(tl.seconds),
                "current_time" => Float64(tl.time[]),
                "playing" => screen.timeline_playing,
                "looping" => screen.timeline_loop,
                "speed" => screen.timeline_speed,
                "channels" => channels,
            ),
        )
    end
    send_msg!(screen.viewer, msg)
    return nothing
end

"""
    attach_timeline!(screen::Screen, plan; playing = false, looping = true, speed = 1.0f0)

Attach a `Grafico.MotionPlan` (or compatible timeline object with `.seconds`, `.time`,
and `.channels`) to `screen` so the editor's bottom timeline scrubber and Play/Pause
controls seek the live figure.
"""
function attach_timeline!(
    screen::Screen,
    plan;
    playing::Bool = false,
    looping::Bool = true,
    speed::Real = 1.0f0,
)
    if !isnothing(screen.timeline_observer)
        try
            Observables.off(screen.timeline_observer)
        catch
        end
        screen.timeline_observer = nothing
    end
    screen.timeline = plan
    screen.timeline_playing = playing
    screen.timeline_loop = looping
    screen.timeline_speed = Float32(max(0.05, speed))
    if !isnothing(plan) && hasproperty(plan, :time)
        weak_scr = WeakRef(screen)
        screen.timeline_observer = on(plan.time) do _
            scr = weak_scr.value
            scr === nothing && return
            scr.syncing_editor[] && return
            flush_updates!(scr)
            sync_timeline_state!(scr)
        end
    end
    sync_timeline_state!(screen)
    return screen
end

"""
    sync_editor_state!(screen; error = screen.last_editor_error)

Send the parts of the Grafico plot drawn by the screen, and its code, to the editor panel of the Rust viewer.
"""
function sync_editor_state!(screen::Screen; error::Union{Nothing, String} = screen.last_editor_error)
    (isnothing(screen.viewer) || !screen.open) && return nothing
    state = _build_editor_snapshot(screen; error)
    send_msg!(screen.viewer, Dict{String, Any}(
        "op" => "sync_editor_state",
        "state" => state,
    ))
    return nothing
end

function _attach_editor_observers!(screen::Screen)
    isempty(screen.editor_observers) || return nothing
    source = _editable_graphic(screen)
    isnothing(source) && return nothing
    weak_scr = WeakRef(screen)
    o = on(source) do _
        scr = weak_scr.value
        scr === nothing && return
        scr.syncing_editor[] && return
        !scr.open && return
        flush_updates!(scr; include_axes = true, include_layout = true, reconcile_tree = false)
        # TODO: hold back the editor and timeline states too while the client applies messages.
        sync_editor_state!(scr)
    end
    push!(screen.editor_observers, o)
    return nothing
end

function _normalize_grid_spans!(gl::Makie.GridLayout)
    isempty(gl.content) && return nothing
    min_r = minimum(c.span.rows.start for c in gl.content)
    min_c = minimum(c.span.cols.start for c in gl.content)
    (min_r == 1 && min_c == 1) && return nothing
    items = [
        (c.content, c.span.rows .- (min_r - 1), c.span.cols .- (min_c - 1))
        for c in copy(gl.content)
    ]
    for c in copy(gl.content)
        Makie.GridLayoutBase.remove_from_gridlayout!(c)
    end
    Makie.GridLayoutBase.trim!(gl)
    for (obj, rs, cs) in items
        gl[rs, cs] = obj
    end
    return nothing
end

function _shift_grid_contents!(gl::Makie.GridLayout, dr::Int, dc::Int)
    isempty(gl.content) && return nothing
    items = [
        (c.content, c.span.rows .+ dr, c.span.cols .+ dc)
        for c in copy(gl.content)
    ]
    for c in copy(gl.content)
        Makie.GridLayoutBase.remove_from_gridlayout!(c)
    end
    Makie.GridLayoutBase.trim!(gl)
    for (obj, rs, cs) in items
        gl[rs, cs] = obj
    end
    return nothing
end

function _move_plain_block!(screen::Screen, fig::Makie.Figure, bid::UInt64, kind_str::String, dock::String, halign::Float32, valign::Float32)
    blk = get(screen.id_to_block, bid, nothing)
    isnothing(blk) && return nothing
    gl = _active_gridlayout(fig)
    gc = blk.layoutobservables.gridcontent[]
    isnothing(gc) || Makie.GridLayoutBase.remove_from_gridlayout!(gc)
    Makie.GridLayoutBase.trim!(gl)
    _normalize_grid_spans!(gl)

    primary_ax = nothing
    for x in fig.content
        if (x isa Makie.Axis || x isa Makie.Axis3) && x !== blk
            tw = hasproperty(x, :tellwidth) ? x.tellwidth[] : true
            th = hasproperty(x, :tellheight) ? x.tellheight[] : true
            if tw || th
                primary_ax = x
                break
            end
            isnothing(primary_ax) && (primary_ax = x)
        end
    end
    ax_gc = isnothing(primary_ax) ? nothing : primary_ax.layoutobservables.gridcontent[]
    ax_rows = isnothing(ax_gc) ? (1:1) : ax_gc.span.rows
    ax_cols = isnothing(ax_gc) ? (1:1) : ax_gc.span.cols
    if isempty(gl.content)
        r_lo, r_hi, c_lo, c_hi = 1, 1, 1, 1
    else
        r_lo = minimum(c.span.rows.start for c in gl.content)
        r_hi = maximum(c.span.rows.stop for c in gl.content)
        c_lo = minimum(c.span.cols.start for c in gl.content)
        c_hi = maximum(c.span.cols.stop for c in gl.content)
    end

    if dock == "inside"
        hasproperty(blk, :orientation) && (blk.orientation = :vertical)
        blk isa Makie.Colorbar && (blk.vertical = true)
        hasproperty(blk, :tellwidth) && (blk.tellwidth = false)
        hasproperty(blk, :tellheight) && (blk.tellheight = false)
        hasproperty(blk, :halign) && (blk.halign = clamp(halign, 0.0f0, 1.0f0))
        hasproperty(blk, :valign) && (blk.valign = clamp(valign, 0.0f0, 1.0f0))
        gl[ax_rows, ax_cols] = blk
    elseif dock == "left"
        _shift_grid_contents!(gl, 0, 1)
        hasproperty(blk, :orientation) && (blk.orientation = :vertical)
        blk isa Makie.Colorbar && (blk.vertical = true)
        hasproperty(blk, :tellwidth) && (blk.tellwidth = true)
        hasproperty(blk, :tellheight) && (blk.tellheight = false)
        hasproperty(blk, :halign) && (blk.halign = :center)
        hasproperty(blk, :valign) && (blk.valign = :center)
        gl[r_lo:r_hi, 1] = blk
    elseif dock == "right"
        hasproperty(blk, :orientation) && (blk.orientation = :vertical)
        blk isa Makie.Colorbar && (blk.vertical = true)
        hasproperty(blk, :tellwidth) && (blk.tellwidth = true)
        hasproperty(blk, :tellheight) && (blk.tellheight = false)
        hasproperty(blk, :halign) && (blk.halign = :center)
        hasproperty(blk, :valign) && (blk.valign = :center)
        gl[r_lo:r_hi, c_hi + 1] = blk
    elseif dock == "top"
        _shift_grid_contents!(gl, 1, 0)
        hasproperty(blk, :tellwidth) && (blk.tellwidth = false)
        hasproperty(blk, :tellheight) && (blk.tellheight = true)
        hasproperty(blk, :orientation) && (blk.orientation = :horizontal)
        blk isa Makie.Colorbar && (blk.vertical = false)
        hasproperty(blk, :halign) && (blk.halign = :center)
        hasproperty(blk, :valign) && (blk.valign = :center)
        gl[1, c_lo:c_hi] = blk
    elseif dock == "bottom"
        hasproperty(blk, :tellwidth) && (blk.tellwidth = false)
        hasproperty(blk, :tellheight) && (blk.tellheight = true)
        hasproperty(blk, :orientation) && (blk.orientation = :horizontal)
        blk isa Makie.Colorbar && (blk.vertical = false)
        hasproperty(blk, :halign) && (blk.halign = :center)
        hasproperty(blk, :valign) && (blk.valign = :center)
        gl[r_hi + 1, c_lo:c_hi] = blk
    end
    Makie.GridLayoutBase.trim!(gl)
    Makie.GridLayoutBase.update!(fig.layout)
    return nothing
end

function _resize_layout_split!(fig::Makie.Figure, is_vert::Bool, idx::Int, share::Float32)
    gl = _active_gridlayout(fig)
    n = size(gl)[is_vert ? 2 : 1]
    1 <= idx < n && _set_split_share!(gl, is_vert, idx, share)
    return nothing
end

_to_string_dict(d::Dict{String, Any}) = d
_to_string_dict(d::AbstractDict) = Dict{String, Any}(string(k) => v for (k, v) in pairs(d))

_handle_editor_command!(screen::Screen, cmd::AbstractDict) =
    _handle_editor_command!(screen, _to_string_dict(cmd))

function _handle_readonly_editor_cmd!(screen::Screen, kind::String, cmd::Dict{String, Any})::Bool
    if kind == "request_custom_tooltip"
        pid = UInt64(cmd["plot_id"])
        idx0 = UInt32(cmd["element_index"])
        pos = cmd["pos"]
        plt = get(screen.id_to_plot, pid, nothing)
        text = ""
        if !isnothing(plt) && haskey(plt, :inspector_label)
            fn = plt.inspector_label[]
            if fn !== Makie.automatic
                try
                    pt = GeometryBasics.Point3f(Float32(pos[1]), Float32(pos[2]), Float32(pos[3]))
                    text = string(fn(plt, Int(idx0) + 1, pt))
                catch
                end
            end
        end
        if !isempty(text) && !isnothing(screen.viewer) && screen.open
            send_msg!(screen.viewer, Dict{String, Any}(
                "op" => "inspector_tooltip_reply",
                "plot_id" => pid,
                "element_index" => idx0,
                "text" => text,
            ))
        end
        return true
    elseif kind == "request_code"
        screen.editor_include_imports = Bool(get(cmd, "include_imports", false))
        screen.editor_include_figure = Bool(get(cmd, "include_figure", false))
        snap = _build_editor_snapshot(screen)
        if !isnothing(screen.viewer) && screen.open
            send_msg!(screen.viewer, Dict{String, Any}(
                "op" => "code_export_reply",
                "code" => snap["code"],
                "include_imports" => screen.editor_include_imports,
                "include_figure" => screen.editor_include_figure,
            ))
        end
        return true
    end
    return false
end

function _handle_common_editor_cmd!(screen::Screen, kind::String, cmd::Dict{String, Any})::Symbol
    if kind == "set_axis_attr"
        aid = UInt64(cmd["axis_id"])
        ax = get(screen.id_to_axis, aid, nothing)
        isnothing(ax) && return :noop
        key = Symbol(cmd["key"])
        val = _eval_wgpu_expr(string(cmd["expr"]))
        if key === :limits
            ax.limits[] = val
        elseif key === :xscale || key === :yscale
            prev_xs = ax.xscale[]
            prev_ys = ax.yscale[]
            prev_tf = ax.scene.transformation.transform_func[]
            prev_fl = ax.finallimits[]
            prev_tl = ax.targetlimits[]
            try
                setproperty!(ax, key, val)
            catch err
                ax.xscale.val = prev_xs
                ax.yscale.val = prev_ys
                ax.scene.transformation.transform_func[] = prev_tf
                ax.targetlimits.val = prev_tl
                ax.finallimits[] = prev_fl
                @lock screen.sync_lock begin
                    push!(screen.dirty_scenes, ax.scene)
                    push!(screen.dirty_axes, ax)
                    for p in ax.scene.plots
                        p isa Makie.ComputePlots && push!(screen.dirty_plots, (ax.scene, p))
                    end
                end
                flush_updates!(screen; include_axes = true)
                rethrow(err)
            end
        else
            setproperty!(ax, key, val)
        end
        return :flush_axes
    elseif kind == "set_plot_attr"
        pid = UInt64(cmd["plot_id"])
        plt = get(screen.id_to_plot, pid, nothing)
        isnothing(plt) && return :noop
        key = Symbol(cmd["key"])
        val = _eval_wgpu_expr(string(cmd["expr"]))
        setproperty!(plt, key, val)
        sc = Makie.parent_scene(plt)
        !isnothing(sc) && @lock screen.sync_lock push!(screen.dirty_plots, (sc, plt))
        return :flush_plots
    elseif kind == "resize_layout_split"
        # A plot made by `@plot` keeps the sizes in its `layout` line, which the Grafico commands write.
        isnothing(_editable_graphic(screen)) || return :unhandled
        fig = screen.figure
        if !isnothing(fig)
            _resize_layout_split!(fig, Bool(cmd["is_vertical"]), Int(cmd["index"]), Float32(cmd["share"]))
        end
        return :flush_layout
    elseif kind == "move_block"
        # A legend or a colorbar of a plot made by `@plot` moves by its `legend` or `colorbar` line.
        bkind = string(cmd["kind"])
        _editable_graphic(screen) === nothing || !(bkind in ("legend", "colorbar")) || return :unhandled
        isnothing(screen.figure) || _move_plain_block!(screen, screen.figure, UInt64(cmd["block_id"]), bkind,
            string(cmd["dock_position"]), Float32(cmd["halign"]), Float32(cmd["valign"]))
        return :flush_layout
    elseif kind == "timeline_seek"
        tl = screen.timeline
        if !isnothing(tl)
            t = clamp(Float64(cmd["time"]), 0.0, Float64(tl.seconds))
            G_tl = parentmodule(typeof(tl))
            G_tl.seek!(tl, t)
            return :flush_timeline
        end
        return :noop
    elseif kind == "timeline_set_playing"
        screen.timeline_playing = Bool(cmd["playing"])
        sync_timeline_state!(screen)
        return :noop
    elseif kind == "timeline_set_loop"
        screen.timeline_loop = Bool(cmd["looping"])
        sync_timeline_state!(screen)
        return :noop
    elseif kind == "timeline_export_html"
        out_path = string(cmd["path"])
        fps = max(1, Int(get(cmd, "framerate", 30)))
        # Grafico writes the page; this screen's figure moves through the attached timeline in it.
        # TODO: not yet tried from the editor's button.
        if !isnothing(screen.figure) && !isnothing(screen.timeline)
            Makie.record(screen.figure, out_path, screen.timeline; framerate = fps)
        end
        return :noop
    elseif kind == "compose_equalize_splits" && !isnothing(screen.figure)
        gl = _active_gridlayout(screen.figure)
        nrows, ncols = size(gl)
        for c in 1:ncols
            Makie.colsize!(gl, c, Makie.Auto())
        end
        for r in 1:nrows
            Makie.rowsize!(gl, r, Makie.Auto())
        end
        Makie.GridLayoutBase.update!(screen.figure.layout)
        return :flush_layout
    elseif kind == "compose_swap_panels" && !isnothing(screen.figure)
        fig = screen.figure
        panels = [blk for blk in fig.content if blk isa Makie.Axis || blk isa Makie.Axis3]
        ia = Int(cmd["a_index"]) + 1
        ib = Int(cmd["b_index"]) + 1
        if 1 <= ia <= length(panels) && 1 <= ib <= length(panels) && ia != ib
            ba, bb = panels[ia], panels[ib]
            ga = ba.layoutobservables.gridcontent[]
            gb = bb.layoutobservables.gridcontent[]
            if !isnothing(ga) && !isnothing(gb) && ga.parent === gb.parent
                gl_parent = ga.parent
                ra, ca = ga.span.rows, ga.span.cols
                rb, cb = gb.span.rows, gb.span.cols
                Makie.GridLayoutBase.remove_from_gridlayout!(ga)
                Makie.GridLayoutBase.remove_from_gridlayout!(gb)
                gl_parent[rb, cb] = ba
                gl_parent[ra, ca] = bb
                Makie.GridLayoutBase.trim!(gl_parent)
                Makie.GridLayoutBase.update!(fig.layout)
            end
        end
        return :flush_layout
    end
    return :unhandled
end

function _handle_plain_editor_cmd!(screen::Screen, kind::String, cmd::Dict{String, Any})
    if kind == "set_layout_attr" && !isnothing(screen.figure)
        gl = _active_gridlayout(screen.figure)
        lk = Symbol(cmd["key"])
        val = _eval_wgpu_expr(string(cmd["expr"]))
        lk === :colgaps && Makie.colgap!(gl, Float32(val))
        lk === :rowgaps && Makie.rowgap!(gl, Float32(val))
    end
    return nothing
end

# The plot after the editor command `cmd`, such as `{"cmd": "set_visual", "layer_id": 2, "key":
# "color", "expr": ":red"}`. A `layer_id` or an `id` is the place of a line among the lines of the
# plot, a `layer_id` after them is a named line, such as `f = fit(...)`, and a `layer_id` of `nothing`
# or 0 is the header.
function _edited_graphic(screen::Screen, G::Module, plot, kind::String, cmd::Dict{String, Any})
    value(key) = _eval_editor(G, string(cmd[key]))
    function line()
        (cmd["layer_id"] === nothing || cmd["layer_id"] == 0) && return nothing
        id = Int(cmd["layer_id"])
        return id > length(plot.lines) ? first(plot.steps[id - length(plot.lines)]) : id
    end
    key() = Symbol(cmd["key"])
    floats(v) = v === nothing ? nothing : Tuple(round(Float64(x); sigdigits = 5) for x in v)
    if kind == "set_visual"
        return G.set_visual(plot, line(), key(), value("expr"))
    elseif kind == "remove_visual"
        return G.set_visual(plot, line(), key(), nothing)
    elseif kind == "set_layer_visible"
        return G.set_visible(plot, line(), Bool(cmd["visible"]))
    elseif kind == "set_layer_plottype"
        return G.set_plottype(plot, line(), value("plottype_expr"))
    elseif kind == "add_layer"
        return G.add_line(plot, G.visual(value("plottype_expr")))
    elseif kind == "remove_layer"
        return G.remove_line(plot, line())
    elseif kind == "move_layer"
        return G.move_line(plot, line(), Int(cmd["delta"]))
    elseif kind in ("set_mapping", "remove_mapping")
        ## A mapping such as `:V => log10 => "V (log)"`: the value, its function and its label.
        parts = kind == "remove_mapping" ? String[] : String[string(cmd["value_expr"])]
        isempty(parts) || get(cmd, "transform_expr", nothing) === nothing || push!(parts, string(cmd["transform_expr"]))
        isempty(parts) || get(cmd, "label", nothing) === nothing || push!(parts, repr(string(cmd["label"])))
        mapped = isempty(parts) ? nothing : _eval_mapped(G, join(parts, " => "))
        return G.set_mapping(plot, line(), Symbol(cmd["role"]), mapped)
    elseif kind == "set_analysis"
        return G.set_analysis(plot, line(), cmd["analysis_expr"] === nothing ? nothing : _eval_line(G, string(cmd["analysis_expr"])))
    elseif kind == "set_scale"
        return G.set_scale(plot, Symbol(cmd["role"]), key(), value("expr"))
    elseif kind == "remove_scale"
        role = Symbol(cmd["role"])
        keys = cmd["key"] === nothing ? [k for (r, settings) in plot.scales if r === role for k in Base.keys(settings)] : [key()]
        return foldl((p, k) -> G.set_scale(p, role, k, nothing), keys; init = plot)
    elseif kind == "set_coord"
        return G.set_coord(plot, key(), value("expr"))
    elseif kind == "set_legend"
        return G.set_legend(plot, key(), value("expr"))
    elseif kind == "remove_legend"
        return G.set_legend(plot, key(), nothing)
    elseif kind == "set_theme"
        base = cmd["base"] === nothing ? nothing : Symbol(cmd["base"])
        cmd["key"] === nothing && return G.set_theme(plot; base)
        return G.set_theme(plot; base, key = key(), value = cmd["expr"] === nothing ? nothing : value("expr"))
    elseif kind == "set_inspector"
        return G.set_inspector(plot, G.inspector(Symbol.(cmd["fields"])...; show = Bool(cmd["show"]),
            title = cmd["title"], show_coords = Bool(cmd["show_coords"]), digits = Int(cmd["digits"])))
    elseif kind == "add_mark"
        return G.add_line(plot, value("code"))
    elseif kind == "set_mark"
        return G.set_line(plot, Int(cmd["id"]), value("code"))
    elseif kind == "move_mark"
        coord(v) = v === nothing ? nothing : Float64(v)
        relative = get(cmd, "relative", nothing)
        unit = relative === nothing ? nothing : relative ? :relative : :data
        id = Int(cmd["id"])
        moved = G.move_mark(plot.lines[id].layers.layer, Symbol(cmd["handle"]), coord(cmd["x"]), coord(cmd["y"]); unit)
        return G.set_line(plot, id, moved)
    elseif kind == "add_inset"
        settings = (; bbox = floats(cmd["bbox"]), xlimits = floats(get(cmd, "xlimits", nothing)), ylimits = floats(get(cmd, "ylimits", nothing)))
        return G.add_inset(plot, G.inset(; (k => v for (k, v) in pairs(settings) if v !== nothing)...))
    elseif kind == "set_inset_attr"
        return G.set_inset(plot, Int(cmd["id"]), key(), value("expr"))
    elseif kind == "move_inset"
        return G.set_inset(plot, Int(cmd["id"]), :bbox, floats(cmd["bbox"]))
    elseif kind == "remove_inset"
        return G.remove_inset(plot, Int(cmd["id"]))
    elseif kind == "set_layout_attr"
        return G.set_layout(plot, key(), value("expr"))
    elseif kind == "resize_layout_split"
        is_vert = Bool(cmd["is_vertical"])
        sizes = _split_sizes(_active_gridlayout(screen.figure), is_vert, Int(cmd["index"]), Float32(cmd["share"]))
        return G.set_layout(plot, is_vert ? :colsizes : :rowsizes, sizes)
    elseif kind == "set_colorbar_attr"
        return G.set_colorbar(plot, key(), value("expr"))
    elseif kind == "move_block" && cmd["kind"] == "legend"
        dock = Symbol(cmd["dock_position"])
        plot = G.set_legend(plot, :position, dock)
        dock === :inside || return plot
        return G.set_legend(G.set_legend(plot, :halign, Float64(cmd["halign"])), :valign, Float64(cmd["valign"]))
    elseif kind == "move_block" && cmd["kind"] == "colorbar"
        return G.set_colorbar(plot, :position, Symbol(cmd["dock_position"]))
    end
    return plot
end

function _handle_editor_command!(screen::Screen, cmd::Dict{String, Any})
    kind = string(get(cmd, "cmd", ""))
    _handle_readonly_editor_cmd!(screen, kind, cmd) && return nothing

    screen.syncing_editor[] = true
    prev_defer = screen.defer_flush[]
    screen.defer_flush[] = true
    try
        screen.last_editor_error = nothing
        status = _handle_common_editor_cmd!(screen, kind, cmd)
        if status === :noop
            return nothing
        elseif status === :flush_timeline
            screen.defer_flush[] = prev_defer
            flush_updates!(screen; include_axes = true)
            sync_timeline_state!(screen)
            return nothing
        elseif status === :flush_axes || status === :flush_plots || status === :flush_layout
            screen.defer_flush[] = prev_defer
            flush_updates!(screen; include_axes = (status !== :flush_plots), include_layout = (status === :flush_layout))
            sync_editor_state!(screen)
            return nothing
        end

        source = _editable_graphic(screen)
        if isnothing(source)
            _handle_plain_editor_cmd!(screen, kind, cmd)
            screen.defer_flush[] = prev_defer
            flush_updates!(screen; include_axes = true, include_layout = true)
            sync_editor_state!(screen)
            return nothing
        end

        ## The figure draws the new plot; a plot that fails to draw gives way to the one before.
        old = source[]
        edited = _edited_graphic(screen, _grafico(source), old, kind, cmd)
        try
            source[] = edited
        catch
            source[] = old
            rethrow()
        end
        # TODO: an edit of one attribute, such as a drag of a mark, flushes every axis and the layout.
        screen.defer_flush[] = prev_defer
        flush_updates!(screen; include_axes = true, include_layout = true)
        sync_editor_state!(screen)
    catch err
        screen.defer_flush[] = prev_defer
        screen.last_editor_error = sprint(showerror, err)
        sync_editor_state!(screen; error = screen.last_editor_error)
    finally
        screen.defer_flush[] = prev_defer
        screen.syncing_editor[] = false
    end
    return nothing
end
