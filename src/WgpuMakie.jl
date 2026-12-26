module WgpuMakie

using Base64: base64encode
using CodecZlib: GzipCompressor
using Colors
using ComputePipeline
using FileIO
using JSON: JSON
using FixedPointNumbers
using FreeTypeAbstraction
using GeometryBasics
using LinearAlgebra
using Makie
using MsgPack
using Observables
using PNGFiles
using PrecompileTools: @compile_workload, @setup_workload
using SHA: sha256
using ShaderAbstractions
using Libdl
using Artifacts: Artifacts, @artifact_str

const _DEFAULT_CONFIG = Makie.Attributes(
    title = "WgpuMakie",
    visible = true,
    px_per_unit = Makie.automatic,
    size = (800, 600),
    scroll = :zoom,
    toolbar = true,
    fps = false,
    viewer = :julia,
    folder = nothing,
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
include("desktop/Desktop.jl")
include("protocol.jl")
include("batch.jl")
include("transport.jl")
include("primitives.jl")
include("scene_sync.jl")
include("names.jl")
include("describe.jl")
include("shaders.jl")
include("painters.jl")
include("animations.jl")
include("transitions.jl")
include("events.jl")
include("camera.jl")
include("scroll.jl")
include("screen.jl")
include("page.jl")
include("moving.jl")
include("marks.jl")
include("tools.jl")
include("frame_rate.jl")
include("julia_screen.jl")
include("limits.jl")
include("html.jl")
include("offline.jl")
include("editor.jl")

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
public Shader, Shaders, Transition, Animation, Each, Add, play!, RunningAnimation, describe, parameter_place, part_name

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

        scr = make_screen(Val(:rust), nothing, ScreenConfig("WgpuMakie", false, 1.0f0, (400, 300), :zoom); shares_window = false)
        scr.scene = fig.scene
        scr.figure = fig
        scr.open = true
        msgs = Batch(scr)
        _collect_figure_axes_msgs!(scr, fig, msgs)
        _collect_layout_meta_msg!(scr, fig, msgs)
        _collect_subtree_msgs!(scr, fig.scene, nothing, msgs)
        messages(_collect_flush_msgs!(scr, msgs; include_axes = true, include_layout = true))
        _enqueue_viewer_event!(scr, Dict{String, Any}(
            "op" => "pointer_event",
            "x" => 10.0,
            "y" => 10.0,
            "kind" => "move",
            "buttons" => 0x00,
            "modifiers" => 0x00,
        ))
        _apply_resize!(scr, 440, 320, 1.0)
        _collect_flush_msgs!(
            scr,
            empty!(msgs);
            include_layout = true,
            update_layout = false,
            reconcile_tree = false,
        )
        ax.title = "Updated"
        ax.xgridvisible = false
        sc_plot.alpha = 0.7
        sc_plot.markersize = 10
        _collect_flush_msgs!(scr, empty!(msgs); include_axes = true, include_layout = false)

        _clear_observers!(scr)
        scr.open = false

        ## The Julia viewer, as far as it gets without a graphics card. Makie computes an attribute anew with other code than the first time,
        ## a method for each type of array. Without the changes here, the first zoom in a new Julia waits a quarter of a second for them.
        image = Makie.heatmap(fig[2, 1], rand(Float32, 3, 3)).plot
        Makie.poly!(ax, Makie.Rect2f(0, 0, 1, 1); color = :red, strokewidth = 1)
        Makie.text!(ax, 1, 1; text = "Text")
        joined = Makie.scatterlines!(ax, xs, ys)
        deep = Makie.Figure(size = (400, 300))
        surface = Makie.surface(deep[1, 1], xs, ys, rand(Float32, 4, 4)).plot
        meshes = Makie.meshscatter(deep[1, 2], xs, ys, xs; color = ys).plot
        volume = Makie.volume(deep[1, 3], rand(Float32, 3, 3, 3)).plot
        change_flat!(i) = begin
            sc_plot.color = (:red, :blue)[i]
            Makie.limits!(ax, 0, 1, 0, i)
            ax.title = ("One", "Two")[i]
            joined.arg2 = ys .+ i
            image.arg3 = rand(Float32, 3, 3)
            fig.scene.backgroundcolor[] = Makie.RGBAf(i / 2, 1, 1, 1)
        end
        change_deep!(i) = begin
            surface.arg3 = rand(Float32, 4, 4)
            meshes.arg3 = xs .+ i
            volume.arg4 = rand(Float32, 3, 3, 3)
        end
        for (figure, change!) in ((fig, change_flat!), (deep, change_deep!))
            viewer = make_screen(Val(:julia), figure.scene, ScreenConfig("WgpuMakie", false, 1.0f0, (400, 300), :zoom); shares_window = false)
            for i in 1:2
                change!(i)
                describe!(viewer.description, figure)
            end
            ## The user moves the pointer over the figure, zooms and clicks.
            attach!(viewer, figure.scene, figure)
            viewer.window = Page(identity, 400, 300)
            viewer.tools = Tools(viewer)
            for event in (Desktop.Entered(true), Desktop.Moved(150, 100), Desktop.Scrolled(0, 1, :wheel), Desktop.ButtonPressed(0, true), Desktop.Moved(170, 120), Desktop.ButtonPressed(0, false))
                use!(viewer.tools, viewer, event) || take_event!(viewer, Makie.events(figure.scene), event)
                Makie.next_tick!(Makie.events(figure.scene).tick, Makie.RegularRenderTick, time_ns(), time_ns())
                update_tools!(viewer.tools, viewer)
                describe!(viewer.description, figure.scene; over = over(viewer))
            end
            ## A transition: see `play!`.
            name_all!(viewer)
            viewer.description.play = (1.0, fill(1.0f0, EASE_LENGTH))
            for i in 1:2
                change!(i)
                describe!(viewer.description, figure.scene; over = (), figure)
            end
            viewer.tools = viewer.window = nothing
            forget!(viewer.description)
        end
    end
end
# What needs a graphics card or a window.
precompile(Tuple{typeof(tell_library!), JuliaScreen})
precompile(Tuple{typeof(Makie.colorbuffer), JuliaScreen})
precompile(Tuple{typeof(show_changes!), JuliaScreen})
precompile(Tuple{typeof(show_windows)})
precompile(Tuple{typeof(open_window!), JuliaScreen})
precompile(Tuple{typeof(name_all!), JuliaScreen})
precompile(Tuple{typeof(attach!), JuliaScreen, Makie.Scene, Makie.Figure})
precompile(Tuple{typeof(Desktop.device)})
precompile(Tuple{typeof(show_windows)})
precompile(Tuple{Type{Screen}, Makie.Scene, ScreenConfig, IOStream, MIME"image/png"})
for Figure in (Makie.Figure, Makie.FigureAxisPlot)
    precompile(Tuple{typeof(Makie.backend_show), JuliaScreen, IOStream, MIME"image/png", Makie.Scene, Figure})
    precompile(Tuple{typeof(Makie.backend_show), JuliaScreen, IOStream, MIME"text/html", Makie.Scene, Figure})
    precompile(Tuple{typeof(FileIO.save), String, Figure})
    precompile(Tuple{typeof(FileIO.save), FileIO.File{FileIO.DataFormat{:PNG}, String}, Figure})
end
precompile(Tuple{typeof(Core.kwcall), @NamedTuple{dpi::Float64}, typeof(PNGFiles.save), IOStream, Matrix{RGB{N0f8}}})

end # module WgpuMakie
