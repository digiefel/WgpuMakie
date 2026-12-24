# The editor of a figure. Grafico makes it, and its docstring of `FigureEditor` says what it does. The
# window passes on what the user does in it, and shows what the editor answers:
#
#     viewer ── "editor_command" ──▶ _handle_editor_command! ── editor(command) ──▶ the figure changes
#     viewer ◀── "sync_editor_state" ── sync_editor_state! ◀── editor.state ◀── and so does the state
#
# A figure made by `Figure(plot)` has an editor, and any other figure has one after
# `Grafico.editor(figure)`. WgpuMakie finds it in the attributes of the figure, so it needs no Grafico.

function _editor(screen)
    (; figure) = screen
    (figure === nothing || !haskey(figure.attributes, :figure_editor)) && return nothing
    return figure.attributes[:figure_editor][]
end

# What the editor in the window shows for a figure without an editor.
const NO_EDITOR_STATE = Dict{String, Any}(
    "revision" => UInt64(0), "has_grafico" => false, "available_columns" => String[], "header_data_expr" => nothing,
    "header_mapping" => Any[], "layers" => Any[], "scales" => Any[], "coords" => Any[], "legend" => Any[], "theme" => nothing,
    "inspector" => nothing, "marks" => Any[], "insets" => Any[], "layout_settings" => Any[], "colorbar" => Any[], "code" => "",
    "error" => "To edit this figure, call `Grafico.editor(figure)`.",
)

"Send the state of the figure's editor to the editor in the viewer."
function sync_editor_state!(screen::Screen, state)
    (isnothing(screen.viewer) || !screen.open) && return nothing
    send_msg!(screen.viewer, Dict{String, Any}("op" => "sync_editor_state", "state" => state))
    return nothing
end

# Show the state of the figure's editor now, and after each edit and each change of the plot from code.
function _follow_editor!(screen::Screen)
    foreach(Observables.off, screen.editor_observers)
    empty!(screen.editor_observers)
    editor = _editor(screen)
    editor === nothing && return sync_editor_state!(screen, NO_EDITOR_STATE)
    weak = WeakRef(screen)
    push!(screen.editor_observers, on(editor.state) do _
        screen = weak.value
        ## `_handle_editor_command!` sends the changes itself.
        (screen === nothing || !screen.open || screen.running_command[]) || _show_edit!(screen, editor)
    end)
    return sync_editor_state!(screen, editor(Dict{String, Any}("cmd" => "read_state")))
end

_reply!(screen, message) = isnothing(screen.viewer) || !screen.open || send_msg!(screen.viewer, message)

function _handle_editor_command!(screen::Screen, command::AbstractDict)
    kind = string(get(command, "cmd", ""))
    kind == "request_custom_tooltip" && return _reply_tooltip!(screen, command)
    editor = _editor(screen)
    editor === nothing && return sync_editor_state!(screen, NO_EDITOR_STATE)
    ## The figure can have got its editor after its display.
    isempty(screen.editor_observers) && _follow_editor!(screen)
    if kind == "preview_layout"
        _reply!(screen, Dict{String, Any}("op" => "layout_preview", "seq" => command["seq"], "layouts" => editor(command)))
        return nothing
    end

    answer = nothing
    deferred, screen.defer_flush[] = screen.defer_flush[], true
    screen.running_command[] = true
    try
        answer = editor(command)
    finally
        screen.defer_flush[] = deferred
        screen.running_command[] = false
    end
    kind == "request_code" || return _show_edit!(screen, editor)
    _reply!(screen, Dict{String, Any}(
        "op" => "code_export_reply", "code" => answer,
        "include_imports" => editor.include_imports, "include_figure" => editor.include_figure,
    ))
    return sync_editor_state!(screen, editor.state[])
end

# Send what the edit changed in the figure, and then the state of the editor.
function _show_edit!(screen::Screen, editor)
    ## An edit that failed can have changed values without telling anyone, and put them back.
    isnothing(editor.error) || _mark_all_changed!(screen)
    # TODO: an edit of one attribute, such as a drag of a mark, flushes every axis and the layout.
    flush_updates!(screen; include_axes = true, include_layout = true)
    # TODO: hold back the editor state too while the client applies messages.
    return sync_editor_state!(screen, editor.state[])
end

function _mark_all_changed!(screen::Screen)
    @lock screen.sync_lock begin
        union!(screen.dirty_scenes, values(screen.id_to_scene))
        union!(screen.dirty_axes, values(screen.id_to_axis))
        for plot in values(screen.id_to_plot)
            scene = Makie.parent_scene(plot)
            isnothing(scene) || push!(screen.dirty_plots, (scene, plot))
        end
    end
    return
end

# Answer with the text that the `inspector_label` of a plot gives for one of its elements.
function _reply_tooltip!(screen::Screen, command)
    index = UInt32(command["element_index"])
    plot = get(screen.id_to_plot, UInt64(command["plot_id"]), nothing)
    (isnothing(plot) || !haskey(plot, :inspector_label)) && return nothing
    label = plot.inspector_label[]
    label === Makie.automatic && return nothing
    text = try
        string(label(plot, Int(index) + 1, GeometryBasics.Point3f(command["pos"]...)))
    catch
        ""
    end
    isempty(text) || _reply!(screen, Dict{String, Any}(
        "op" => "inspector_tooltip_reply", "plot_id" => UInt64(command["plot_id"]), "element_index" => index, "text" => text,
    ))
    return nothing
end

# The setting that a command from the viewer changes, or `nothing`.
function _edited_setting(screen::Screen, command)
    editor = _editor(screen)
    return editor === nothing ? nothing : editor(Dict{String, Any}("cmd" => "edited_setting", "command" => command))
end

# ── The blocks of the figure ──

_block_bbox_px(block) = (box = block.layoutobservables.computedbbox[]; Float32[minimum(box)..., widths(box)...])

_block_kind(::Makie.Axis3) = "axis3"
_block_kind(::Makie.AbstractAxis) = "axis"
_block_kind(::Makie.Legend) = "legend"
_block_kind(::Makie.Colorbar) = "colorbar"
_block_kind(::Makie.Label) = "label"
_block_kind(block) = nothing

_is_vertical(legend::Makie.Legend) = legend.orientation[] === :vertical
_is_vertical(colorbar::Makie.Colorbar) = colorbar.vertical[]
_is_vertical(label::Makie.Label) = !iszero(label.rotation[])
_is_vertical(block) = false

# The blocks of the figure, and which of them the user can move, as the editor says.
function _extract_layout_meta(screen, figure::Makie.Figure)
    editor = _editor(screen)
    handles = editor === nothing ? Dict("movable" => (), "parents" => Dict(), "splits" => Any[]) :
        editor(Dict{String, Any}("cmd" => "layout_handles"))
    blocks = Dict{String, Any}[]
    for block in figure.content
        kind = _block_kind(block)
        isnothing(kind) && continue
        id = UInt64(objectid(block))
        parent = get(handles["parents"], id, nothing)
        push!(blocks, Dict{String, Any}(
            "block_id" => id,
            "kind" => kind == "axis" && !isnothing(parent) ? "inset" : kind,
            "bbox_px" => _block_bbox_px(block),
            "parent_id" => parent,
            "scene_id" => block isa Makie.AbstractAxis ? UInt64(objectid(block.scene)) : nothing,
            "is_vertical" => _is_vertical(block),
            "movable" => id in handles["movable"],
        ))
    end
    return Dict{String, Any}(
        "figure_size" => Float32[max.(1, Base.size(figure.scene))...],
        "blocks" => blocks,
        "splits" => handles["splits"],
    )
end

# ── The panel ──

# Makie's `events(fig).scroll` gives only the steps of a scroll. While its listeners run, this holds what
# the viewer tells about two fingers on a touchpad: how far down they moved the contents, in points, and
# whether they `:started`, `:moved` or `:ended`. In a browser, which doesn't tell, the phase is `:unknown`.
const FINGERS = Base.ScopedValues.ScopedValue{Union{Nothing, @NamedTuple{phase::Symbol, points::Float64}}}(nothing)

# What Grafico's panel of the plot editor asks of a window. Its file `window.jl` says what each one does.
function window_services(screen::Screen)
    weak = WeakRef(screen)
    function update_once(change!)
        screen = weak.value
        screen === nothing && return change!()
        deferred, screen.defer_flush[] = screen.defer_flush[], true
        try
            change!()
        finally
            screen.defer_flush[] = deferred
        end
        flush_updates!(screen)
        return
    end
    return (;
        lock = FIGURE_LOCK, start = on_main_thread!, update_once, screen.updated,
        fingers = () -> FINGERS[], moves_scenes = true,
        open = title -> Screen(; title, visible = true, toolbar = false, viewer = :rust),
    )
end
# A `JuliaScreen` looks for changes only while no other task has the lock.
window_services(updated::Observable) = (;
    lock = FIGURE_LOCK, start = on_main_thread!, update_once = change! -> @lock(FIGURE_LOCK, change!()), updated,
    fingers = () -> FINGERS[], moves_scenes = true,
    open = title -> Screen(; title, visible = true, toolbar = false, viewer = :julia),
)
