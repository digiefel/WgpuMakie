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

# The value of the code typed in the GUI, with the names of Makie and Grafico. A name defined in
# neither, such as the curve of a fit, comes from `Main`.
_eval_editor(G::Module, text::AbstractString) = G.evaluate_code(text)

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
    ## One position alone is y, as in `lines(ys)` and as `set_mapping` names it.
    # TODO: name the positions as `signatures` of the plot type does: `Hist` takes x alone.
    places = length(layer.positional) == 1 ? (:y,) : G.POSITIONAL_ROLES
    roles = Tuple{Symbol, Any}[(role, v) for (role, v) in zip(places, layer.positional) if v !== nothing]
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
    analysis = String[G.code(step) for step in analyses]
    line.result === nothing || pushfirst!(analysis, string(line.result))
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
        "code" => G.code(line),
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

# The table of the plot's data: that of the header, or else of its first line with data, or else the
# first values of each path of the input that the figure draws, such as `data.V` of the items of a
# workspace.
function _plot_table(G::Module, plot, fig)
    for layer in (plot.header, (line.layers.layer for line in plot.lines)...)
        layer isa G.Layer && layer.data isa G.Columns && return layer.data.columns
    end
    input = G.graphic_input(fig)
    return input === nothing ? nothing : G.sample_columns(input)
end

# Each column of the plot's data with its kind and its first few distinct values, for the
# editor's column picker. Reads at most 200 rows of each column.
function _editor_columns(G::Module, table)
    out = Any[]
    table === nothing && return out
    cols = G.Tables.columns(table)
    for name in sort!(String[string(name) for name in G.Tables.columnnames(cols)])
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

# The settings of the block `block`, `:Legend` or `:Colorbar`, in the theme of a plot.
_theme_settings(plot, block::Symbol) = plot.theme === nothing ? (;) : get(plot.theme.settings, block, (;))

# The plot with the setting `key` of the scale of `role`: `Axes` holds those of the axes, and `Scales`
# those of the other roles.
# TODO: change the settings of a second y axis, such as `y2`, too.
_set_scale(G::Module, plot, role::Symbol, key::Symbol, value) =
    role in (:x, :y, :z) ? G.set_axes(plot, Symbol(role, key), value) : G.set_scale(plot, role, key, value)

function _build_editor_snapshot(screen::Screen; error::Union{Nothing, String} = screen.last_editor_error)
    source = _editable_graphic(screen)
    if source !== nothing
        plot = source[]
        G = _grafico(source)
        n = length(plot.lines)
        layers = Any[_layer_entry(G, id, nothing, line.layers, line.drawn, plot.header)
            for (id, line) in enumerate(plot.lines) if !(line.layers.layer isa G.AbstractMark)]
        append!(layers, [_layer_entry(G, n + k, name, line, true, plot.header) for (k, (name, line)) in enumerate(plot.steps)])
        ## The panel shows the scale, the direction and the limits of an axis with the coordinates, and its
        ## other settings, such as the label, with the scales of the other roles.
        coords = Any[]
        scales = Any[Any[string(role), _entries(G, settings)] for (role, settings) in plot.scales]
        for step in plot.axes, (k, v) in pairs(step)
            if v isa NamedTuple
                shown = [sk => sv for (sk, sv) in pairs(v) if k in (:x, :y) && sk in (:scale, :reversed, :limits)]
                append!(coords, [Any[string(k, sk), _entry(G, sv)] for (sk, sv) in shown])
                others = Base.structdiff(v, (; shown...))
                isempty(others) || push!(scales, Any[string(k), _entries(G, others)])
            else
                push!(coords, Any[string(k), _entry(G, v)])
            end
        end
        theme = plot.theme === nothing ? nothing : Dict{String, Any}(
            "base" => plot.theme.base === nothing ? nothing : string(plot.theme.base),
            "settings" => _entries(G, plot.theme.settings))
        ins = plot.inspector
        inspector = ins === nothing ? nothing : Dict{String, Any}(
            "show" => ins.show, "title" => ins.title, "fields" => String[string(f) for f in ins.fields],
            "show_coords" => ins.show_coords, "digits" => UInt32(ins.digits), "has_callback" => ins.callback !== nothing)
        table = _plot_table(G, plot, screen.figure)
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
            "scales" => scales,
            "coords" => coords,
            "legend" => [_entries(G, _theme_settings(plot, :Legend)); _entries(G, plot.texts)],
            "theme" => theme,
            "inspector" => inspector,
            "marks" => _serialize_marks(G, plot, _primary_axis_id(screen)),
            "insets" => _serialize_insets(G, plot),
            "layout_settings" => plot.layout === nothing ? Any[] : _entries(G, plot.layout.settings),
            "colorbar" => _entries(G, _theme_settings(plot, :Colorbar)),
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
        "marks" => _serialize_annotations(screen),
        "insets" => Any[],
        "layout_settings" => Any[],
        "colorbar" => Any[],
        "code" => readonly_code,
        "error" => error,
    )
end

"""
    sync_editor_state!(screen; error = screen.last_editor_error)

Send the parts of the Grafico plot drawn by the screen, and its code, to the editor panel of the Rust
viewer and to the panels that [`plot_editor`](@ref) made.
"""
function sync_editor_state!(screen::Screen; error::Union{Nothing, String} = screen.last_editor_error)
    (isnothing(screen.viewer) || !screen.open) && return nothing
    state = _build_editor_snapshot(screen; error)
    send_msg!(screen.viewer, Dict{String, Any}(
        "op" => "sync_editor_state",
        "state" => state,
    ))
    screen.editor_state[] = state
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
        ## Undo would bring back a plot without this change.
        empty!(scr.history)
        !scr.open && return
        flush_updates!(scr; include_axes = true, include_layout = true, reconcile_tree = false)
        # TODO: hold back the editor state too while the client applies messages.
        sync_editor_state!(scr)
    end
    push!(screen.editor_observers, o)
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
    elseif kind == "preview_layout"
        if !isnothing(screen.viewer) && screen.open
            send_msg!(screen.viewer, Dict{String, Any}(
                "op" => "layout_preview",
                "seq" => cmd["seq"],
                "layouts" => [_preview_boxes(screen, change) for change in cmd["changes"]],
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
        sync_editor_state!(screen)
        return true
    end
    return false
end

# The axis with the id `id`, or `nothing` if the figure no longer has it.
function _find_axis(screen::Screen, id)
    id = UInt64(id)
    axis = get(screen.id_to_axis, id, nothing)
    (axis === nothing && screen.figure !== nothing) || return axis
    i = findfirst(block -> block isa Makie.AbstractAxis && objectid(block) == id, screen.figure.content)
    return i === nothing ? nothing : screen.figure.content[i]
end

function _set_axis_attr!(screen::Screen, ax, key::Symbol, val)
    if key === :limits
        ax.limits[] = val
    elseif ax isa Makie.Axis && (key === :xscale || key === :yscale)
        prev_xs = ax.xscale[]
        prev_ys = ax.yscale[]
        prev_tf = ax.scene.transformation.transform_func[]
        prev_fl = ax.finallimits[]
        prev_tl = ax.targetlimits[]
        try
            setproperty!(ax, key, val)
        catch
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
            rethrow()
        end
    else
        setproperty!(ax, key, val)
    end
    return nothing
end

function _set_plot_attr!(screen::Screen, plot, key::Symbol, value)
    setproperty!(plot, key, value)
    sc = Makie.parent_scene(plot)
    isnothing(sc) || @lock screen.sync_lock push!(screen.dirty_plots, (sc, plot))
    return nothing
end

# Give the figure the layout `saved`, which holds the same blocks.
function _restore_layout!(screen::Screen, saved)
    blocks(a) = Set(objectid(c.content) for g in _grids(a) for c in g.cells if !(c.content isa Arrangement))
    blocks(saved) == blocks(arrangement(screen.figure.layout)) ||
        error("The figure has gained or lost blocks since this change of its layout.")
    apply_layout!(saved)
    return nothing
end

function _handle_common_editor_cmd!(screen::Screen, kind::String, cmd::Dict{String, Any})::Symbol
    if kind == "set_axis_attr"
        ax = _find_axis(screen, cmd["axis_id"])
        isnothing(ax) && return :noop
        _set_axis_attr!(screen, ax, Symbol(cmd["key"]), _eval_wgpu_expr(string(cmd["expr"])))
        return :flush_axes
    elseif kind == "set_plot_attr"
        plt = get(screen.id_to_plot, UInt64(cmd["plot_id"]), nothing)
        isnothing(plt) && return :noop
        _set_plot_attr!(screen, plt, Symbol(cmd["key"]), _eval_wgpu_expr(string(cmd["expr"])))
        return :flush_plots
    elseif kind == "change_layout" && isnothing(_editable_graphic(screen))
        # TODO: a figure that combines several plots made by `@plot` has no code for its layout, so its
        # next update can undo this change.
        screen.saved_layouts[UInt64(cmd["undo_id"])] = arrangement(screen.figure.layout)
        root = arrangement(screen.figure.layout)
        change_layout!(root, screen, cmd["change"])
        apply_layout!(root)
        return :flush_layout
    elseif kind == "restore_layout" && isnothing(_editable_graphic(screen))
        # Undo and redo in the viewer's editor: exchange the layout of the figure and the saved one.
        before = arrangement(screen.figure.layout)
        _restore_layout!(screen, screen.saved_layouts[UInt64(cmd["undo_id"])])
        screen.saved_layouts[UInt64(cmd["undo_id"])] = before
        return :flush_layout
    elseif kind in ("undo", "redo")
        (; done, undone) = screen.history
        from, to = kind == "undo" ? (done, undone) : (undone, done)
        isempty(from) && return :noop
        exchange_last!(from, to)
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
    else
        _edit_annotations!(screen, kind, cmd)
    end
    return nothing
end

# The plot after a change of its layout, read from the arrangement that its preview shows.
function _change_grafico_layout(screen::Screen, G::Module, plot, change)
    root = arrangement(screen.figure.layout)
    change_layout!(root, screen, change)
    if change["kind"] == "resize_split"
        dim = Bool(change["is_vertical"]) ? COLS : ROWS
        sizes = _find_grid(root, _active_gridlayout(screen.figure)).sizes[dim]
        return G.set_layout(plot, dim == COLS ? :colsizes : :rowsizes, sizes)
    end
    blk = screen.id_to_block[UInt64(change["block_id"])]
    _, cell = _find(root, blk)
    s = cell.settings
    if blk isa Makie.AbstractAxis
        ## The figure has an axis for each visible inset, in the order of the plot.
        shown = [b for b in screen.figure.content if b isa Makie.AbstractAxis && !isnothing(_find(root, b)[2].parent)]
        index = findall(ins -> ins.visible, plot.insets)[findfirst(==(blk), shown)]
        side(size, align) = (start = align * (1 - size); (start, start + size))
        bbox = round.((side(s[:width].x, s[:halign])..., side(s[:height].x, s[:valign])...); digits = 4)
        return G.set_inset(plot, index, :bbox, bbox)
    elseif blk isa Makie.Colorbar
        return G.set_theme(plot, :Colorbar, :position, _grafico_side(root, blk))
    end
    position = _grafico_side(root, blk)
    plot = G.set_theme(plot, :Legend, :position, position)
    position === :inside || return plot
    return G.set_theme(G.set_theme(plot, :Legend, :halign, s[:halign]), :Legend, :valign, s[:valign])
end

# The plot with the setting `key` of its legend. A role such as `:color` sets the text of its entries.
_set_legend(G::Module, plot, key::Symbol, value) =
    key in (:color, :marker, :linestyle, :markersize, :linewidth) ? G.set_scale(plot, key, :labels, value) :
        G.set_theme(plot, :Legend, key, value)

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
        return _set_scale(G, plot, Symbol(cmd["role"]), key(), value("expr"))
    elseif kind == "remove_scale"
        role = Symbol(cmd["role"])
        cmd["key"] === nothing || return _set_scale(G, plot, role, key(), nothing)
        role in (:x, :y, :z) && return G.set_axes(plot, role, nothing)
        keys = [k for (r, settings) in plot.scales if r === role for k in Base.keys(settings)]
        return foldl((p, k) -> G.set_scale(p, role, k, nothing), keys; init = plot)
    elseif kind == "set_coord"
        return G.set_axes(plot, key(), value("expr"))
    elseif kind == "set_legend"
        return _set_legend(G, plot, key(), value("expr"))
    elseif kind == "remove_legend"
        return _set_legend(G, plot, key(), nothing)
    elseif kind == "set_theme"
        base = cmd["base"] === nothing ? nothing : Symbol(cmd["base"])
        cmd["key"] === nothing && return G.set_theme(plot; base)
        return G.set_theme(plot; base, key = key(), value = cmd["expr"] === nothing ? nothing : value("expr"))
    elseif kind == "set_inspector"
        return G.set_inspector(plot, G.Inspector(Symbol.(cmd["fields"])...; show = Bool(cmd["show"]),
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
    elseif kind == "remove_inset"
        return G.remove_inset(plot, Int(cmd["id"]))
    elseif kind == "set_layout_attr"
        return G.set_layout(plot, key(), value("expr"))
    elseif kind == "set_colorbar_attr"
        return G.set_theme(plot, :Colorbar, key(), value("expr"))
    elseif kind == "change_layout"
        screen.saved_layouts[UInt64(cmd["undo_id"])] = plot
        return _change_grafico_layout(screen, G, plot, cmd["change"])
    elseif kind == "restore_layout"
        saved = screen.saved_layouts[UInt64(cmd["undo_id"])]
        screen.saved_layouts[UInt64(cmd["undo_id"])] = plot
        return saved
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
        source = _editable_graphic(screen)
        exchange! = kind in ("undo", "redo") ? nothing :
            source === nothing || kind in ("set_axis_attr", "set_plot_attr") ? plain_exchange(screen, kind, cmd) :
            exchange(() -> source[], plot -> source[] = plot, source[])
        save!() = isnothing(exchange!) || save_edit!(screen.history, _editor_command_coalesce_key(cmd), exchange!)
        status = _handle_common_editor_cmd!(screen, kind, cmd)
        if status === :noop
            return nothing
        elseif status === :flush_axes || status === :flush_plots || status === :flush_layout
            save!()
            screen.defer_flush[] = prev_defer
            flush_updates!(screen; include_axes = (status !== :flush_plots), include_layout = (status === :flush_layout))
            sync_editor_state!(screen)
            return nothing
        end

        if isnothing(source)
            _handle_plain_editor_cmd!(screen, kind, cmd)
            save!()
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
        save!()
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

"""
    WgpuMakie.undo!(figure) -> Bool
    WgpuMakie.redo!(figure) -> Bool

Undo the last edit that the plot editor made in a displayed figure, or redo the last one that was
undone. Returns `false` if there is none. When code changes the plot of a Grafico figure, the edits
before that change can no longer be undone.
"""
undo!(target) = _run_history!(target, "undo")
@doc (@doc undo!) redo!(target) = _run_history!(target, "redo")

function _run_history!(target, kind)
    screen = _screen_of(target)
    edits = kind == "undo" ? screen.history.done : screen.history.undone
    isempty(edits) && return false
    @lock FIGURE_LOCK _handle_editor_command!(screen, Dict{String, Any}("cmd" => kind))
    screen.last_editor_error === nothing || error(screen.last_editor_error)
    return true
end

_screen_of(screen::Screen) = screen
_screen_of(figure::Union{Makie.Figure, Makie.FigureAxisPlot}) = _screen_of(Makie.get_scene(figure))
function _screen_of(scene::Scene)
    screen = Makie.getscreen(scene)
    screen isa Screen || throw(ArgumentError("Display the figure with WgpuMakie first."))
    return screen
end
