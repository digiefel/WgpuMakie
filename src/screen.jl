# # The screen
#
# `describe!` writes what changed in the figure. The viewer's library, which `Desktop` calls, reads it and draws the figure in a window or
# into a picture:
#
#                          user moves the pointer, types, scrolls
#            ┌─────────────────────────────────────────────────────────────────┐
#            ▼                                                                 │
#     Makie's events ──▶ axis, camera ──▶ figure ──▶ describe! ──▶ library ──▶ window
#                                           ▲                          │
#     code of the user, such as `x[] = 3` ──┘                          └─────▶ picture, for `save`
#
# One task, `show_windows`, does this for all figures with a window, each time that its screen shows a new frame. It runs on
# Julia's main thread, as the code of the user does, because that code can change a figure at any time. A figure in a webpage
# has a task of its own, `show_web_window`. The thread of the library then draws the figures that changed. So while the REPL computes
# or Julia collects garbage, zooming waits, and the window still follows its size, shows its figure and closes. On macOS, the
# window belongs to the main thread and waits too.

"""
    ScreenConfig(; title, visible, px_per_unit, size, scroll, toolbar, fps, folder, transition, gbaa, fxaa, msaa)

Configuration options for `WgpuMakie.Screen` and `WgpuMakie.activate!`.

- `title::String = "WgpuMakie"`: The title of the window, and of a webpage that `save` writes.
- `visible::Bool = true`: Show the native viewer window when true; run offscreen when false.
- `px_per_unit = automatic`: The pixels for each unit of the figure in `colorbuffer` and in saved
  images. `automatic` takes the scale of the screen: of the window when the figure has one, else of
  the main monitor, such as 2 on a Retina display. A window always draws at the scale of its screen.
- `size::Tuple{Int, Int} = (800, 600)`: Fallback window size when a scene reports no area.
- `scroll::Symbol = :zoom`: What a scroll over an axis does, with a mouse wheel or with two
  fingers on a touchpad. `:zoom` zooms around the pointer, and `:pan` moves the axis in the
  direction of the scroll. A scroll with Cmd or Ctrl held and a pinch on a touchpad always zoom.
  Holding x or y limits a zoom or a pan to that direction.
- `toolbar::Bool = true`: Show the bar with the tools above the figure in a window.
- `fps::Bool = false`: Show how many frames the window drew in the last second. A window draws only
  when something changes, so the number is the speed of a zoom or a scroll while it goes on.
- `folder::Union{Nothing, String} = nothing`: For a figure that `save` writes as a webpage, put the viewer and the large arrays into this
  folder, which several figures can share. It is relative to the HTML file. Without it, everything is in that file.
- `transition::Float64 = 0`: How many seconds an open window or webpage takes to turn one figure into the next one that it displays,
  as [`play!`](@ref) does for a change of one figure. With 0, the next figure shows at once. It also does if it has other axes or
  colorbars than the figure before, if that one showed for less than this time, for example while the user holds a key that goes
  through many figures, and in a browser whose user asked for less motion.
- `gbaa::Bool = true`: Smooth the edges of `lines!`, `scatter!` and the plots made of them, in 2D and 3D. Each pixel of an opaque line or marker saves where the
  edges of the shape are, and when the frame is finished, the pixels at an edge take their share of the color beside them. This is *geometry buffer antialiasing*.
- `fxaa::Bool = true`: Smooth the edges of `mesh!`, `surface!`, `poly!`, `band!` and all other plots made of meshes, in 2D and 3D, by looking for jagged edges in the
  colors of the finished frame. With `gbaa = false`, it does the same for opaque lines and markers. As in GLMakie, `fxaa = false` in one plot leaves out that plot.
- `msaa::Bool = false`: Draw four samples for each pixel and show their mean, for all plots. `fxaa` then does nothing. This gives the most even edges, also where
  something transparent covers them, and takes several times the graphics memory for a frame.

With all three off, every edge is hard except those of `text!`. The number of points never changes which of them is used.
"""
mutable struct ScreenConfig
    title::String
    visible::Bool
    px_per_unit::Union{Makie.Automatic, Float32}
    size::Tuple{Int, Int}
    scroll::Symbol
    toolbar::Bool
    fps::Bool
    folder::Union{Nothing, String}
    transition::Float64
    gbaa::Bool
    fxaa::Bool
    msaa::Bool

    function ScreenConfig(
        title::AbstractString,
        visible::Bool,
        px_per_unit::Union{Makie.Automatic, Real},
        size::Tuple{Integer, Integer},
        scroll::Symbol,
        toolbar::Bool = true,
        fps::Bool = false,
        folder::Union{Nothing, AbstractString} = nothing,
        transition::Real = 0,
        gbaa::Bool = true,
        fxaa::Bool = true,
        msaa::Bool = false,
    )
        scroll in (:zoom, :pan) || throw(ArgumentError("scroll must be :zoom or :pan, not :$scroll"))
        transition >= 0 || throw(ArgumentError("A transition can't take $transition seconds."))
        return new(
            String(title),
            visible,
            px_per_unit isa Real ? Float32(px_per_unit) : px_per_unit,
            (Int(size[1]), Int(size[2])),
            scroll,
            toolbar,
            fps,
            folder,
            transition,
            gbaa,
            fxaa,
            msaa,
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
    Screen(; screen_config...)
    Screen(send; screen_config...)

The Makie screen of WgpuMakie. It draws figures in a window, in a webpage and into pictures. `screen_config` takes the keywords of
[`ScreenConfig`](@ref); the others have the values set by `WgpuMakie.activate!` or the theme.

As in GLMakie, `display(fig)` shows each new figure in the window that is already open, `Screen()` is another window, and
`display(screen, fig)` shows `fig` on `screen` in place of the figure there before:

```julia
screen = display(WgpuMakie.Screen(; transition = 0.3), fig)
display(screen, next_fig)
```

With a function `send`, the figures show in a webpage, or wherever else the viewer for browsers runs. JavaScript starts that viewer with
`openViewer` of `web/window.js`.

```julia
screen = WgpuMakie.Screen() do bytes
    write(connection, bytes)
end
display(screen, fig)
```

`send` is called with the bytes of each message for the viewer: first those that draw the whole figure, and then a message for each
change. Each one builds on those before it, so the viewer needs all of them, in order. The calls of `send` do not overlap.
Call [`confirm!`](@ref) once the viewer has applied messages, so that `screen` sends no more than the viewer and the connection can
keep up with. Changes that have to wait go together, in one update. Give the messages of the viewer to [`receive!`](@ref).
The webpage chooses the size of the figures; before it has told one, the first figure keeps its own.

`close(screen)` ends the updates, and `display(screen, fig)` starts them again.

While the pointer is over a figure, a bar in its corner has tools to zoom, to select points and to read their values: see
[`Tools`](@ref). The user can also drag the legends and plots of a figure to another place: see [`Move`](@ref).
In a figure of Grafico, the plus button of the bar adds text and shapes, and another button opens Grafico's plot editor.
"""
mutable struct Screen <: Makie.MakieScreen
    config::ScreenConfig
    scene::Union{Nothing, Scene}
    figure::Union{Nothing, Makie.Figure}
    # What the library was told about the figure, and the figure there.
    description::Description
    drawing::Union{Nothing, Desktop.Figure, WebFigure}
    window::Union{Nothing, Desktop.Window, WebWindow}
    # What the screen opens in place of a window, if its figures show in a browser.
    const web_window::Union{Nothing, WebWindow}
    # Where `colorbuffer` draws.
    picture::Union{Nothing, Desktop.Picture}
    # The screen that draws pictures of a figure that shows in a browser, because Julia can't read what the browser drew.
    unseen::Union{Nothing, Screen}
    # The screen that draws the frames of a video: see `recorder!`.
    recorder::Union{Nothing, Screen}
    # In a recorder, the time in the video of its next frame, in seconds.
    video_time::Union{Nothing, Float64}
    # The time of the next try after the figure could not be drawn.
    next_try::Float64
    # The times of the first and of the last tick of the figure, by `time_ns()`.
    opened::UInt64
    ticked::UInt64
    # Whether the figure got a new frame since its last tick, which the next tick tells.
    is_new::Bool
    # The time of the last change of the figure and of the last input.
    changed::Float64
    # When the screen got its figure, and when the last of its transitions ends, at the latest: see `play!`.
    shown::Float64
    plays_until::Float64
    open::Bool
    closed::Base.Event
    # Tells when the window or the browser got a change of the figure.
    updated::Observable{Nothing}
    # What Grafico's panel of the plot editor asks of a window.
    services::NamedTuple
    # The tools over the figure, once the user has moved the pointer there or the figure has a selection.
    tools::Union{Nothing, Tools}
    # What Makie's `on` gives for the selection of the figure, to stop it with `off`.
    selection_listener::Any
    # How many frames the window draws in a second, if the user wants to see it.
    rate::Union{Nothing, FrameRate}
    # The elevation and the azimuth of each 3D axis before the user turned it.
    views::IdDict{Makie.Axis3, NTuple{2, Float64}}
    # The Cmd keys that the user holds during a click, while Makie takes them for Ctrl.
    cmd::Vector{Makie.Keyboard.Button}
end

# Makie calls this for `display(fig)`, where all figures share one window.
function Screen(scene::Scene, config::ScreenConfig)
    config.visible || return Screen(scene, config, nothing)
    return @lock FIGURE_LOCK begin
        shared = SHARED_WINDOW[]
        if !isnothing(shared) && !isnothing(shared.window) && isopen(shared.window)
            shared.config = config
            shared
        else
            ## The user has closed the window, and `show_windows` has not seen it yet.
            isnothing(shared) || close(shared)
            SHARED_WINDOW[] = Screen(scene, config, nothing)
        end
    end
end
# Makie calls this for pictures, and tells their format.
function Screen(scene::Union{Nothing, Scene}, config::ScreenConfig, format, args...; web_window = nothing)
    updated = Observable(nothing)
    screen = Screen(config, scene, nothing, Description(), nothing, nothing, web_window, nothing, nothing, nothing, nothing, 0.0, time_ns(), time_ns(), false, 0.0, 0.0, 0.0, true, Base.Event(), updated, window_services(updated), nothing, nothing, nothing, IdDict{Makie.Axis3, NTuple{2, Float64}}(), Makie.Keyboard.Button[])
    screen.description = new_description(screen)
    format == Makie.GLNative && recorder!(screen, scene)
    return screen
end
Screen(; screen_config...) = Screen(nothing, Makie.merge_screen_config(ScreenConfig, Dict{Symbol, Any}(screen_config)), nothing)
Screen(send::Function; screen_config...) =
    Screen(nothing, Makie.merge_screen_config(ScreenConfig, Dict{Symbol, Any}(screen_config)), nothing; web_window = WebWindow(send))
# How to smooth the edges.
smoothing(settings::Union{ScreenConfig, Description}) = (; settings.gbaa, settings.fxaa, settings.msaa)
new_description(screen::Screen) = Description(; smoothing(screen.config)..., tell = () -> end_rest!(screen))
# A `WebWindow` looks at its figure again and again.
end_rest!(screen::Screen) = screen.window isa Desktop.Window ? Desktop.end_rest!(screen.window) : nothing

Base.show(io::IO, screen::Screen) = print(io, "WgpuMakie.Screen(", isopen(screen) ? "open" : "closed", ")")
Base.isopen(screen::Screen) = screen.open
Base.size(screen::Screen) = isnothing(screen.scene) ? screen.config.size : size(screen.scene)
Makie.isvisible(screen::Screen) = screen.config.visible

function Makie.apply_screen_config!(screen::Screen, config::ScreenConfig, scene::Scene, format = nothing, args...)
    screen.config = config
    format == Makie.GLNative && recorder!(screen, scene)
    set_scroll!(screen)
    ## The figure tells the viewer about these settings only at the start.
    screen.drawing isa Desktop.Figure && smoothing(screen.description) != smoothing(config) && @lock FIGURE_LOCK start_drawing!(screen)
    return screen
end
# Let a scroll over the axes zoom or pan, as the setting `scroll` says.
function set_scroll!(screen::Screen)
    isnothing(screen.figure) && return
    foreach(block -> block isa Makie.Axis && _set_scroll!(block, Val(screen.config.scroll)), screen.figure.content)
    return
end

const MAIN_SCALE = Base.OncePerProcess{Float64}(Desktop.main_scale)

function Makie.px_per_unit(screen::Screen)::Float64
    scale = screen.config.px_per_unit
    scale isa Makie.Automatic || return scale
    return isnothing(screen.window) ? MAIN_SCALE() : screen.window.scale
end

# ## Showing a figure

# The screen of `display(fig)`, and all screens with a window or a `WebWindow`, both under `FIGURE_LOCK`.
const SHARED_WINDOW = Ref{Union{Nothing, Screen}}(nothing)
const SCREENS = Screen[]
const SHOWING = Ref{Union{Nothing, Task}}(nothing)

function Base.display(screen::Screen, scene::Scene; figure = nothing, unused...)
    @lock FIGURE_LOCK begin
        attach!(screen, scene, figure)
        Makie.push_screen!(scene, screen)
        ## A webpage decides itself whether it is visible.
        screen.config.visible || !isnothing(screen.web_window) || return screen
        isnothing(screen.window) && open_window!(screen)
        if !isnothing(screen.figure) && isnothing(screen.selection_listener)
            screen.selection_listener = Makie.on(selected -> highlight_selection!(screen, selected), selection(screen.figure); update = true)
        end
        Makie.events(scene).window_open[] = true
        take_events!(screen)
        tell_library!(screen)
        ## The thread of the library draws the figure in the window, just after `display` returns.
        Desktop.show!(screen.window, screen.drawing)
        if screen.window isa Desktop.Window && (isnothing(SHOWING[]) || istaskdone(SHOWING[]))
            SHOWING[] = Desktop.start_on_main_thread(show_windows)
        end
    end
    return screen
end

# Makie's own methods leave out the figure, so its editor and the setting `scroll` would not work.
function Base.display(screen::Screen, figure::Makie.FigureLike; update = true, unused...)
    return @lock FIGURE_LOCK begin
        update && Makie.update_state_before_display!(figure)
        display(screen, Makie.get_scene(figure); figure = Makie.get_figure(figure), unused...)
    end
end
function Makie.colorbuffer(screen::Screen, format::Makie.ImageStorageFormat; settings...)
    is_frame = format == Makie.GLNative && !isnothing(screen.recorder)
    picture = Makie.colorbuffer(is_frame ? screen.recorder : screen; px_per_unit = Makie.px_per_unit(screen), settings...)
    return format == Makie.GLNative ? Makie.jl_to_gl_format(picture) : picture
end

function Makie.backend_show(::Screen, ::IO, ::MIME"image/svg+xml", ::Scene, figure = nothing)
    return error("WgpuMakie saves figures as PNG files, and as webpages with the ending `.html`.")
end

Makie.backend_showable(::Type{Screen}, ::MIME"image/png") = true
Makie.backend_showable(::Type{Screen}, ::MIME"image/jpeg") = true

function attach!(screen::Screen, scene::Scene, figure)
    ## `save` passes on what the user gave it, for example the result of `scatter(…)`, which contains the figure.
    is_next = screen.scene !== scene
    figure = something(Makie.get_figure(figure), is_next ? nothing : screen.figure, Some(Makie.get_figure(scene)))
    if is_next
        turns = start_from_old!(screen, figure)
        leave!(screen)
        if turns
            play_next!(screen, screen.config.transition, share -> share^2 * (3 - 2share))
        elseif !isnothing(screen.drawing)
            start_drawing!(screen)
        end
        isnothing(screen.window) || fit!(screen.window, screen, scene)
    end
    if screen.figure !== figure
        ## The ticks of each figure count from its own start.
        screen.shown, screen.opened, screen.ticked = time(), time_ns(), time_ns()
    end
    screen.scene, screen.figure = scene, figure
    screen.config.fps && isnothing(screen.rate) && (screen.rate = FrameRate(size(scene)))
    screen.open = true
    set_scroll!(screen)
    return
end

# Whether the window turns its figure into `next`. The library then has the last changes and the names of the old one.
function start_from_old!(screen::Screen, next)
    seconds = screen.config.transition
    is_wanted = seconds > 0 && !isnothing(screen.window) && !wants_less_motion(screen.window)
    (is_wanted && !isnothing(screen.scene) && time() >= max(screen.shown + seconds, screen.next_try)) || return false
    axes_of(screen.figure) == axes_of(next) || return false
    try
        tell_names!(screen)
    catch
        ## The old figure can't be drawn, for example because an attribute has a wrong value. That is no reason to refuse the next one.
        return false
    end
    return true
end
axes_of(::Nothing) = DataType[]
axes_of(figure::Makie.Figure) = [typeof(block) for block in figure.content if block isa Union{Makie.AbstractAxis, Makie.Colorbar}]
wants_less_motion(::Desktop.Window) = false

# Take the screen off its figure. The window goes on to show it until it gets another one.
function leave!(screen::Screen)
    scene = screen.scene
    unfollow!(screen.tools)
    isnothing(screen.selection_listener) || Makie.off(screen.selection_listener)
    isnothing(screen.unseen) || empty!(screen.unseen)
    isnothing(scene) || drop_recorder!(screen, scene)
    screen.scene = screen.figure = screen.tools = screen.rate = screen.unseen = screen.selection_listener = nothing
    empty!(screen.views)
    isnothing(scene) && return
    filter!(other -> other !== screen, scene.current_screens)
    ## Other screens can show the same figure.
    isempty(scene.current_screens) && (Makie.events(scene).window_open[] = false)
    return
end

# Give the window the title and the size for the next figure.
function fit!(window::Desktop.Window, screen::Screen, scene::Scene)
    Desktop.title!(window, screen.config.title)
    resize!(window, size(scene)...)
    return
end

# Start with an empty figure in the library, for the window or for a picture.
function start_drawing!(screen::Screen, target = something(screen.window, screen.picture))
    forget!(screen.description)
    screen.description = new_description(screen)
    old, screen.drawing = screen.drawing, new_drawing(target)
    isnothing(screen.window) || Desktop.show!(screen.window, screen.drawing)
    isnothing(old) || close(old)
    return
end

new_drawing(target) = Desktop.Figure(Desktop.device(), target)

function open_window!(screen::Screen)
    isnothing(screen.web_window) || return open_window!(screen, screen.web_window)
    screen.window = Desktop.Window(screen.config.title, size(screen.scene)...)
    push!(SCREENS, screen)
    ## A shader fits one order of colors, and the window may have another one than the pictures so far.
    if isnothing(screen.drawing) || screen.drawing.is_bgra != screen.window.is_bgra
        start_drawing!(screen)
    end
    screen.window.resized = () -> lay_out!(screen)
    screen.closed = Base.Event()
    return
end

# Makie calls these when it changes the figure. `describe!` finds the change, and the window shows it with its next frame.
Base.insert!(screen::Screen, ::Scene, @nospecialize(plot::AbstractPlot)) = mark!(screen.description)
Base.delete!(screen::Screen, ::Scene, @nospecialize(plot::AbstractPlot)) = mark!(screen.description)
Base.delete!(screen::Screen, ::Scene) = mark!(screen.description)

# Makie resized the figure, so the window gets the same size.
function Base.resize!(screen::Screen, width::Integer, height::Integer)
    isnothing(screen.window) || resize!(screen.window, width, height)
    return
end

function Base.empty!(screen::Screen)
    @lock FIGURE_LOCK begin
        isnothing(screen.window) || Desktop.show!(screen.window, nothing)
        isnothing(screen.drawing) || close(screen.drawing)
        screen.drawing = nothing
        forget!(screen.description)
        leave!(screen)
    end
    return
end

function Base.close(screen::Screen; reuse = false)
    @lock FIGURE_LOCK begin
        screen.open || return
        screen.open = false
        window = screen.window
        SHARED_WINDOW[] === screen && (SHARED_WINDOW[] = nothing)
        filter!(other -> other !== screen, SCREENS)
        screen.window = nothing
        isnothing(window) || close(window)
        empty!(screen)
        notify(screen.closed)
    end
    return
end

"""
    wait(screen::WgpuMakie.Screen)

Wait until the window of `screen` closes.
"""
Base.wait(screen::Screen) = (isopen(screen) && !isnothing(screen.window) && wait(screen.closed); screen)

# ## The frames of the windows

function show_windows()
    in_windows() = filter(screen -> screen.window isa Desktop.Window, SCREENS)
    while !isempty(in_windows())
        ## While another task changes a figure, the windows keep their last frame.
        if trylock(FIGURE_LOCK)
            try
                Desktop.take_input!()
                foreach(show_changes!, in_windows())
            finally
                unlock(FIGURE_LOCK)
            end
        end
        wait(Desktop.LOOK)
    end
    return
end

# Take what the user did, and tell the library what changed in the figure.
function show_changes!(screen::Screen)
    isopen(screen.window) || return close(screen)
    screen.window.refreshed || return
    screen.window.refreshed = false
    try
        take_events!(screen)
        state = screen.is_new ? Makie.RegularRenderTick : Makie.SkippedRenderTick
        ## The browser waits for an answer to each step, also if it changed nothing.
        screen.window isa WebWindow && screen.window.taken != screen.description.answered && mark!(screen.description)
        screen.is_new = false
        ## The time of a rest is no step of an animation.
        is_rested = screen.window isa Desktop.Window && screen.window.rested
        is_rested && (screen.ticked = time_ns() - round(UInt64, 1.0e9 / screen.window.clock.rate))
        is_rested && (screen.window.rested = false)
        screen.ticked = Makie.next_tick!(Makie.events(screen.scene).tick, state, screen.opened, screen.ticked)
    catch error
        @error "A listener of the figure's events failed" exception = (error, catch_backtrace())
    end
    ## A listener can close the window.
    isnothing(screen.window) && return
    if screen.window.has_failed
        try
            Desktop.check(screen.drawing, 0)
        catch error
            @error "Failed to draw the figure" exception = error
        end
        try_later!(screen)
    end
    time() < screen.next_try && return
    try
        isnothing(screen.tools) || update_tools!(screen.tools, screen)
    catch error
        @error "The tools over the figure failed" exception = (error, catch_backtrace())
        unfollow!(screen.tools)
        screen.tools = nothing
        mark!(screen.description)
    end
    isnothing(screen.rate) || (screen.rate.is_next[] = true)
    try
        (@atomic screen.description.changed) && tell_library!(screen)
    catch error
        @error "Failed to describe the figure" exception = (error, catch_backtrace())
        try_later!(screen)
    end
    screen.window isa Desktop.Window && may_rest(screen) && start_rest!(screen)
    return
end
# A window rests a second after the last input and change. It goes on while something needs each refresh of the screen: an animation that
# listens to the ticks, a key that turns a 3D scene, and a figure that could not be drawn.
function may_rest(screen)
    is_busy = time() - screen.changed < 1 || time() < screen.next_try
    return !is_busy && !needs_ticks(Makie.events(screen.scene))
end
# While a window rests, its figure has no textures, and the last picture of `colorbuffer` is gone. Whatever draws makes them again and ends
# the rest, so that they go when the window rests again.
function start_rest!(screen)
    Desktop.rest!(screen.drawing)
    isnothing(screen.picture) || close(screen.picture)
    screen.picture = nothing
    @atomic screen.window.rests = true
    ## Another thread can change the figure before the window rests.
    (@atomic screen.description.changed) && Desktop.end_rest!(screen.window)
    return
end
# Makie's 3D camera listens to the ticks too, but moves only while the user holds a key, and a `VideoClock` needs those of a video alone.
needs_ticks(events) = any(((_, listener),) -> !(listener isa Union{Makie.CameraLift, VideoClock}) || !isempty(events.keyboardstate), events.tick.listeners)
# Start again after a failure. Until then the window keeps its last frame.
function try_later!(screen)
    start_drawing!(screen)
    screen.next_try = time() + 1
    return
end

# macOS shows a window at its new size when this returns and the library has drawn the figure. Elsewhere, the library
# shows the old layout until `show_windows` has told it the new one.
function lay_out!(screen::Screen)
    (isnothing(screen.window) || !trylock(FIGURE_LOCK)) && return
    try
        show_changes!(screen)
    finally
        unlock(FIGURE_LOCK)
    end
    return
end

# A drag with the tool for selecting, or with a new text or shape, is for the tools, so the browser moves no axis then.
function find_movable!(screen::Screen)
    (; window, tools) = screen
    window isa WebWindow && !isnothing(screen.figure) || return
    screen.description.steps = window.taken
    is_for_tools = !isnothing(tools) && (tools.selects || !isnothing(tools.adds))
    is_for_tools ? empty!(screen.description.movable) : find_movable!(screen.description, screen.figure)
    find_scrolls!(empty!(screen.description.scrolls), screen.scene)
    return
end

# What the viewer draws over the figure.
over(screen::Screen) = filter(!isnothing, (screen.tools, screen.rate))

# Tell the library what changed in the figure. The library's thread then draws it.
function tell_library!(screen::Screen)
    try
        batch, has_changed = screen.description.batch, @atomic screen.description.changed
        find_movable!(screen)
        tell_typing!(screen.window, screen.drawing, selected_text(screen.scene, screen.tools))
        describe!(screen.description, screen.scene; over = over(screen), screen.figure)
        ## Names and ticks cost time, and only a transition needs them.
        screen.description.transitions = now(screen) < screen.plays_until
        isempty(batch) && !has_changed && return
        if !isempty(batch)
            screen.changed = time()
            Desktop.tell!(screen.drawing, batch.bytes, screen.description.new_arrays; last = batch.used)
            empty!(screen.description.new_arrays)
            screen.is_new = true
        end
    catch
        ## An attribute can have a wrong value. By then the description counts changes as told that the library never got.
        start_drawing!(screen)
        rethrow()
    end
    isnothing(screen.window) || wake(screen.window)
    notify(screen.updated)
    return
end

# ## Transitions and animations

"""
    play!(change!, figure, shader = Shader(); duration = 1, ease = identity)

Call `change!()`, which changes `figure`, and let the open windows and the videos of `record` turn the figure into its new version within `duration`
seconds:

```julia
play!(fig, Shader(Makie.Text => Shaders.Write); duration = 0.8) do
    limits!(ax, 0, 5, 0, 1)
    ax.title = "The first five seconds"
    plot.color = :orange
end
```

[`Shader`](@ref) says how the plots get to their new version. Without it, what both versions have moves and changes its colors, ticks shrink, their labels
fade, other texts melt, and all else fades. `shader` can also be a single [`Transition`](@ref) for all plots, such as `Shaders.Fade`.

The function returns the result of `change!` at once. The library plays the transition with its own thread, so it runs at the full rate of the screen
also while Julia computes. For Makie, the figure is the new one from the start: a click finds what is coming.

Several transitions can play at once. Each moves only the plots and axes that its `change!` changes, in its own time:

```julia
play!(() -> points[] = next_points, fig; duration = 2)
play!(() -> ax.title = "Next points", fig, Shader(Makie.Text => Shaders.Melt); duration = 0.5)
```

If a later `play!` changes a plot that is still moving, this plot goes on from where it is, in the time of the later one. A change without `play!`, for
example when the user zooms, shows at once. If it changes a plot or an axis that is moving, it moves the end of that transition instead.

In a video, the transition takes `duration` seconds of the video, however long each frame takes to draw:

```julia
record(fig, "zoom.mp4", 1:75; framerate = 50) do frame
    frame == 26 && play!(() -> limits!(ax, 0, 5, 0, 1), fig; duration = 0.5)
end
```

`ease(share)` says how much of the change has happened after a `share` of the time, both from 0 to 1. [`part_name`](@ref) says which parts of the
two versions belong together.
"""
function play!(change!, figure, shader = Shader(); duration::Real = 1, ease = identity)
    duration >= 0 || throw(ArgumentError("A transition can't take $duration seconds."))
    shader, figure = Shader(shader), Makie.get_figure(figure)
    is_animation(shader) && throw(ArgumentError("An animation has no end that a change of the figure could give. Start it with `play!(figure, shader)`."))
    check_parts(shader, figure)
    scene = Makie.get_scene(figure)
    screens = filter(screen -> screen.scene === scene && !isnothing(screen.window) && isopen(screen), SCREENS)
    for screen in scene.current_screens
        screen isa Screen && !isnothing(screen.recorder) || continue
        ## Makie gives a recorder only the scene, but the names of the parts come from the figure.
        attach!(screen.recorder, scene, figure)
        push!(screens, screen.recorder)
    end
    ## The windows wait until the change is complete.
    return @lock FIGURE_LOCK begin
        ## This also tells them about an earlier transition that no frame shows yet.
        foreach(tell_names!, screens)
        ## The plots that disappear need their transitions too. Besides, a function that can't run fails before the figure changes.
        set_transitions!(figure, shader)
        result = change!()
        set_transitions!(figure, shader)
        foreach(screen -> play_next!(screen, duration, ease), screens)
        ## So what Julia changes after this `play!`, even before the next frame, is no part of the transition.
        foreach(tell_library!, screens)
        result
    end
end

"""
    play!(figure, shader) -> RunningAnimation

Let plots of `figure` move as the [`Animation`](@ref)s of `shader` say, for as long as the figure shows or until `close(animation)`. A plot that already
has an animation gets the new one instead.

```julia
animation = play!(fig, Shader(Scatter => Animation(elements = drift, pixels = glow)))
close(animation)
```

It shows in windows, in webpages and in the videos of `record`.
"""
function play!(figure, shader::Union{Shader, Transition, Animation})
    shader, figure = Shader(shader), Makie.get_figure(figure)
    is_animation(shader) || throw(ArgumentError("A transition needs a change of the figure: `play!(figure, shader) do … end`."))
    check_parts(shader, figure)
    return @lock FIGURE_LOCK begin
        plots = [plot => PlotAnimation(plot, animation) for (plot, animation) in choose_shaders(shader, figure)]
        isempty(plots) && throw(ArgumentError("The figure has no plot for this shader."))
        for (plot, animation) in plots
            ANIMATED[plot] = animation
            notify(plot.attributes.onchange)
        end
        RunningAnimation([WeakRef(plot) => animation for (plot, animation) in plots])
    end
end
const EASE_LENGTH = 101

# Let the next description have all parts, with the names that they have now.
name_all!(screen::Screen) = (screen.description.transitions = true; empty!(screen.description.names); nothing)

# A transition starts from the version of the figure that the library has with its names, and ends at the version after `play_next!`.
tell_names!(screen::Screen) = (name_all!(screen); tell_library!(screen))
function play_next!(screen::Screen, duration, ease)
    name_all!(screen)
    screen.plays_until = max(screen.plays_until, now(screen) + duration)
    screen.description.play = (duration, Float32[ease(share) for share in range(0, 1; length = EASE_LENGTH)], isnothing(screen.video_time) ? 0 : 1)
    mark!(screen.description)
    return
end

# ## What the user does

function take_events!(screen::Screen)
    for event in Desktop.events!(screen.window)
        screen.changed = time()
        if isnothing(screen.tools) && screen.config.toolbar && event isa Desktop.Moved
            screen.tools = Tools(screen)
            ## Their scenes are new, so nothing else tells the description about them.
            mark!(screen.description)
        end
        ## An event that fails must not stop those after it. If Makie doesn't hear that the user released a button, a drag never ends.
        is_used = try
            !isnothing(screen.tools) && use!(screen.tools, screen, event)
        catch error
            @error "A tool over the figure failed" exception = (error, catch_backtrace())
            false
        end
        try
            is_used || take_event!(screen, Makie.events(screen.scene), event)
        catch error
            @error "A listener of the figure's events failed" exception = (error, catch_backtrace())
        end
    end
    return
end

function take_event!(screen, events, event::Desktop.Resized)
    min(event.width, event.height) > 0 || return
    size = round.(Int, (event.width, event.height) ./ screen.window.scale)
    size == widths(events.window_area[]) || (events.window_area[] = Makie.Rect2i(0, 0, size...))
    return
end
function take_event!(screen, events, event::Desktop.Moved)
    scale = screen.window.scale
    events.mouseposition[] = (event.x / scale, (screen.window.height - event.y) / scale)
    return
end
# Makie numbers the buttons of the mouse and the keys as GLFW does.
function take_event!(screen, events, event::Desktop.ButtonPressed)
    is_left = event.button == Int(Makie.Mouse.left)
    is_left && event.pressed && remember_views!(screen)
    ## Makie resets an axis at a click with Ctrl, which on macOS is a click with the right button. So during a
    ## click with Cmd, Makie hears of Ctrl instead.
    cmd = is_left && event.pressed ? filter(in(events.keyboardstate), [Keyboard.left_super, Keyboard.right_super]) : Keyboard.Button[]
    if !isempty(cmd) && !(Keyboard.left_control in events.keyboardstate)
        screen.cmd = cmd
        foreach(key -> press!(events, key, Keyboard.release), cmd)
        press!(events, Keyboard.left_control, Keyboard.press)
    end
    ## Makie resets the zoom of a 3D axis, and leaves how the user turned it. This turns it back.
    is_reset = is_left && event.pressed && !isempty(intersect((Keyboard.left_control, Keyboard.right_control), events.keyboardstate))
    is_reset && turn_back!(screen, events.mouseposition[])
    events.mousebutton[] = Makie.MouseButtonEvent(Makie.Mouse.Button(event.button), event.pressed ? Makie.Mouse.press : Makie.Mouse.release)
    if is_left && !event.pressed && !isempty(screen.cmd)
        press!(events, Keyboard.left_control, Keyboard.release)
        foreach(key -> press!(events, key, Keyboard.press), screen.cmd)
        screen.cmd = Keyboard.Button[]
    end
    return
end

# The user turns a 3D axis with the left button. So before the first press, each axis is as the code left it.
axes_3d(screen) = isnothing(screen.figure) ? Makie.Axis3[] : filter(block -> block isa Makie.Axis3, screen.figure.content)
remember_views!(screen) = foreach(axis -> get!(() -> (axis.elevation[], axis.azimuth[]), screen.views, axis), axes_3d(screen))
function turn_back!(screen, place)
    for axis in axes_3d(screen)
        place in Rect2f(place_of(axis.scene)[2]...) || continue
        axis.elevation[], axis.azimuth[] = screen.views[axis]
    end
    return
end

take_event!(screen, events, event::Desktop.KeyPressed) = press!(events, Makie.Keyboard.Button(event.key), Makie.Keyboard.Action(Int(event.action)))
press!(events, key, action) = (events.keyboardbutton[] = Makie.KeyEvent(key, action); nothing)
take_event!(screen, events, event::Desktop.Typed) = (events.unicode_input[] = event.character; nothing)
take_event!(screen, events, event::Desktop.Entered) = (events.entered_window[] = event.inside; nothing)
take_event!(screen, events, event::Desktop.Focused) = (events.hasfocus[] = event.focused; nothing)
take_event!(screen, events, event::Desktop.Dropped) = (events.dropped_files[] = event.files; nothing)

# A touchpad tells how many points the fingers moved, and a wheel how many steps it turned.
function take_event!(screen, events, event::Desktop.Scrolled)
    wheel = event.phase === :wheel
    steps = (event.x, event.y) .* (wheel ? 1.0 : screen.window.scale / PIXELS_PER_SCROLL_STEP)
    Base.ScopedValues.with(() -> give_scroll!(screen, events, steps), FINGERS => wheel ? nothing : (; event.phase, points = event.y))
    return
end
# Two fingers that move apart zoom as a scroll with Ctrl held does, by as much as they moved.
function take_event!(screen, events, event::Desktop.Pinched)
    held = Keyboard.left_control in events.keyboardstate
    held || press!(events, Keyboard.left_control, Keyboard.press)
    give_scroll!(screen, events, (0.0, log(max(1 + event.growth, 1.0e-3)) / -log(1 - ZOOM_PER_STEP)))
    held || press!(events, Keyboard.left_control, Keyboard.release)
    return
end
# Fingers on a touchscreen move an axis: see `FingerShift`. Over contents that scroll, the browser has already found where they stop, as for a touchpad.
function take_event!(screen, events, event::Desktop.Shifted)
    ax = axis_with(screen, event.scene)
    if isnothing(ax)
        points = event.y / screen.window.scale
        steps = (0.0, points / PIXELS_PER_SCROLL_STEP)
        points == 0 || Base.ScopedValues.with(() -> give_scroll!(screen, events, steps), FINGERS => (; phase = :unknown, points))
        return
    end
    Makie.process_axis_event(ax, FingerShift(Vec2d(event.x, -event.y) ./ screen.window.scale))
    return
end
function take_event!(screen, events, event::Desktop.Zoomed)
    ax = axis_with(screen, event.scene)
    isnothing(ax) && return
    place = Makie.viewport(ax.scene)[]
    Makie.process_axis_event(ax, FingerZoom(Vec2d(event.x, event.y), (Vec2d(events.mouseposition[]) .- minimum(place)) ./ widths(place)))
    return
end
# The axis whose scene has this number in the browser.
function axis_with(screen, number)
    isnothing(screen.figure) && return nothing
    found = findfirst(block -> block isa Makie.Axis && get(screen.description.scenes, objectid(block.scene), 0) == number, screen.figure.content)
    return isnothing(found) ? nothing : screen.figure.content[found]
end
# The share of an axis that a step of a scroll leaves out, by Makie's default for `zoomspeed`.
const ZOOM_PER_STEP = 0.1

function give_scroll!(screen::Screen, events, steps)
    set_scroll!(screen)
    events.scroll[] = clamp.(steps, -5.0, 5.0)
    return
end

# ## Pictures

function Makie.colorbuffer(screen::Screen; update = true, px_per_unit = nothing, figure = nothing)
    scene = screen.scene
    isnothing(scene) && error("The screen shows no figure")
    px = something(px_per_unit, Makie.px_per_unit(screen))
    @lock FIGURE_LOCK begin
        ## Makie would show the figure in the window of a screen that it knows, and a recorder has none.
        isnothing(screen.video_time) && Makie.push_screen!(scene, screen)
        ## Before the first frame of a video, Makie asks for a picture to see its size.
        !isnothing(screen.recorder) && isnothing(screen.recorder.drawing) && (screen = screen.recorder)
        screen = for_pictures(screen, screen.window)
        attach!(screen, scene, figure)
        width, height = max.(1, round.(Int, size(scene) .* px))
        is_bgra = !isnothing(screen.drawing) && screen.drawing.is_bgra
        picture = screen.picture
        if isnothing(picture) || (picture.width, picture.height, picture.is_bgra) != (width, height, is_bgra)
            isnothing(picture) || close(picture)
            picture = screen.picture = Desktop.Picture(Desktop.device(), width, height; is_bgra)
        end
        isnothing(screen.drawing) && start_drawing!(screen)
        ## The window can show one frame without the tools, too.
        show_alone(over(screen)) do
            isnothing(screen.video_time) ? (tell_library!(screen); Desktop.draw!(screen.drawing, picture, px)) : draw_video_frame!(screen, picture, px)
        end
        end_rest!(screen)
        colors = reinterpret(Colors.RGBA{FixedPointNumbers.N0f8}, Desktop.pixels(picture))
        return Colors.RGB{FixedPointNumbers.N0f8}.(permutedims(colors))
    end
end

# ## Videos
#
# `record` draws the frames of a video one after the other, as fast as it can. A transition in the video has to follow the time in the video, because
# the time that passes meanwhile depends on how long each frame takes. For example, take a video with 50 frames per second, of which each takes 0.1 s to draw:
#
#     frame of the video                 0        1        2        3    …    50
#     time in the video                  0.00 s   0.02 s   0.04 s   0.06 s    1 s       a transition of 1 s takes 50 frames
#     time that has passed meanwhile     0.0 s    0.1 s    0.2 s    0.3 s     5 s       by this time, it would be over after 10
#
# Makie tells the figure the time in the video before each frame, by a tick. But a window can show the figure during the recording, and its
# transitions follow the time that passes. Makie gives `record` the screen of that window. So this screen has another one for the video, its
# *recorder*, which has no window and the time of the last tick.
#
# Makie doesn't say that a video starts, but only `record` asks for the format `GLNative`. Nor does it say when a video ends, so the recorder
# stays until the figure leaves the screen or is recorded again.

struct VideoClock
    recorder::Screen
end
(clock::VideoClock)(tick) = (tick.state == Makie.OneTimeRenderTick && (clock.recorder.video_time = tick.time); nothing)

# Give `screen` a new recorder.
function recorder!(screen::Screen, scene::Scene)
    drop_recorder!(screen, scene)
    tick = Makie.events(scene).tick
    recorder = screen.recorder = Screen(scene, screen.config, nothing)
    recorder.video_time = 0.0
    Makie.on(VideoClock(recorder), tick)
    return
end
function drop_recorder!(screen::Screen, scene::Scene)
    recorder = screen.recorder
    isnothing(recorder) && return
    filter!(((_, listener),) -> !(listener isa VideoClock && listener.recorder === recorder), Makie.events(scene).tick.listeners)
    screen.recorder = nothing
    close(recorder)
    return
end
now(screen::Screen) = something(screen.video_time, time())

function draw_video_frame!(screen::Screen, picture, px)
    ## Makie tells only the screens that it knows about a new plot.
    mark!(screen.description)
    tell_library!(screen)
    Desktop.draw_now!(screen.drawing, picture, screen.video_time, px)
    return
end

# ## What is at a place

# The pieces of plots within `range` of `xy`, a place in the figure, from the nearest to the farthest.
function pieces_near(screen::Screen, xy, range)
    pieces = Tuple{AbstractPlot, Int}[]
    @lock FIGURE_LOCK begin
        isnothing(screen.drawing) && return pieces
        width, height, px = shown_size(screen)
        screen = for_pictures(screen, screen.window)
        tell_library!(screen)
        x, y, reach = floor(Int, xy[1] * px), height - 1 - floor(Int, xy[2] * px), ceil(Int, range * px)
        left, top = max(x - reach, 0), max(y - reach, 0)
        area = (left, top, min(x + reach + 1, width) - left, min(y + reach + 1, height) - top)
        min(area[3], area[4]) > 0 || return pieces
        numbers = Desktop.piece_numbers(screen.drawing, width, height, px, area)
        end_rest!(screen)
        distances = Dict{NTuple{2, UInt32}, Int}()
        for (place, number) in pairs(numbers)
            distance = (left + place[1] - 1 - x)^2 + (top + place[2] - 1 - y)^2
            (number[1] == 0 || distance > reach^2) && continue
            distances[number] = min(distance, get(distances, number, typemax(Int)))
        end
        plots = Dict(known.number => known.plot for known in values(screen.description.plots) if known.shows)
        for (number, piece) in sort!(collect(keys(distances)); by = number -> (distances[number], number))
            plot = get(plots, number, nothing)
            isnothing(plot) && continue
            ## The tools are over the figure, and no part of it.
            root = Makie.root(Makie.parent_scene(plot))
            any(part -> part.scene === root, over(screen)) && continue
            push!(pieces, (plot, Int(piece) + 1))
        end
    end
    return pieces
end
# The size of the figure in pixels, and the pixels of a point, as the user sees it.
function shown_size(screen::Screen)
    window = screen.window
    isnothing(window) || return max(window.width, 1), max(window.height, 1), window.scale
    px = Makie.px_per_unit(screen)
    return (max.(1, round.(Int, size(screen) .* px))..., px)
end

Makie.pick(scene::Scene, screen::Screen, xy::Makie.VecTypes{2}) = Makie.pick_closest(scene, screen, xy, 0)
Makie.pick_closest(scene::Scene, screen::Screen, xy, range) = something(iterate(pieces_near(screen, xy, range)), ((nothing, 0),))[1]
Makie.pick_sorted(scene::Scene, screen::Screen, xy, range) = pieces_near(screen, xy, range)

# ## In a webpage

function open_window!(screen::Screen, window::WebWindow)
    window.width > 0 || ((window.width, window.height) = size(screen.scene))
    screen.window = open!(window)
    push!(SCREENS, screen)
    start_drawing!(screen)
    fit!(window, screen, screen.scene)
    screen.closed = Base.Event()
    ## Code on the main thread can change its figures at any time, so what the browser shows follows on that thread. A server that shows
    ## a figure from another thread keeps its figure going while the REPL computes.
    follow() = show_web_window(screen, window)
    errormonitor(Threads.threadid() == 1 ? Desktop.start_on_main_thread(follow) : Threads.@spawn follow())
    return
end

# Show the figures in the browser until the screen closes. Its next opening has another timer, and another task.
function show_web_window(screen::Screen, window::WebWindow, timer = window.timer)
    while window.timer === timer
        wait(window.look)
        @lock FIGURE_LOCK screen.window === window && show_changes!(screen)
    end
    ## The connection failed.
    @lock FIGURE_LOCK isopen(window) || close(screen)
    return
end

"""
    receive!(screen, bytes)

Apply a message from the webpage that shows `screen`, such as a new size or the axis limits after a
zoom. `bytes` is one of the messages that `openViewer` gives to its `send`.
The call can return before the message is applied.
"""
receive!(screen::Screen, bytes::AbstractVector{UInt8}) = (receive!(screen.web_window, bytes); nothing)

"""
    confirm!(screen, count)

Tell `screen` that the viewer in the webpage has applied the first `count` messages given to the
`send` of the [`Screen`](@ref). A `count` lower than an earlier one changes nothing.

`screen` sends some changes before the viewer has applied the earlier ones, so that new frames come just as often over a slow
connection. How many depends on how long the confirmations take.
"""
confirm!(screen::Screen, count::Integer) = (confirm!(screen.web_window, count); nothing)

for_pictures(screen::Screen, window) = screen
function for_pictures(screen::Screen, window::WebWindow)
    unseen = screen.unseen
    if isnothing(unseen)
        unseen = screen.unseen = Screen(screen.scene, screen.config, nothing)
        width, height, px = shown_size(screen)
        unseen.picture = Desktop.Picture(Desktop.device(), width, height)
        start_drawing!(unseen)
    end
    return unseen
end
