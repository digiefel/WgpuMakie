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
# One task, `show_windows`, does this for all windows, once for each picture that the screen shows. It draws a figure only if
# something changed. The systems let a program use windows only on Julia's main thread, on which the REPL also computes, so
# while the REPL is busy, the windows stand still.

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
    # Whether the window shows the figure as the viewer knows it. After a failure, the time of the next try.
    drawn::Bool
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
    JuliaScreen(config, scene, nothing, Description(), ViewerCore.Core(), nothing, nothing, nothing, false, 0.0, time_ns(), time_ns(), true, Base.Event(), shares_window)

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

const MAIN_SCALE = Base.OncePerProcess{Float64}(() -> fetch(Desktop.on_main_thread(Desktop.main_scale)))

function Makie.px_per_unit(screen::JuliaScreen)::Float64
    scale = screen.config.px_per_unit
    scale isa Makie.Automatic || return scale
    return isnothing(screen.window) ? MAIN_SCALE() : on_main(() -> Desktop.scale(screen.window))
end

# `f()` on Julia's main thread.
on_main(f) = Threads.threadid() == 1 ? f() : fetch(Desktop.on_main_thread(f))

# ## Showing a figure

# The screen whose window the next figure takes, and all screens with a window, both under `FIGURE_LOCK`.
const SHARED_JULIA_WINDOW = Ref{Union{Nothing, JuliaScreen}}(nothing)
const JULIA_SCREENS = JuliaScreen[]
const SHOWING = Ref{Union{Nothing, Task}}(nothing)

function Base.display(screen::JuliaScreen, scene::Scene; figure = nothing, unused...)
    @lock FIGURE_LOCK begin
        attach!(screen, scene, figure)
        screen.config.visible || return screen
        on_main() do
            isnothing(screen.window) && open_window!(screen)
            Makie.events(scene).window_open[] = true
            take_events!(screen)
            draw_window!(screen)
        end
        if isnothing(SHOWING[]) || istaskdone(SHOWING[])
            SHOWING[] = Desktop.on_main_thread(show_windows)
        end
    end
    return screen
end

function attach!(screen::JuliaScreen, scene::Scene, figure)
    figure = something(figure, screen.figure, Some(Makie.get_figure(scene)))
    if screen.scene !== scene && !isnothing(screen.host)
        close(screen.host)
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
    screen.description, screen.core = Description(), ViewerCore.Core()
    screen.host = Desktop.Host(Desktop.device(), target)
    screen.drawn = false
    return
end

function open_window!(screen::JuliaScreen)
    size = Base.size(screen.scene)
    other = screen.shares_window ? SHARED_JULIA_WINDOW[] : nothing
    if isnothing(other)
        screen.window = Desktop.Window(Desktop.device(), screen.config.title, size...)
    else
        screen.window = other.window
        other.window = nothing
        close(other)
        Desktop.title!(screen.window, screen.config.title)
        resize!(screen.window, size...)
    end
    screen.shares_window && (SHARED_JULIA_WINDOW[] = screen)
    push!(JULIA_SCREENS, screen)
    ## A shader fits one format of colors, and the window may have another one than the pictures so far.
    surface = screen.window.surface
    if isnothing(screen.host) || Desktop.format(screen.host.screen) != Desktop.format(surface)
        isnothing(screen.host) || close(screen.host)
        start_viewer!(screen, surface)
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
    isnothing(screen.window) || on_main(() -> resize!(screen.window, width, height))
    return
end

function Base.empty!(screen::JuliaScreen)
    @lock FIGURE_LOCK begin
        isnothing(screen.host) || close(screen.host)
        forget!(screen.description)
        screen.host = screen.scene = screen.figure = nothing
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
        empty!(screen)
        screen.window = nothing
        isnothing(window) || on_main(() -> close(window))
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

function show_windows()
    pause = 1 / Desktop.pictures_per_second()
    while !isempty(JULIA_SCREENS)
        start = time()
        ## While another task changes a figure, the windows keep their picture.
        if trylock(FIGURE_LOCK)
            try
                foreach(show_changes!, copy(JULIA_SCREENS))
            finally
                unlock(FIGURE_LOCK)
            end
        end
        sleep(max(pause - (time() - start), 0.001))
    end
    return
end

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
    (isnothing(screen.window) || time() < screen.next_try) && return
    try
        draw_window!(screen)
    catch error
        @error "Failed to draw the figure" exception = (error, catch_backtrace())
        close(screen.host)
        start_viewer!(screen, screen.window.surface)
        screen.next_try = time() + 1
    end
    return
end

function draw_window!(screen::JuliaScreen)
    surface = screen.window.surface
    ## A window that the user put aside has no size.
    min(surface.width, surface.height) > 0 || return
    ## The last frame could not be shown, and neither can this one.
    screen.drawn || Desktop.is_ready!(surface) || return
    tell_core!(screen) && (screen.drawn = false)
    screen.drawn && return
    px = Desktop.scale(screen.window)
    if Desktop.is_ready!(surface)
        draw!(screen, surface, surface.width, surface.height, px)
        screen.drawn = true
    else
        ## The graphics card has to get the changes now, because the next description leaves them out.
        picture = Desktop.Picture(Desktop.device(), surface.width, surface.height, Desktop.format(surface))
        draw!(screen, picture, surface.width, surface.height, px)
        close(picture)
    end
    return
end

# Tell the core what changed in the figure, and return whether anything did.
function tell_core!(screen::JuliaScreen)
    batch = screen.description.batch
    describe!(screen.description, screen.scene)
    isempty(batch) && return false
    ## The host reads arrays from the same bytes when it draws.
    screen.host.arrays[1] = batch.bytes
    ViewerCore.read!(screen.core, batch.bytes, 1, 1, batch.used)
    return true
end

function draw!(screen::JuliaScreen, target, width, height, px)
    screen.host.screen = target
    Desktop.run!(screen.host, ViewerCore.draw!(screen.core, width, height, Float32(px)))
    return
end

# ## What the user does

function take_events!(screen::JuliaScreen)
    foreach(event -> take_event!(screen, Makie.events(screen.scene), event), Desktop.events!(screen.window))
    return
end

function take_event!(screen, events, event::Desktop.Resized)
    screen.drawn = false
    min(event.width, event.height) > 0 || return
    size = round.(Int, (event.width, event.height) ./ Desktop.scale(screen.window))
    size == widths(events.window_area[]) || (events.window_area[] = Makie.Rect2i(0, 0, size...))
    return
end
take_event!(screen, events, ::Desktop.Uncovered) = (screen.drawn = false; nothing)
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
        tell_core!(screen) && (screen.drawn = false)
        draw!(screen, picture, width, height, px)
        colors = reinterpret(Colors.RGBA{FixedPointNumbers.N0f8}, Desktop.pixels(picture))
        return Colors.RGB{FixedPointNumbers.N0f8}.(permutedims(colors))
    end
end


# ## What is at a place

# The pieces of plots within `range` of `xy`, a place in the figure, from the nearest to the farthest.
function pieces_near(screen::JuliaScreen, xy, range)
    pieces = Tuple{AbstractPlot, Int}[]
    @lock FIGURE_LOCK begin
        isnothing(screen.host) && return pieces
        tell_core!(screen) && (screen.drawn = false)
        width, height, px = shown_size(screen)
        x, y, reach = floor(Int, xy[1] * px), height - 1 - floor(Int, xy[2] * px), ceil(Int, range * px)
        left, top = max(x - reach, 0), max(y - reach, 0)
        area = (left, top, min(x + reach + 1, width) - left, min(y + reach + 1, height) - top)
        min(area[3], area[4]) > 0 || return pieces
        Desktop.run!(screen.host, ViewerCore.draw_numbers!(screen.core, width, height, Float32(px), area))
        numbers = Desktop.read_pixels(NTuple{2, UInt32}, screen.host.device, screen.host.textures[ViewerCore.PIECE_NUMBERS], area)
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
    isnothing(window) || return window.surface.width, window.surface.height, on_main(() -> Desktop.scale(window))
    px = Makie.px_per_unit(screen)
    return (max.(1, round.(Int, size(screen) .* px))..., px)
end

Makie.pick(scene::Scene, screen::JuliaScreen, xy::Makie.VecTypes{2}) = Makie.pick_closest(scene, screen, xy, 0)
Makie.pick_closest(scene::Scene, screen::JuliaScreen, xy, range) = something(iterate(pieces_near(screen, xy, range)), ((nothing, 0),))[1]
Makie.pick_sorted(scene::Scene, screen::JuliaScreen, xy, range) = pieces_near(screen, xy, range)
