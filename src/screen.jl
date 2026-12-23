# MakieScreen implementation and display/colorbuffer/pick integration for `WgpuMakie`.

"""
    ScreenConfig(; title, visible, px_per_unit, size, scroll, duration, framerate, interpolate, toolbar, fps, viewer)

Configuration options for `WgpuMakie.Screen` and `WgpuMakie.activate!`.

- `title::String = "WgpuMakie"`: Window title for interactive displays.
- `visible::Bool = true`: Show the native viewer window when true; run offscreen when false.
- `px_per_unit = automatic`: The pixels for each unit of the figure in `colorbuffer` and in saved
  images. `automatic` takes the scale of the screen: of the window when the figure has one, else of
  the main monitor, such as 2 on a Retina display. A window always draws at the scale of its screen.
- `size::Tuple{Int, Int} = (800, 600)`: Fallback window size when a scene reports no area.
- `scroll::Symbol = :zoom`: What a scroll over an axis does, with a mouse wheel or with two
  fingers on a touchpad. `:zoom` zooms around the pointer, and `:pan` moves the axis in the
  direction of the scroll. A scroll with Cmd or Ctrl held and a pinch on a touchpad always zoom.
  Holding x or y limits a zoom or a pan to that direction.
- `duration::Float64 = 0`: The seconds of animation in a saved SVG. With 0, the SVG is still.
  Otherwise `save` sets the time of the figure, `events(fig).tick`, at each frame, and the SVG
  plays the frames in turn, again and again:

  ```julia
  fig, ax, p = lines(x, sin.(x))
  on(events(fig).tick) do tick
      p[2] = sin.(x .+ tick.time)
  end
  save("wave.svg", fig; duration = 2, framerate = 30)
  ```
- `framerate::Float64 = 30`: The frames for each second of animation in a saved SVG.
- `interpolate::Bool = true`: Blend each frame of a saved SVG into the next. Positions, sizes and
  colors then change smoothly between frames, so fewer frames are enough. With `false`, the SVG
  shows each frame unchanged until the next one, as for a counter. Text and changes in the shape of
  a path always switch from frame to frame.
- `toolbar::Bool = true`: Show the bar with the tools above the figure in a window.
- `viewer::Symbol = :rust`: The program that draws. `:rust` is the complete one, and `:julia` the
  new one, which is not complete yet: see [`JuliaScreen`](@ref).
- `fps::Bool = false`: Show how many frames the window drew in the last second. A window draws only
  when something changes, so the number is the speed of a zoom or a scroll while it goes on.
"""
mutable struct ScreenConfig
    title::String
    visible::Bool
    px_per_unit::Union{Makie.Automatic, Float32}
    size::Tuple{Int, Int}
    scroll::Symbol
    duration::Float64
    framerate::Float64
    interpolate::Bool
    toolbar::Bool
    fps::Bool
    viewer::Symbol

    function ScreenConfig(
        title::AbstractString,
        visible::Bool,
        px_per_unit::Union{Makie.Automatic, Real},
        size::Tuple{Integer, Integer},
        scroll::Symbol,
        duration::Real = 0,
        framerate::Real = 30,
        interpolate::Bool = true,
        toolbar::Bool = true,
        fps::Bool = false,
        viewer::Symbol = :rust,
    )
        viewer in (:rust, :julia) || throw(ArgumentError("viewer must be :rust or :julia, not :$viewer"))
        scroll in (:zoom, :pan) || throw(ArgumentError("scroll must be :zoom or :pan, not :$scroll"))
        framerate > 0 || throw(ArgumentError("framerate must be positive, not $framerate"))
        return new(
            String(title),
            visible,
            px_per_unit isa Real ? Float32(px_per_unit) : px_per_unit,
            (Int(size[1]), Int(size[2])),
            scroll,
            Float64(duration),
            Float64(framerate),
            interpolate,
            toolbar,
            fps,
            viewer,
        )
    end
end

# Makie keeps the screen settings of each backend in the current theme, and `set_theme!` rebuilds
# that theme from Makie's own defaults, which hold only the backends of Makie's repository. Here a
# setting that the theme lacks takes WgpuMakie's default, so `set_theme!` keeps every setting
# working, and `set_theme!(WgpuMakie = (; title = "Plots"))` changes only `title`.
# TODO: register the defaults through a public function of Makie, once it has one.
function Makie.merge_screen_config(::Type{ScreenConfig}, config::Dict)
    theme = haskey(Makie.CURRENT_DEFAULT_THEME, :WgpuMakie) ? Makie.CURRENT_DEFAULT_THEME[:WgpuMakie] : Makie.Attributes()
    arguments = map(fieldnames(ScreenConfig)) do name
        haskey(config, name) && return config[name]
        return Makie.to_value(haskey(theme, name) ? theme[name] : _DEFAULT_CONFIG[name])
    end
    return ScreenConfig(arguments...)
end

"""
    WgpuMakie.Screen

Makie screen that draws with the Rust viewer, a library loaded into Julia's process, in a native
window or offscreen.

As in GLMakie, `display(fig)` shows each new figure in the window that is already open, and the
figure shown there before loses its screen. A screen made with `WgpuMakie.Screen()` opens a window
of its own: `display(WgpuMakie.Screen(), fig)`.
"""
mutable struct Screen <: Makie.MakieScreen
    config::ScreenConfig
    scene::Union{Nothing, Scene}
    figure::Union{Nothing, Makie.Figure}
    viewer::Union{Nothing, Viewer}
    atlas_tracker::Set{UInt32}
    id_to_scene::Dict{UInt64, Scene}
    id_to_plot::Dict{UInt64, AbstractPlot}
    id_to_axis::Dict{UInt64, Makie.Axis}
    id_to_axis3::Dict{UInt64, Makie.Axis3}
    axis3_initial::Dict{UInt64, Tuple{Float64, Float64, Float64}}
    scene_observers::Dict{UInt64, Vector{Any}}
    plot_observers::Dict{UInt64, Tuple{AbstractPlot, Any}}
    sent_points::Dict{UInt64, UInt64}  # plot => id of the points that the viewer has
    plot_zorder::Dict{UInt64, Int32}
    plot_effective_inspectable::Dict{UInt64, Bool}
    axis_observers::Dict{UInt64, Any}
    dirty_scenes::Set{Scene}
    dirty_axes::Set{Makie.Axis}
    dirty_plots::Set{Tuple{Scene, AbstractPlot}}
    # The `_PlotDirtyHook` of each plot whose attributes Makie changed since the last update.
    changed_plots::Vector{_PlotDirtyHook}
    # What the update in progress took from the four fields above.
    taken::@NamedTuple{scenes::Vector{Scene}, axes::Vector{Makie.Axis}, plots::Vector{Tuple{Scene, AbstractPlot}}, changed::Vector{_PlotDirtyHook}}
    # The messages of the last update, whose memory the next one uses again.
    batch::Batch
    # The values from which the last message about each plot was made, by the name of the attribute.
    sent_values::Dict{UInt64, Dict{Symbol, Any}}
    defer_flush::Ref{Bool}
    tree_dirty::Ref{Bool}
    flush_scheduled::Threads.Atomic{Bool}
    # The options of the updates that wait for the client to apply the earlier messages.
    held_update::Union{Nothing, NamedTuple}
    sync_lock::ReentrantLock
    event_lock::ReentrantLock
    pending_resize::Ref{Union{Nothing, Tuple{Int, Int, Float64}}}
    pending_camera3d::Dict{UInt64, Tuple{Dict{String, Any}, UInt64}}
    pending_events::Vector{Dict{String, Any}}
    event_wake::Channel{Nothing}
    event_worker::Union{Nothing, Task}
    # When the screen was made, by `time_ns()`, and the timer that waits for a rest after a scroll or a drag.
    opened::UInt64
    rest::Timer
    syncing_from_viewer::Ref{Bool}
    syncing_editor::Ref{Bool}
    selection::Observable{Any}
    brush_selection::Observable{Any}
    id_to_block::Dict{UInt64, Any}
    # What undo and redo exchange with the current layout, by the undo id of each change of the
    # layout: an `Arrangement`, or the plot of a figure made by `@plot`.
    saved_layouts::Dict{UInt64, Any}
    history::EditHistory
    annotations::Vector{AnnotationLine}
    editor_include_imports::Bool
    editor_include_figure::Bool
    last_editor_error::Union{Nothing, String}
    editor_observers::Vector{Any}
    # The last state sent to the editor, which the editor panels made of Makie blocks show.
    editor_state::Observable{Any}
    editor_visible::Observable{Bool}
    # Notified after each update of the window.
    updated::Observable{Nothing}
    closed_event::Base.Event
    open::Bool
    # Whether the screen takes the window of the figure displayed before it, as `display(fig)` does.
    shares_window::Bool
end

# Makie calls this to show a figure.
Screen(scene::Union{Nothing, Scene}, config::ScreenConfig, args...; shares_window::Bool = true) =
    make_screen(Val(config.viewer), scene, config; shares_window)
function make_screen(::Val{:rust}, scene, config; shares_window)
    screen = Screen(
        config,
        scene,
        nothing,
        nothing,
        Set{UInt32}(),
        Dict{UInt64, Scene}(),
        Dict{UInt64, AbstractPlot}(),
        Dict{UInt64, Makie.Axis}(),
        Dict{UInt64, Makie.Axis3}(),
        Dict{UInt64, Tuple{Float64, Float64, Float64}}(),
        Dict{UInt64, Vector{Any}}(),
        Dict{UInt64, Tuple{AbstractPlot, Any}}(),
        Dict{UInt64, UInt64}(),
        Dict{UInt64, Int32}(),
        Dict{UInt64, Bool}(),
        Dict{UInt64, Any}(),
        Set{Scene}(),
        Set{Makie.Axis}(),
        Set{Tuple{Scene, AbstractPlot}}(),
        [],
        (scenes = Scene[], axes = Makie.Axis[], plots = Tuple{Scene, AbstractPlot}[], changed = _PlotDirtyHook[]),
        Batch(),
        Dict{UInt64, Dict{Symbol, Any}}(),
        Ref(false),
        Ref(false),
        Threads.Atomic{Bool}(false),
        nothing,
        ReentrantLock(),
        ReentrantLock(),
        Ref{Union{Nothing, Tuple{Int, Int, Float64}}}(nothing),
        Dict{UInt64, Tuple{Dict{String, Any}, UInt64}}(),
        Dict{String, Any}[],
        Channel{Nothing}(1),
        nothing,
        time_ns(),
        Timer(0),
        Ref(false),
        Ref(false),
        Observable{Any}(nothing),
        Observable{Any}(nothing),
        Dict{UInt64, Any}(),
        Dict{UInt64, Any}(),
        EditHistory(),
        AnnotationLine[],
        false,
        false,
        nothing,
        Any[],
        Observable{Any}(nothing),
        Observable(false),
        Observable(nothing),
        Base.Event(),
        true,
        shares_window,
    )
    Observables.on(screen.editor_visible) do vis
        if !screen.syncing_from_viewer[] && !isnothing(screen.viewer) && screen.viewer.open[]
            send_msg!(screen.viewer, Dict{String, Any}(
                "op" => "set_editor_visible",
                "visible" => Bool(vis),
            ))
        end
    end
    finalizer(s -> (!isnothing(s.viewer) && @async close(s)), screen)
    return screen
end

function Screen(; config...)
    cfg = Makie.merge_screen_config(ScreenConfig, Dict{Symbol, Any}(config))
    return Screen(nothing, cfg; shares_window = false)
end

Batch(screen::Screen) = Batch(; shares_arrays = screen.viewer isa NativeViewer)

Makie.isvisible(screen::Screen) = screen.config.visible
# The fields refer back to the screen, so Julia's default printing never ends.
Base.show(io::IO, screen::Screen) = print(io, "WgpuMakie.Screen(", isopen(screen) ? "open" : "closed", ")")
Base.isopen(screen::Screen) = screen.open && !isnothing(screen.viewer) && screen.viewer.open[]
function Makie.px_per_unit(screen::Screen)::Float64
    ppu = screen.config.px_per_unit
    ppu isa Makie.Automatic || return ppu
    ## TODO: a viewer in a client could report the scale of its screen too.
    return screen.viewer isa NativeViewer ? screen.viewer.px_per_unit : 1.0
end
Base.size(screen::Screen) = isnothing(screen.scene) ? screen.config.size : Base.size(screen.scene)
# Makie calls this after it resizes the figure.
# TODO: resize the window of the native viewer too.
function Base.resize!(screen::Screen, width, height)
    screen.defer_flush[] || flush_updates!(screen; include_axes = true, include_layout = true)
    return nothing
end

# The screen whose window the next figure takes, under `FIGURE_LOCK`. As in GLMakie, `display(fig)`
# shows each new figure in the same window, which is open and ready to draw: starting a viewer
# costs a process, a GPU device and the compilation of its shaders.
const SHARED_WINDOW = Ref{Union{Nothing, Screen}}(nothing)

function _ensure_viewer!(screen::Screen, scene::Scene)
    if !isnothing(screen.viewer) && screen.viewer.open[]
        return screen.viewer
    end
    screen.config.visible || return _connect!(screen, scene, start_viewer!(screen; headless = true))
    screen.shares_window || return _connect!(screen, scene, start_viewer!(screen))
    owner = SHARED_WINDOW[]
    viewer = isnothing(owner) ? nothing : owner.viewer
    if viewer isa NativeViewer && viewer.open[]
        _release!(owner)
        viewer.screen = screen
    else
        viewer = start_viewer!(screen)
    end
    SHARED_WINDOW[] = screen
    return _connect!(screen, scene, viewer)
end

# Make `vp` the viewer of `screen`, and send it the messages that come before the figure.
function _connect!(screen::Screen, scene::Scene, vp::Viewer)
    screen.viewer = vp
    screen.batch = Batch(screen)
    @lock FIGURE_LOCK begin
        empty!(screen.sent_points)
        screen.held_update = nothing
    end
    screen.closed_event = Base.Event()
    isopen(screen.event_wake) || (screen.event_wake = Channel{Nothing}(1))
    screen.open = true
    _ensure_event_worker!(screen)

    sz = Base.size(scene)
    send_msg!(vp, Dict{String, Any}(
        "op" => "hello",
        "protocol_version" => PROTOCOL_VERSION,
        "title" => screen.config.title,
        "size" => UInt32[UInt32(max(1, sz[1])), UInt32(max(1, sz[2]))],
        "px_per_unit" => Float32(Makie.px_per_unit(screen)),
    ))
    ## A window that showed another figure can have its editor open.
    send_msg!(vp, Dict{String, Any}("op" => "set_editor_visible", "visible" => screen.editor_visible[]))
    send_msg!(vp, Dict{String, Any}("op" => "set_toolbar_visible", "visible" => screen.config.toolbar))
    ## The user can also turn it on in the plot editor, so the default leaves it as it is.
    screen.config.fps && send_msg!(vp, Dict{String, Any}("op" => "set_fps_visible", "visible" => true))
    return vp
end

function Makie.apply_screen_config!(screen::Screen, config::ScreenConfig, scene::Scene, args...)
    if config.viewer != :rust
        close(screen)
        return Screen(scene, config)
    end
    ## A native viewer opens a window or runs offscreen from its start, so a change of `visible`
    ## needs a new screen and viewer. This happens on `display` after `save`, for example.
    if config.visible != screen.config.visible && screen.viewer isa NativeViewer && screen.viewer.open[]
        close(screen)
        return Screen(scene, config)
    end
    screen.config = config
    for ax in values(screen.id_to_axis)
        _set_scroll!(ax, Val(config.scroll))
    end
    return screen
end

"""
    WgpuMakie.set_editor!(target, visible::Bool)

Show or hide the built-in plot editor side panel for an open `WgpuMakie.Screen`, `Scene`, or `Figure`.
"""
function set_editor!(screen::Screen, visible::Bool)
    screen.editor_visible[] = visible
    return screen
end

function set_editor!(scene::Scene, visible::Bool)
    scr = Makie.getscreen(scene)
    scr isa Screen || error("Scene has no active WgpuMakie.Screen")
    return set_editor!(scr, visible)
end

set_editor!(fig::Makie.Figure, visible::Bool) = set_editor!(fig.scene, visible)

function Base.display(screen::Screen, scene::Scene; figure = nothing, unused...)
    @lock FIGURE_LOCK begin
        screen.scene = scene
        if figure isa Makie.Figure
            screen.figure = figure
        elseif isnothing(screen.figure)
            fig = Makie.get_figure(scene)
            fig isa Makie.Figure && (screen.figure = fig)
        end
        Makie.push_screen!(scene, screen)
        if !isnothing(screen.figure)
            Makie.update_state_before_display!(screen.figure)
        end
        # A new viewer has no glyphs yet.
        (isnothing(screen.viewer) || !screen.viewer.open[]) && empty!(screen.atlas_tracker)
        empty!(screen.sent_values)
        init_msgs = Batch(; shares_arrays = !(screen.viewer isa ClientViewer))
        screen.defer_flush[] = true
        try
            _collect_figure_axes_msgs!(screen, screen.figure, init_msgs)
            _collect_layout_meta_msg!(screen, screen.figure, init_msgs)
            _collect_subtree_msgs!(screen, scene, nothing, init_msgs)
            _ensure_viewer!(screen, scene)
            Makie.events(scene).window_open[] = true
            if !isempty(init_msgs) && !isnothing(screen.viewer) && screen.open
                _send_batch!(screen, init_msgs)
            end
        finally
            screen.defer_flush[] = false
        end
        _attach_editor_observers!(screen)
        sync_editor_state!(screen)
        return screen
    end
end

function Base.insert!(screen::Screen, scene::Scene, @nospecialize(plot::AbstractPlot))
    @lock FIGURE_LOCK begin
        if isnothing(screen.scene)
            screen.scene = Makie.root(scene)
        end
        if screen.defer_flush[]
            screen.tree_dirty[] = true
            return nothing
        end
        _ensure_viewer!(screen, Makie.root(scene))
        if !haskey(screen.id_to_scene, UInt64(objectid(scene)))
            parent_id = isnothing(scene.parent) ? nothing : UInt64(objectid(scene.parent))
            _sync_subtree!(screen, scene, parent_id)
        else
            ## The new plot is drawn after all others.
            z = Ref(maximum(values(screen.plot_zorder); init = Int32(0)))
            msgs = Batch(screen)
            _collect_scene_plots!(screen, scene, Makie.Plot[plot], msgs, z)
            !isempty(msgs) && _send_batch!(screen, msgs)
        end
        _sync_new_axes!(screen)
        return nothing
    end
end

function Base.delete!(screen::Screen, scene::Scene, @nospecialize(plot::AbstractPlot))
    @lock FIGURE_LOCK begin
        if screen.defer_flush[]
            screen.tree_dirty[] = true
            return nothing
        end
        for cplot in Makie.collect_atomic_plots(plot)
            cplot === plot && continue
            Base.delete!(screen, scene, cplot)
        end
        pid = UInt64(objectid(plot))
        pop!(screen.id_to_plot, pid, nothing)
        pop!(screen.plot_zorder, pid, nothing)
        pop!(screen.plot_effective_inspectable, pid, nothing)
        obs_pair = pop!(screen.plot_observers, pid, nothing)
        if !isnothing(obs_pair)
            try
                Observables.off(obs_pair[2])
            catch
            end
        end
        if !isnothing(screen.viewer) && screen.viewer.open[]
            push_removed_plot!(empty!(screen.batch), pid)
            _send_batch!(screen, screen.batch)
        end
        return nothing
    end
end

function Base.delete!(screen::Screen, scene::Scene)
    @lock FIGURE_LOCK begin
        if screen.defer_flush[]
            screen.tree_dirty[] = true
            return nothing
        end
        sid = UInt64(objectid(scene))
        pop!(screen.id_to_scene, sid, nothing)
        obs_list = pop!(screen.scene_observers, sid, nothing)
        if !isnothing(obs_list)
            for o in obs_list
                try
                    Observables.off(o)
                catch
                end
            end
        end
        for p in scene.plots
            Base.delete!(screen, scene, p)
        end
        for child in scene.children
            Base.delete!(screen, child)
        end
        if !isnothing(screen.viewer) && screen.viewer.open[]
            send_msg!(screen.viewer, Dict{String, Any}("op" => "remove_scene", "id" => sid))
        end
        return nothing
    end
end

function _clear_observers!(screen::Screen)
    for (_, list) in screen.scene_observers
        for o in list
            try
                Observables.off(o)
            catch
            end
        end
    end
    empty!(screen.scene_observers)
    for (_, (_, o)) in screen.plot_observers
        try
            Observables.off(o)
        catch
        end
    end
    empty!(screen.plot_observers)
    for (_, o) in screen.axis_observers
        for observer in o
            Observables.off(observer)
        end
    end
    empty!(screen.axis_observers)
    for o in screen.editor_observers
        try
            Observables.off(o)
        catch
        end
    end
    empty!(screen.editor_observers)
    empty!(screen.id_to_scene)
    empty!(screen.id_to_plot)
    empty!(screen.plot_zorder)
    empty!(screen.id_to_axis)
    empty!(screen.id_to_block)
    empty!(screen.saved_layouts)
    empty!(screen.history)
    empty!(screen.annotations)
    empty!(screen.dirty_scenes)
    empty!(screen.dirty_axes)
    empty!(screen.dirty_plots)
    empty!(screen.changed_plots)
    screen.tree_dirty[] = false
    @lock screen.event_lock begin
        screen.pending_resize[] = nothing
        empty!(screen.pending_camera3d)
        empty!(screen.pending_events)
    end
    return nothing
end

function Base.empty!(screen::Screen)
    _clear_observers!(screen)
    screen.scene = nothing
    screen.figure = nothing
    return nothing
end

"""
    display_in_client(send, fig; size = (800, 600), screen_config...) -> Screen

Show `fig` in a viewer that runs in a client, such as the WebAssembly viewer in a web page, laid out
at `size` in logical pixels. The viewer chooses how many pixels of its screen it draws for each one.
`screen_config` takes the keywords of [`ScreenConfig`](@ref); the others have the values set by
`WgpuMakie.activate!` or the theme.
`send` is called with the bytes of each message for the viewer: first
the messages that draw the whole figure, and then a message for each change. Each one builds on
those before it, so the viewer needs all of them, in order. The calls of `send` do not overlap.

Call [`confirm!`](@ref) once the viewer has applied messages. The changes made until it has
applied all of them go to it together, in one update.

Give the messages of the viewer to [`receive!`](@ref). `close` on the screen ends the updates.
"""
function display_in_client(send, fig::Makie.Figure; size = (800, 600), screen_config...)
    config = Makie.merge_screen_config(ScreenConfig, Dict{Symbol, Any}(:size => Tuple(size), screen_config...))
    @lock FIGURE_LOCK begin
        Makie.resize!(fig.scene, size...)
        screen = Screen(fig.scene, config)
        _connect!(screen, fig.scene, ClientViewer(send))
        return display(screen, fig.scene; figure = fig)
    end
end

"""
    receive!(screen, bytes)

Apply a message from the client that shows `screen`, such as a new size or the axis limits after a
zoom. `bytes` is one of the messages that `drain_outbound_bytes` of the WebAssembly viewer gives.
The call can return before the message is applied.
"""
receive!(screen::Screen, bytes::AbstractVector{UInt8}) = _enqueue_viewer_event!(screen, MsgPack.unpack(bytes))

"""
    confirm!(screen, count)

Tell `screen` that the viewer in the client has applied the first `count` messages given to the
`send` of [`display_in_client`](@ref). Once the viewer has applied all of them, `screen` sends it
the changes made in the meantime. A `count` lower than an earlier one changes nothing.
"""
function confirm!(screen::Screen, count::Integer)
    viewer = screen.viewer
    viewer isa ClientViewer || return nothing
    Threads.atomic_max!(viewer.applied, Int(count))
    return _wake_event_worker!(screen)
end

"""
    wait(screen::WgpuMakie.Screen)

Block until the viewer window for `screen` closes.
"""
function Base.wait(screen::Screen)
    isopen(screen) && wait(screen.closed_event)
    return screen
end

function Base.close(screen::Screen; reuse = false)
    viewer = @lock FIGURE_LOCK begin
        SHARED_WINDOW[] === screen && (SHARED_WINDOW[] = nothing)
        _release!(screen)
    end
    isnothing(viewer) || close_viewer!(viewer)
    return nothing
end

# Detach `screen` from its figure and from its viewer, and give back the viewer, as when the screen
# closes or when another figure takes its window.
function _release!(screen::Screen)
    screen.open = false
    notify(screen.closed_event)
    try
        isopen(screen.event_wake) && close(screen.event_wake)
    catch
    end
    screen.event_worker = nothing
    close(screen.rest)
    if !isnothing(screen.scene)
        scene = screen.scene
        filter!(x -> x !== screen, scene.current_screens)
        try
            Makie.events(scene).window_open[] = false
        catch
        end
    end
    _clear_observers!(screen)
    viewer = screen.viewer
    screen.viewer = nothing
    screen.scene = nothing
    screen.figure = nothing
    return viewer
end

function Makie.colorbuffer(
    screen::Screen;
    update::Bool = true,
    px_per_unit::Union{Nothing, Real} = nothing,
    figure = nothing,
)
    scene = screen.scene
    isnothing(scene) && error("Screen has no active scene")
    if figure isa Makie.Figure
        screen.figure = figure
    end
    if isnothing(screen.viewer) || !screen.viewer.open[]
        display(screen, scene; figure = screen.figure)
    end
    if update
        flush_updates!(screen; include_axes = true, reconcile_tree = false)
    end
    w, h = Base.size(scene)
    ## The scale of the screen is known once the viewer runs.
    ppu = something(px_per_unit, Makie.px_per_unit(screen))
    reply = request_colorbuffer(screen.viewer, w, h, Float32(ppu))
    rw = Int(reply["width"])
    rh = Int(reply["height"])
    bytes = Vector{UInt8}(reply["rgba"])
    raw = reshape(reinterpret(Colors.RGBA{FixedPointNumbers.N0f8}, bytes), rw, rh)
    return Colors.RGB{FixedPointNumbers.N0f8}.(permutedims(raw))
end

function Makie.colorbuffer(
    screen::Screen,
    format::Makie.ImageStorageFormat;
    figure = nothing,
    kw...,
)
    img = Makie.colorbuffer(screen; figure = figure, kw...)
    if format == Makie.GLNative
        return Makie.jl_to_gl_format(img)
    end
    return img
end

Makie.backend_showable(::Type{Screen}, ::MIME"image/png") = true
Makie.backend_showable(::Type{Screen}, ::MIME"image/jpeg") = true
Makie.backend_showable(::Type{Screen}, ::MIME"image/svg+xml") = true

# The viewer draws the figure as an SVG, one SVG unit for each unit of the figure's size. For an
# animation, the viewer saves a frame after each tick.
function Makie.backend_show(screen::Screen, io::IO, ::MIME"image/svg+xml", scene::Scene, figure = nothing)
    figure isa Makie.Figure && (screen.figure = figure)
    if isnothing(screen.viewer) || !screen.viewer.open[]
        display(screen, scene; figure = screen.figure)
    end
    (; duration, framerate, interpolate) = screen.config
    # With blending, one more frame at `duration` gives the frame before it a value to blend into.
    frames = duration > 0 ? round(Int, duration * framerate) + (interpolate ? 1 : 0) : 0
    if frames > 0
        # Step the ticks as `record` does. While saving, the controller blocks every other tick.
        controller = Makie.TickController(scene, 1 / framerate)
        try
            for i in 0:frames-1
                i > 0 && Makie.next_tick!(controller)
                flush_updates!(screen; include_axes = true, reconcile_tree = false)
                send_msg!(screen.viewer, Dict{String, Any}("op" => "add_svg_frame", "time" => i / framerate))
            end
        finally
            Makie.stop!(controller)
        end
    end
    flush_updates!(screen; include_axes = true, reconcile_tree = false)
    print(io, request_svg(screen.viewer, duration, interpolate))
    return
end

function Makie.pick(screen::Screen, scene::Scene, xy::Makie.VecTypes{2})
    return Makie.pick_closest(scene, screen, xy, 1)
end

function Makie.pick(scene::Scene, screen::Screen, xy::Makie.VecTypes{2})
    return Makie.pick_closest(scene, screen, xy, 1)
end

function Makie.pick_closest(scene::Scene, screen::Screen, xy, range::Integer)
    (isnothing(screen.viewer) || !screen.viewer.open[]) && return (nothing, 0)
    flush_updates!(screen)
    x = round(Int32, xy[1])
    y = round(Int32, xy[2])
    hits = request_pick(screen.viewer, x, y, Int(range), false)
    isempty(hits) && return (nothing, 0)
    pid, idx0 = hits[1]
    plt = get(screen.id_to_plot, pid, nothing)
    isnothing(plt) && return (nothing, 0)
    return (plt, Int(idx0) + 1)
end

function Makie.pick_closest(screen::Screen, scene::Scene, xy, range::Real)
    return Makie.pick_closest(scene, screen, xy, round(Int, range))
end

function Makie.pick_sorted(scene::Scene, screen::Screen, xy, range)
    (isnothing(screen.viewer) || !screen.viewer.open[]) && return Tuple{AbstractPlot, Int}[]
    flush_updates!(screen)
    x = round(Int32, xy[1])
    y = round(Int32, xy[2])
    hits = request_pick(screen.viewer, x, y, round(Int, range), true)
    out = Tuple{AbstractPlot, Int}[]
    for (pid, idx0) in hits
        plt = get(screen.id_to_plot, pid, nothing)
        !isnothing(plt) && push!(out, (plt, Int(idx0) + 1))
    end
    return out
end
