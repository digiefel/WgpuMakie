module WgpuMakie

using Colors
using ComputePipeline
using FileIO
using FixedPointNumbers
using FreeTypeAbstraction
using GeometryBasics
using LinearAlgebra
using Makie
using MsgPack
using Observables
using PNGFiles
using PrecompileTools: @compile_workload, @setup_workload
using ShaderAbstractions
using Libdl
using Artifacts: Artifacts, @artifact_str

const _DEFAULT_CONFIG = Makie.Attributes(
    title = "WgpuMakie",
    visible = true,
    px_per_unit = Makie.automatic,
    size = (800, 600),
    scroll = :zoom,
    duration = 0.0,
    framerate = 30.0,
    interpolate = true,
    toolbar = true,
    fps = false,
)

"""
    FIGURE_LOCK

The lock for code that makes or changes a figure. Makie has data that every figure shares, such as
the texture atlas of the characters and marker shapes, and it changes that data without a lock. Any
number of figures can be open, but only one task at a time can make or change one.

WgpuMakie takes the lock as it displays and updates a figure. A program that makes or changes
figures on several threads takes it too:

```julia
figure = @lock WgpuMakie.FIGURE_LOCK scatter(1:10)
```
"""
const FIGURE_LOCK = ReentrantLock()

include("viewers.jl")
include("protocol.jl")
include("transport.jl")
include("primitives.jl")
include("scroll_area.jl")
include("scene_sync.jl")
include("layout.jl")
include("annotations.jl")
include("edit_history.jl")
include("events.jl")
include("scroll.jl")
include("screen.jl")
include("offline.jl")
include("editor_sync.jl")
include("editor_panel/EditorPanel.jl")
using .EditorPanel: plot_editor
include("letters.jl")

const LAST_INLINE = Ref{Union{Makie.Automatic, Bool}}(false)

function _ensure_theme_defaults!()
    if !haskey(Makie.CURRENT_DEFAULT_THEME, :WgpuMakie)
        Makie.CURRENT_DEFAULT_THEME[:WgpuMakie] = copy(_DEFAULT_CONFIG)
    end
    return nothing
end

"""
    WgpuMakie.activate!(; inline = false, screen_config...)

Set `WgpuMakie` as the active Makie backend and update its screen configuration.
"""
function activate!(; inline::Union{Makie.Automatic, Bool} = LAST_INLINE[], screen_config...)
    _ensure_theme_defaults!()
    Makie.inline!(inline)
    LAST_INLINE[] = inline
    Makie.set_active_backend!(WgpuMakie)
    Makie.set_screen_config!(WgpuMakie, screen_config)
    return nothing
end

# Whether Julia is exiting. FreeType frees its fonts then, and an update that uses them would crash.
const EXITING = Threads.Atomic{Bool}(false)

function __init__()
    activate!()
    # This runs before the exit function of FreeTypeAbstraction, which was loaded first. It waits for
    # the task that works on a figure, and keeps the lock so that no other task starts.
    atexit() do
        EXITING[] = true
        lock(FIGURE_LOCK)
    end
    return nothing
end

# Re-export public Makie symbols cleanly (matching WGLMakie/GLMakie ergonomics)
for name in names(Makie; all = true)
    if Base.isexported(Makie, name) && name !== :Button && name !== :Slider && name !== :Screen
        @eval using Makie: $(name)
        @eval export $(name)
    end
end

export Screen, ScreenConfig
public ScrollArea, content_height!, scroll!, set_visible!

@setup_workload begin
    xs = Float32[0.0, 1.0, 2.0, 3.0]
    ys = Float32[0.5, 1.5, 1.0, 2.0]
    @compile_workload begin
        fig = Makie.Figure(size = (400, 300))
        ax = Makie.Axis(fig[1, 1]; title = "Precompile", xlabel = "x", ylabel = "y")
        Makie.lines!(ax, xs, ys; color = :steelblue, linewidth = 2, label = "line")
        sc_plot = Makie.scatter!(ax, xs, ys; color = :crimson, markersize = 8)
        Makie.Legend(fig[1, 2], ax)
        Makie.update_state_before_display!(fig)

        scr = Screen(nothing, ScreenConfig("WgpuMakie", false, 1.0f0, (400, 300), :zoom))
        scr.scene = fig.scene
        scr.figure = fig
        scr.open = true
        msgs = Dict{String, Any}[]
        _collect_figure_axes_msgs!(scr, fig, msgs)
        _collect_layout_meta_msg!(scr, fig, msgs)
        _collect_subtree_msgs!(scr, fig.scene, nothing, msgs)
        append!(msgs, _collect_flush_msgs!(scr; include_axes = true, include_layout = true))
        packed = MsgPack.pack(Dict{String, Any}("op" => "batch", "messages" => msgs))
        MsgPack.unpack(packed)
        _build_editor_snapshot(scr)
        _enqueue_viewer_event!(scr, Dict{String, Any}(
            "op" => "pointer_event",
            "x" => 10.0,
            "y" => 10.0,
            "kind" => "move",
            "buttons" => 0x00,
            "modifiers" => 0x00,
        ))
        _apply_resize!(scr, 440, 320, 1.0)
        resize_msgs = _collect_flush_msgs!(
            scr;
            include_layout = true,
            update_layout = false,
            reconcile_tree = false,
        )
        MsgPack.pack(Dict{String, Any}("op" => "batch", "messages" => resize_msgs))
        _handle_editor_command!(scr, Dict{String, Any}(
            "cmd" => "set_axis_attr",
            "axis_id" => UInt64(objectid(ax)),
            "key" => "title",
            "expr" => "\"Updated\"",
        ))
        _handle_editor_command!(scr, Dict{String, Any}(
            "cmd" => "set_axis_attr",
            "axis_id" => UInt64(objectid(ax)),
            "key" => "xscale",
            "expr" => "log10",
        ))
        _handle_editor_command!(scr, Dict{String, Any}(
            "cmd" => "set_axis_attr",
            "axis_id" => UInt64(objectid(ax)),
            "key" => "xscale",
            "expr" => "identity",
        ))
        _handle_editor_command!(scr, Dict{String, Any}(
            "cmd" => "set_axis_attr",
            "axis_id" => UInt64(objectid(ax)),
            "key" => "xgridvisible",
            "expr" => "false",
        ))
        if !isempty(scr.id_to_plot)
            first_pid = first(keys(scr.id_to_plot))
            _handle_editor_command!(scr, Dict{String, Any}(
                "cmd" => "set_plot_attr",
                "plot_id" => first_pid,
                "key" => "alpha",
                "expr" => "0.7",
            ))
            _handle_editor_command!(scr, Dict{String, Any}(
                "cmd" => "set_plot_attr",
                "plot_id" => UInt64(objectid(sc_plot)),
                "key" => "markersize",
                "expr" => "10",
            ))
        end
        _collect_flush_msgs!(scr; include_axes = true, include_layout = false)

        ## The panel of the plot editor, for a plot of two layers with a setting for each kind of control.
        entry(expr) = Dict{String, Any}("expr" => expr, "is_literal" => true)
        layer(id, settings...) = Dict{String, Any}("id" => UInt32(id), "name" => nothing, "visible" => true, "data_expr" => nothing,
            "mapping" => Any[], "analysis_expr" => nothing, "plottype_expr" => "Scatter", "is_statement_only" => false,
            "visual_kwargs" => Any[Any[key, entry(code)] for (key, code) in settings])
        layers = Any[
            layer(1, "markersize" => "9", "marker" => ":circle", "color" => ":red", "colormap" => ":viridis", "cycle" => "1"),
            layer(2, "markersize" => "8", "marker" => ":rect", "color" => ":blue", "colormap" => ":plasma", "cycle" => "2"),
            layer(3)]
        state = _build_editor_snapshot(scr)
        merge!(state, Dict{String, Any}("has_grafico" => true, "layers" => layers, "error" => "No such name",
            "columns" => Any[Dict{String, Any}("name" => "V", "kind" => "number", "samples" => ["1", "2"])],
            "header_mapping" => Any[Dict{String, Any}("role" => "x", "value_expr" => ":V", "label" => nothing, "transform_expr" => nothing)]))
        panel = EditorPanel.PlotEditor(scr, state)
        window = Screen(nothing, ScreenConfig("Layers", false, 1.0f0, (300, 760), :zoom))
        window.scene, window.figure, window.open = panel.figure.scene, panel.figure, true
        ## There is no viewer, so the window only notes which plots come and go.
        window.defer_flush[] = true
        Makie.push_screen!(window.scene, window)
        EditorPanel.click_through!(panel) do
            MsgPack.pack(Dict{String, Any}("op" => "batch", "messages" => _collect_flush_msgs!(window; reconcile_tree = true)))
        end
        _clear_observers!(window)
        window.open = false
        _clear_observers!(scr)
        scr.open = false
    end
end

end # module WgpuMakie
