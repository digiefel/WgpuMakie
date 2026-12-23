# # The screen of the viewer in Julia
#
# The viewer runs in the Julia process. `describe!` writes what changed in the figure, `ViewerCore` decides what to draw, and
# `Desktop` draws it in a window or into a picture:
#
#                          user moves the pointer, types, scrolls
#            ┌──────────────────────────────────────────────────────────────┐
#            ▼                                                              │
#     Makie's events ──▶ axis, camera ──▶ figure ──▶ describe! ──▶ core ──▶ window
#                                           ▲                        │
#     code of the user, such as `x[] = 3` ──┘                        └────▶ picture, for `save`
#
# One task, `show_windows`, does this for all figures with a window, once for each picture that the screen shows. It runs on
# Julia's main thread, as the code of the user does, because that code can change a figure at any time. The viewer's thread
# then draws the figures that changed: see `on_viewer_thread`. So while the REPL computes, zooming waits, and the window still
# follows its size, shows its figure and closes. On macOS, all of it waits.

"""
    JuliaScreen

A Makie screen that draws with the viewer written in Julia, for `WgpuMakie.activate!(viewer = :julia)`. It draws 2D figures
in a window and into pictures.

TODO: It lacks what the program in Rust adds to Makie: the toolbar, the plot editor, tooltips and the selection by a
rectangle. It draws no surfaces, volumes, voxels or one mesh at many places.
"""
mutable struct JuliaScreen <: Makie.MakieScreen
    config::ScreenConfig
    scene::Union{Nothing, Scene}
    figure::Union{Nothing, Makie.Figure}
    # What the viewer knows of the figure, and what it has on the graphics card.
    description::Description
    core::ViewerCore.Core
    host::Union{Nothing, Desktop.Host}
    window::Union{Nothing, Desktop.Window}
    # Where `colorbuffer` draws.
    picture::Union{Nothing, Desktop.Picture}
    # Whether the window shows the figure as the core knows it, and whether the graphics card still needs arrays from the bytes
    # of the last description. The next description takes the place of those bytes, so it has to wait.
    drawn::Bool
    waits_for_bytes::Bool
    # The last size of the window in pixels that the figure heard of, and the one that the core knows the layout for.
    told::NTuple{2, Int}
    laid_out::NTuple{2, Int}
    # Whether Julia was busy when the window last had a new size, so that waiting for a layout makes no sense.
    busy::Bool
    # Why the viewer's thread failed to draw, and the time of the next try.
    failure::Union{Nothing, CapturedException}
    next_try::Float64
    # The times of the first and of the last tick of the figure, by `time_ns()`.
    opened::UInt64
    ticked::UInt64
    open::Bool
    closed::Base.Event
    # Whether the screen takes the window of the figure displayed before it, as `display(fig)` does.
    shares_window::Bool
end

make_screen(::Val{:julia}, scene, config; shares_window) =
    JuliaScreen(config, scene, nothing, Description(), ViewerCore.Core(), nothing, nothing, nothing, false, false, (0, 0), (0, 0), false, nothing, 0.0, time_ns(), time_ns(), true, Base.Event(), shares_window)

Base.show(io::IO, screen::JuliaScreen) = print(io, "WgpuMakie.JuliaScreen(", isopen(screen) ? "open" : "closed", ")")
Base.isopen(screen::JuliaScreen) = screen.open
Base.size(screen::JuliaScreen) = isnothing(screen.scene) ? screen.config.size : size(screen.scene)
Makie.isvisible(screen::JuliaScreen) = screen.config.visible

function Makie.apply_screen_config!(screen::JuliaScreen, config::ScreenConfig, scene::Scene, args...)
    if config.viewer != :julia
        close(screen)
        return Screen(scene, config)
    end
    screen.config = config
    return screen
end

const MAIN_SCALE = Base.OncePerProcess{Float64}(() -> Desktop.on_viewer_thread(Desktop.main_scale))

function Makie.px_per_unit(screen::JuliaScreen)::Float64
    scale = screen.config.px_per_unit
    scale isa Makie.Automatic || return scale
    return isnothing(screen.window) ? MAIN_SCALE() : Desktop.scale(screen.window)
end

# ## Showing a figure

# The screen whose window the next figure takes, and all screens with a window, both under `FIGURE_LOCK`.
const SHARED_JULIA_WINDOW = Ref{Union{Nothing, JuliaScreen}}(nothing)
const JULIA_SCREENS = JuliaScreen[]
const SHOWING = Ref{Union{Nothing, Task}}(nothing)

function Base.display(screen::JuliaScreen, scene::Scene; figure = nothing, unused...)
    @lock FIGURE_LOCK begin
        attach!(screen, scene, figure)
        screen.config.visible || return screen
        isnothing(screen.window) && open_window!(screen)
        Makie.events(scene).window_open[] = true
        take_events!(screen)
        ## The window shows the figure when `display` returns.
        tell_core!(screen)
        screen.drawn = false
        Desktop.on_viewer_thread(() -> draw_window!(screen))
        if isnothing(SHOWING[]) || istaskdone(SHOWING[])
            SHOWING[] = on_main_thread(show_windows)
        end
    end
    return screen
end

function attach!(screen::JuliaScreen, scene::Scene, figure)
    figure = something(figure, screen.figure, Some(Makie.get_figure(scene)))
    if screen.scene !== scene && !isnothing(screen.host)
        start_viewer!(screen, screen.host.screen)
    end
    screen.scene, screen.figure = scene, figure
    screen.open = true
    Makie.push_screen!(scene, screen)
    isnothing(figure) || Makie.update_state_before_display!(figure)
    return
end

# Start with an empty viewer, which draws on `target`.
function start_viewer!(screen::JuliaScreen, target)
    forget!(screen.description)
    screen.description = Description()
    device = Desktop.device()
    @lock Desktop.DEVICE_LOCK begin
        isnothing(screen.host) || close(screen.host)
        screen.core, screen.host = ViewerCore.Core(), Desktop.Host(device, target)
        screen.drawn, screen.waits_for_bytes, screen.failure = false, false, nothing
    end
    return
end

function open_window!(screen::JuliaScreen)
    size = Base.size(screen.scene)
    other = screen.shares_window ? SHARED_JULIA_WINDOW[] : nothing
    if isnothing(other)
        device = Desktop.device()
        screen.window = Desktop.on_viewer_thread(() -> Desktop.Window(device, screen.config.title, size...))
    else
        window = screen.window = other.window
        Desktop.on_viewer_thread() do
            window.draw = window.resized = Returns(nothing)
            Desktop.title!(window, screen.config.title)
            resize!(window, size...)
        end
        other.window = nothing
        close(other)
    end
    screen.shares_window && (SHARED_JULIA_WINDOW[] = screen)
    push!(JULIA_SCREENS, screen)
    ## A shader fits one format of colors, and the window may have another one than the pictures so far.
    surface = screen.window.surface
    if isnothing(screen.host) || Desktop.format(screen.host.screen) != Desktop.format(surface)
        start_viewer!(screen, surface)
    end
    Desktop.on_viewer_thread() do
        screen.window.draw = () -> draw_window!(screen)
        screen.window.resized = () -> draw_new_size!(screen)
    end
    screen.closed = Base.Event()
    return
end

# Makie calls these when it changes the figure. `describe!` finds the change, and the window shows it with its next picture.
Base.insert!(::JuliaScreen, ::Scene, @nospecialize(plot::AbstractPlot)) = nothing
Base.delete!(::JuliaScreen, ::Scene, @nospecialize(plot::AbstractPlot)) = nothing
Base.delete!(::JuliaScreen, ::Scene) = nothing

# Makie resized the figure, so the window gets the same size.
function Base.resize!(screen::JuliaScreen, width::Integer, height::Integer)
    isnothing(screen.window) || (window = screen.window; Desktop.on_viewer_thread(() -> resize!(window, width, height)))
    return
end

function Base.empty!(screen::JuliaScreen)
    @lock FIGURE_LOCK begin
        isnothing(screen.host) || @lock Desktop.DEVICE_LOCK begin
            close(screen.host)
            screen.host = nothing
        end
        forget!(screen.description)
        screen.scene = screen.figure = nothing
    end
    return
end

function Base.close(screen::JuliaScreen; reuse = false)
    @lock FIGURE_LOCK begin
        screen.open || return
        screen.open = false
        scene, window = screen.scene, screen.window
        SHARED_JULIA_WINDOW[] === screen && (SHARED_JULIA_WINDOW[] = nothing)
        filter!(other -> other !== screen, JULIA_SCREENS)
        screen.window = nothing
        isnothing(window) || Desktop.on_viewer_thread(() -> close(window))
        empty!(screen)
        if !isnothing(scene)
            filter!(other -> other !== screen, scene.current_screens)
            Makie.events(scene).window_open[] = false
        end
        notify(screen.closed)
    end
    return
end

"""
    wait(screen::WgpuMakie.JuliaScreen)

Wait until the window of `screen` closes.
"""
Base.wait(screen::JuliaScreen) = (isopen(screen) && !isnothing(screen.window) && wait(screen.closed); screen)

# ## The pictures of the windows

# Start `f` as a task on Julia's main thread, where the user's code runs. The task waits while that code computes.
function on_main_thread(f)
    task = Task(f)
    task.sticky = true
    ccall(:jl_set_task_tid, Cint, (Any, Cint), task, 0) == 1 || error("Julia's main thread takes no task")
    return schedule(task)
end

# A window has a new size, for which the figure needs a layout.
const NEW_SIZE = Base.Event(true)

function show_windows()
    pause = 1 / Desktop.on_viewer_thread(Desktop.pictures_per_second)
    while !isempty(JULIA_SCREENS)
        start = time()
        Desktop.HAS_THREAD || Desktop.take_input!()
        ## While another task changes a figure, the windows keep their picture.
        if trylock(FIGURE_LOCK)
            try
                foreach(show_changes!, copy(JULIA_SCREENS))
            finally
                unlock(FIGURE_LOCK)
            end
        end
        Desktop.HAS_THREAD || Desktop.draw_windows!()
        next = Timer(_ -> notify(NEW_SIZE), max(pause - (time() - start), 0.001))
        wait(NEW_SIZE)
        close(next)
    end
    return
end

# Take what the user did, and tell the core what changed in the figure.
function show_changes!(screen::JuliaScreen)
    isopen(screen.window) || return close(screen)
    try
        take_events!(screen)
        state = screen.drawn ? Makie.SkippedRenderTick : Makie.RegularRenderTick
        screen.ticked = Makie.next_tick!(Makie.events(screen.scene).tick, state, screen.opened, screen.ticked)
    catch error
        @error "A listener of the figure's events failed" exception = (error, catch_backtrace())
    end
    ## A listener can close the window.
    isnothing(screen.window) && return
    if !isnothing(screen.failure)
        @error "Failed to draw the figure" exception = screen.failure
        try_later!(screen)
    end
    (time() < screen.next_try || screen.waits_for_bytes) && return
    try
        tell_core!(screen)
    catch error
        @error "Failed to describe the figure" exception = (error, catch_backtrace())
        try_later!(screen)
    end
    screen.drawn || Desktop.wake()
    return
end
# Start again after a failure. Until then the window keeps its picture.
function try_later!(screen)
    start_viewer!(screen, screen.window.surface)
    screen.drawn, screen.next_try = true, time() + 1
    return
end

# ## Drawing a window
#
# The viewer's thread runs these. They read no figure, except on macOS.

function draw_window!(screen::JuliaScreen)
    window = screen.window
    (isnothing(window) || (screen.drawn && !window.uncovered) || !isnothing(screen.failure)) && return
    surface = window.surface
    try
        ## A window that the user put aside has no size, and one that others cover can give no texture to draw on. The graphics
        ## card still needs the bytes.
        shows = min(surface.width, surface.height) > 0 && Desktop.is_ready!(surface)
        @lock Desktop.DEVICE_LOCK begin
            isnothing(screen.host) && return
            shows || return give_bytes!(screen)
            draw!(screen, surface, surface.width, surface.height, Desktop.scale(window))
            screen.drawn, window.uncovered = true, false
        end
    catch error
        screen.failure = CapturedException(error, catch_backtrace())
    end
    return
end

# The user drags the edge of the window. Draw the figure at the new size as soon as Julia has laid it out, or as it is if
# Julia takes longer than `LAYOUT_WAIT`, for example because the REPL computes.
function draw_new_size!(screen::JuliaScreen)
    window = screen.window
    isnothing(window) && return
    size = (window.surface.width, window.surface.height)
    screen.drawn = false
    if Desktop.HAS_THREAD
        start = time()
        notify(NEW_SIZE)
        while screen.laid_out != size && !screen.busy
            @ccall gc_safe = true uv_sleep(1::Cuint)::Cvoid
            screen.busy = time() - start > LAYOUT_WAIT
        end
    elseif trylock(FIGURE_LOCK)
        try
            show_changes!(screen)
        finally
            unlock(FIGURE_LOCK)
        end
    end
    draw_window!(screen)
    return
end
const LAYOUT_WAIT = 0.05

# ## Using the core

# Tell the core what changed in the figure.
function tell_core!(screen::JuliaScreen)
    @lock Desktop.DEVICE_LOCK give_bytes!(screen)
    batch = screen.description.batch
    describe!(screen.description, screen.scene)
    @lock Desktop.DEVICE_LOCK begin
        if !isempty(batch)
            ## The host reads arrays from the same bytes when it draws.
            screen.host.arrays[1] = batch.bytes
            ViewerCore.read!(screen.core, batch.bytes, 1, 1, batch.used)
            screen.drawn, screen.waits_for_bytes = false, true
        end
        screen.laid_out, screen.busy = screen.told, false
    end
    return
end

# Under `DEVICE_LOCK`, like all that follows.
function draw!(screen::JuliaScreen, target, width, height, px)
    screen.host.screen = target
    Desktop.run!(screen.host, ViewerCore.draw!(screen.core, width, height, Float32(px)))
    screen.waits_for_bytes = false
    return
end
function draw_numbers!(screen::JuliaScreen, area)
    width, height, px = shown_size(screen)
    Desktop.run!(screen.host, ViewerCore.draw_numbers!(screen.core, width, height, Float32(px), area))
    screen.waits_for_bytes = false
    return
end
# Give the graphics card the arrays of the last description, without a picture.
give_bytes!(screen::JuliaScreen) = screen.waits_for_bytes && draw_numbers!(screen, (0, 0, 1, 1))

# ## What the user does

function take_events!(screen::JuliaScreen)
    foreach(event -> take_event!(screen, Makie.events(screen.scene), event), Desktop.events!(screen.window))
    return
end

function take_event!(screen, events, event::Desktop.Resized)
    min(event.width, event.height) > 0 || return
    screen.told = (event.width, event.height)
    size = round.(Int, (event.width, event.height) ./ Desktop.scale(screen.window))
    size == widths(events.window_area[]) || (events.window_area[] = Makie.Rect2i(0, 0, size...))
    return
end
function take_event!(screen, events, event::Desktop.Moved)
    scale = Desktop.scale(screen.window)
    events.mouseposition[] = (event.x / scale, (screen.window.surface.height - event.y) / scale)
    return
end
# Makie numbers the buttons of the mouse and the keys as GLFW does.
function take_event!(screen, events, event::Desktop.ButtonPressed)
    events.mousebutton[] = Makie.MouseButtonEvent(Makie.Mouse.Button(event.button), event.pressed ? Makie.Mouse.press : Makie.Mouse.release)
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
    steps = (event.x, event.y) .* (wheel ? 1.0 : Desktop.scale(screen.window) / PIXELS_PER_SCROLL_STEP)
    Base.ScopedValues.with(() -> give_scroll!(screen, events, steps), FINGERS => wheel ? nothing : FingerScroll{event.phase}(event.y))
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
# The share of an axis that a step of a scroll leaves out, by Makie's default for `zoomspeed`.
const ZOOM_PER_STEP = 0.1

function give_scroll!(screen::JuliaScreen, events, steps)
    if !isnothing(screen.figure)
        foreach(block -> block isa Makie.Axis && _set_scroll!(block, Val(screen.config.scroll)), screen.figure.content)
    end
    events.scroll[] = clamp.(steps, -5.0, 5.0)
    return
end

# ## Pictures

function Makie.colorbuffer(screen::JuliaScreen; update = true, px_per_unit = nothing, figure = nothing)
    scene = screen.scene
    isnothing(scene) && error("The screen shows no figure")
    px = something(px_per_unit, Makie.px_per_unit(screen))
    @lock FIGURE_LOCK begin
        attach!(screen, scene, figure)
        width, height = max.(1, round.(Int, size(scene) .* px))
        format = isnothing(screen.host) ? Desktop.RGBA : Desktop.format(screen.host.screen)
        picture = screen.picture
        if isnothing(picture) || (picture.width, picture.height, picture.format) != (width, height, format)
            isnothing(picture) || close(picture)
            picture = screen.picture = Desktop.Picture(Desktop.device(), width, height, format)
        end
        isnothing(screen.host) && start_viewer!(screen, picture)
        tell_core!(screen)
        colors = @lock Desktop.DEVICE_LOCK begin
            draw!(screen, picture, width, height, px)
            reinterpret(Colors.RGBA{FixedPointNumbers.N0f8}, Desktop.pixels(picture))
        end
        return Colors.RGB{FixedPointNumbers.N0f8}.(permutedims(colors))
    end
end


# ## What is at a place

# The pieces of plots within `range` of `xy`, a place in the figure, from the nearest to the farthest.
function pieces_near(screen::JuliaScreen, xy, range)
    pieces = Tuple{AbstractPlot, Int}[]
    @lock FIGURE_LOCK begin
        isnothing(screen.host) && return pieces
        tell_core!(screen)
        width, height, px = shown_size(screen)
        x, y, reach = floor(Int, xy[1] * px), height - 1 - floor(Int, xy[2] * px), ceil(Int, range * px)
        left, top = max(x - reach, 0), max(y - reach, 0)
        area = (left, top, min(x + reach + 1, width) - left, min(y + reach + 1, height) - top)
        min(area[3], area[4]) > 0 || return pieces
        numbers = @lock Desktop.DEVICE_LOCK begin
            draw_numbers!(screen, area)
            Desktop.read_pixels(NTuple{2, UInt32}, screen.host.device, screen.host.textures[ViewerCore.PIECE_NUMBERS], area)
        end
        distances = Dict{NTuple{2, UInt32}, Int}()
        for (place, number) in pairs(numbers)
            distance = (left + place[1] - 1 - x)^2 + (top + place[2] - 1 - y)^2
            (number[1] == 0 || distance > reach^2) && continue
            distances[number] = min(distance, get(distances, number, typemax(Int)))
        end
        plots = Dict(known.number => known.plot for known in values(screen.description.plots) if known.shows)
        for (number, piece) in sort!(collect(keys(distances)); by = number -> (distances[number], number))
            push!(pieces, (plots[number], Int(piece) + 1))
        end
    end
    return pieces
end
# The size of the figure in pixels, and the pixels of a point, as the user sees it.
function shown_size(screen::JuliaScreen)
    window = screen.window
    isnothing(window) || return max(window.surface.width, 1), max(window.surface.height, 1), Desktop.scale(window)
    px = Makie.px_per_unit(screen)
    return (max.(1, round.(Int, size(screen) .* px))..., px)
end

Makie.pick(scene::Scene, screen::JuliaScreen, xy::Makie.VecTypes{2}) = Makie.pick_closest(scene, screen, xy, 0)
Makie.pick_closest(scene::Scene, screen::JuliaScreen, xy, range) = something(iterate(pieces_near(screen, xy, range)), ((nothing, 0),))[1]
Makie.pick_sorted(scene::Scene, screen::JuliaScreen, xy, range) = pieces_near(screen, xy, range)
