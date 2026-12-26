# # The screen of the viewer in Julia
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
# Julia's main thread, as the code of the user does, because that code can change a figure at any time. A figure in a web page
# has a task of its own, `show_page`. The thread of the library then draws the figures that changed. So while the REPL computes
# or Julia collects garbage, zooming waits, and the window still follows its size, shows its figure and closes. On macOS, the
# window belongs to the main thread and waits too.

"""
    JuliaScreen

A Makie screen that draws with the viewer written in Julia, which WgpuMakie uses unless a program asks for `viewer = :rust`. It draws figures
in a window, in a web page ([`display_in_client`](@ref)) and into pictures.

While the pointer is over a figure, a bar in its corner has tools to zoom, to select points and to read their values: see
[`Tools`](@ref). The user can also drag the legends and plots of a figure to another place: see [`Move`](@ref).
In a figure of Grafico, the plus button of the bar adds text and shapes.

The plot editor in a panel of the window is only in the viewer in Rust. Here, a button of the bar opens Grafico's own editor.
"""
mutable struct JuliaScreen <: Makie.MakieScreen
    config::ScreenConfig
    scene::Union{Nothing, Scene}
    figure::Union{Nothing, Makie.Figure}
    # What the library was told about the figure, and the figure there.
    description::Description
    drawing::Union{Nothing, Desktop.Figure, PageFigure}
    window::Union{Nothing, Desktop.Window, Page}
    # Where `colorbuffer` draws.
    picture::Union{Nothing, Desktop.Picture}
    # The screen that draws pictures of a figure in a web page, because Julia can't read those of the page.
    unseen::Union{Nothing, JuliaScreen}
    # The time of the next try after the figure could not be drawn.
    next_try::Float64
    # The times of the first and of the last tick of the figure, by `time_ns()`.
    opened::UInt64
    ticked::UInt64
    # Whether the figure got a new picture since its last tick, which the next tick tells.
    is_new::Bool
    # The time of the last change of the figure and of the last input.
    changed::Float64
    # When the last transition ends: see `play!`.
    plays_until::Float64
    open::Bool
    closed::Base.Event
    # Whether the screen takes the window of the figure displayed before it, as `display(fig)` does.
    shares_window::Bool
    # Tells when the window or the page got a change of the figure.
    updated::Observable{Nothing}
    # What Grafico's panel of the plot editor asks of a window.
    services::NamedTuple
    # The tools over the figure, once the user has moved the pointer there.
    tools::Union{Nothing, Tools}
    # How many pictures the window draws in a second, if the user wants to see it.
    rate::Union{Nothing, FrameRate}
    # The elevation and the azimuth of each 3D axis before the user turned it.
    views::IdDict{Makie.Axis3, NTuple{2, Float64}}
    # The Cmd keys that the user holds during a click, while Makie takes them for Ctrl.
    cmd::Vector{Makie.Keyboard.Button}
end

function make_screen(::Val{:julia}, scene, config; shares_window)
    updated = Observable(nothing)
    screen = JuliaScreen(config, scene, nothing, Description(), nothing, nothing, nothing, nothing, 0.0, time_ns(), time_ns(), false, 0.0, 0.0, true, Base.Event(), shares_window, updated, window_services(updated), nothing, nothing, IdDict{Makie.Axis3, NTuple{2, Float64}}(), Makie.Keyboard.Button[])
    screen.description = new_description(screen)
    return screen
end
new_description(screen::JuliaScreen) = Description(; tell = () -> end_rest!(screen))
# A page looks at its figure again and again.
end_rest!(screen::JuliaScreen) = screen.window isa Desktop.Window ? Desktop.end_rest!(screen.window) : nothing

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
    set_scroll!(screen)
    return screen
end
# Let a scroll over the axes zoom or pan, as the setting `scroll` says.
function set_scroll!(screen::JuliaScreen)
    isnothing(screen.figure) && return
    foreach(block -> block isa Makie.Axis && _set_scroll!(block, Val(screen.config.scroll)), screen.figure.content)
    return
end

const MAIN_SCALE = Base.OncePerProcess{Float64}(Desktop.main_scale)

function Makie.px_per_unit(screen::JuliaScreen)::Float64
    scale = screen.config.px_per_unit
    scale isa Makie.Automatic || return scale
    return isnothing(screen.window) ? MAIN_SCALE() : screen.window.scale
end

# ## Showing a figure

# The screen whose window the next figure takes, and all screens with a window or a page, both under `FIGURE_LOCK`.
const SHARED_JULIA_WINDOW = Ref{Union{Nothing, JuliaScreen}}(nothing)
const JULIA_SCREENS = JuliaScreen[]
const SHOWING = Ref{Union{Nothing, Task}}(nothing)

function Base.display(screen::JuliaScreen, scene::Scene; figure = nothing, unused...)
    @lock FIGURE_LOCK begin
        attach!(screen, scene, figure)
        Makie.push_screen!(scene, screen)
        ## This also takes back the user's zoom, so `colorbuffer` doesn't do it.
        isnothing(screen.figure) || Makie.update_state_before_display!(screen.figure)
        screen.config.visible || return screen
        isnothing(screen.window) && open_window!(screen)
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
function Base.display(screen::Union{Screen, JuliaScreen}, figure::Makie.FigureLike; update = true, unused...)
    update && Makie.update_state_before_display!(figure)
    return display(screen, Makie.get_scene(figure); figure = Makie.get_figure(figure), unused...)
end
function Makie.colorbuffer(screen::JuliaScreen, format::Makie.ImageStorageFormat; settings...)
    picture = Makie.colorbuffer(screen; settings...)
    return format == Makie.GLNative ? Makie.jl_to_gl_format(picture) : picture
end

function Makie.backend_show(::Union{Screen, JuliaScreen}, ::IO, ::MIME"image/svg+xml", ::Scene, figure = nothing)
    return error("WgpuMakie saves figures as PNG files, and as web pages with the ending `.html`.")
end

function attach!(screen::JuliaScreen, scene::Scene, figure)
    ## `save` passes on what the user gave it, for example the result of `scatter(…)`, which contains the figure.
    figure = something(Makie.get_figure(figure), screen.figure, Some(Makie.get_figure(scene)))
    if screen.scene !== scene && !isnothing(screen.drawing)
        start_drawing!(screen)
    end
    screen.scene, screen.figure = scene, figure
    screen.config.fps && isnothing(screen.rate) && (screen.rate = FrameRate(size(scene)))
    screen.open = true
    set_scroll!(screen)
    return
end

# Start with an empty figure in the library, for the window or for a picture.
function start_drawing!(screen::JuliaScreen, target = something(screen.window, screen.picture))
    forget!(screen.description)
    screen.description = new_description(screen)
    old, screen.drawing = screen.drawing, new_drawing(target)
    isnothing(screen.window) || Desktop.show!(screen.window, screen.drawing)
    isnothing(old) || close(old)
    return
end

new_drawing(target) = Desktop.Figure(Desktop.device(), target)

function open_window!(screen::JuliaScreen)
    size = Base.size(screen.scene)
    other = screen.shares_window ? SHARED_JULIA_WINDOW[] : nothing
    if isnothing(other)
        screen.window = Desktop.Window(screen.config.title, size...)
    else
        window = screen.window = other.window
        Desktop.show!(window, nothing)
        Desktop.title!(window, screen.config.title)
        resize!(window, size...)
        other.window = nothing
        close(other)
    end
    screen.shares_window && (SHARED_JULIA_WINDOW[] = screen)
    push!(JULIA_SCREENS, screen)
    ## A shader fits one order of colors, and the window may have another one than the pictures so far.
    if isnothing(screen.drawing) || screen.drawing.is_bgra != screen.window.is_bgra
        start_drawing!(screen)
    end
    screen.window.resized = () -> lay_out!(screen)
    screen.closed = Base.Event()
    return
end

# Makie calls these when it changes the figure. `describe!` finds the change, and the window shows it with its next picture.
Base.insert!(screen::JuliaScreen, ::Scene, @nospecialize(plot::AbstractPlot)) = mark!(screen.description)
Base.delete!(screen::JuliaScreen, ::Scene, @nospecialize(plot::AbstractPlot)) = mark!(screen.description)
Base.delete!(screen::JuliaScreen, ::Scene) = mark!(screen.description)

# Makie resized the figure, so the window gets the same size.
function Base.resize!(screen::JuliaScreen, width::Integer, height::Integer)
    isnothing(screen.window) || resize!(screen.window, width, height)
    return
end

function Base.empty!(screen::JuliaScreen)
    @lock FIGURE_LOCK begin
        isnothing(screen.window) || Desktop.show!(screen.window, nothing)
        isnothing(screen.drawing) || close(screen.drawing)
        isnothing(screen.unseen) || empty!(screen.unseen)
        screen.drawing = screen.unseen = nothing
        forget!(screen.description)
        unfollow!(screen.tools)
        screen.scene = screen.figure = screen.tools = screen.rate = nothing
        empty!(screen.views)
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
        isnothing(window) || close(window)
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

function show_windows()
    in_windows() = filter(screen -> screen.window isa Desktop.Window, JULIA_SCREENS)
    while !isempty(in_windows())
        ## While another task changes a figure, the windows keep their picture.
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
function show_changes!(screen::JuliaScreen)
    isopen(screen.window) || return close(screen)
    screen.window.refreshed || return
    screen.window.refreshed = false
    try
        take_events!(screen)
        state = screen.is_new ? Makie.RegularRenderTick : Makie.SkippedRenderTick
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
# Another thread can change the figure before the window rests.
start_rest!(screen) = (@atomic screen.window.rests = true; (@atomic screen.description.changed) && Desktop.end_rest!(screen.window))
# Makie's 3D camera listens to the ticks too, but moves only while the user holds a key.
needs_ticks(events) = any(((_, listener),) -> !(listener isa Makie.CameraLift) || !isempty(events.keyboardstate), events.tick.listeners)
# Start again after a failure. Until then the window keeps its picture.
function try_later!(screen)
    start_drawing!(screen)
    screen.next_try = time() + 1
    return
end

# macOS shows a window at its new size when this returns and the library has drawn the figure. Elsewhere, the library
# shows the old layout until `show_windows` has told it the new one.
function lay_out!(screen::JuliaScreen)
    (isnothing(screen.window) || !trylock(FIGURE_LOCK)) && return
    try
        show_changes!(screen)
    finally
        unlock(FIGURE_LOCK)
    end
    return
end

# What the viewer draws over the figure.
over(screen::JuliaScreen) = filter(!isnothing, (screen.tools, screen.rate))

# Tell the library what changed in the figure. The library's thread then draws it.
function tell_library!(screen::JuliaScreen)
    try
        batch = screen.description.batch
        describe!(screen.description, screen.scene; over = over(screen), screen.figure)
        ## Names and ticks cost time, and only a transition needs them.
        screen.description.transitions = time() < screen.plays_until
        isempty(batch) && return
        screen.changed = time()
        Desktop.tell!(screen.drawing, batch.bytes, screen.description.new_arrays; last = batch.used)
        empty!(screen.description.new_arrays)
        screen.is_new = true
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

Call `change!()`, which changes `figure`, and let the open windows of the Julia viewer turn the figure into its new version within `duration`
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
also while Julia computes. For Makie, the figure is the new one from the start: a click finds what is coming. What changes meanwhile, for example
because the user zooms, moves the end of the transition, and another `play!` goes on from what shows at that moment.

`ease(share)` says how much of the change has happened after a `share` of the time, both from 0 to 1. [`part_name`](@ref) says which parts of the
two versions belong together. A window of the Rust viewer shows the new figure at once.
"""
function play!(change!, figure, shader = Shader(); duration::Real = 1, ease = identity)
    duration >= 0 || throw(ArgumentError("A transition can't take $duration seconds."))
    shader, figure = Shader(shader), Makie.get_figure(figure)
    is_animation(shader) && throw(ArgumentError("An animation has no end that a change of the figure could give. Start it with `play!(figure, shader)`."))
    check_parts(shader, figure)
    scene = Makie.get_scene(figure)
    screens = filter(screen -> screen.scene === scene && !isnothing(screen.window) && isopen(screen), JULIA_SCREENS)
    ## The windows wait until the change is complete.
    return @lock FIGURE_LOCK begin
        ## The plots that disappear need their transitions too. Besides, a function that can't run fails before the figure changes.
        set_transitions!(figure, shader)
        foreach(screens) do screen
            name_all!(screen)
            tell_library!(screen)
        end
        result = change!()
        set_transitions!(figure, shader)
        shares = Float32[ease(share) for share in range(0, 1; length = EASE_LENGTH)]
        for screen in screens
            name_all!(screen)
            screen.plays_until = time() + duration
            screen.description.play = (duration, shares)
            mark!(screen.description)
        end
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

It shows in the windows of the Julia viewer and in web pages. The viewer in Rust shows only the first values.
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
name_all!(screen::JuliaScreen) = (screen.description.transitions = true; empty!(screen.description.names); nothing)

# ## What the user does

function take_events!(screen::JuliaScreen)
    for event in Desktop.events!(screen.window)
        screen.changed = time()
        if isnothing(screen.tools) && screen.config.toolbar && event isa Desktop.Moved
            screen.tools = Tools(screen)
            ## Their scenes are new, so nothing else tells the description about them.
            mark!(screen.description)
        end
        (!isnothing(screen.tools) && use!(screen.tools, screen, event)) && continue
        take_event!(screen, Makie.events(screen.scene), event)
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
# The share of an axis that a step of a scroll leaves out, by Makie's default for `zoomspeed`.
const ZOOM_PER_STEP = 0.1

function give_scroll!(screen::JuliaScreen, events, steps)
    set_scroll!(screen)
    events.scroll[] = clamp.(steps, -5.0, 5.0)
    return
end

# ## Pictures

function Makie.colorbuffer(screen::JuliaScreen; update = true, px_per_unit = nothing, figure = nothing)
    scene = screen.scene
    isnothing(scene) && error("The screen shows no figure")
    px = something(px_per_unit, Makie.px_per_unit(screen))
    @lock FIGURE_LOCK begin
        Makie.push_screen!(scene, screen)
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
        ## The window can show one picture without the tools, too.
        show_alone(over(screen)) do
            tell_library!(screen)
            Desktop.draw!(screen.drawing, picture, px)
        end
        colors = reinterpret(Colors.RGBA{FixedPointNumbers.N0f8}, Desktop.pixels(picture))
        return Colors.RGB{FixedPointNumbers.N0f8}.(permutedims(colors))
    end
end


# ## What is at a place

# The pieces of plots within `range` of `xy`, a place in the figure, from the nearest to the farthest.
function pieces_near(screen::JuliaScreen, xy, range)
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
function shown_size(screen::JuliaScreen)
    window = screen.window
    isnothing(window) || return max(window.width, 1), max(window.height, 1), window.scale
    px = Makie.px_per_unit(screen)
    return (max.(1, round.(Int, size(screen) .* px))..., px)
end

Makie.pick(scene::Scene, screen::JuliaScreen, xy::Makie.VecTypes{2}) = Makie.pick_closest(scene, screen, xy, 0)
Makie.pick_closest(scene::Scene, screen::JuliaScreen, xy, range) = something(iterate(pieces_near(screen, xy, range)), ((nothing, 0),))[1]
Makie.pick_sorted(scene::Scene, screen::JuliaScreen, xy, range) = pieces_near(screen, xy, range)

# ## In a web page

function open_page!(screen::JuliaScreen, send)
    page = Page(send, size(screen.scene)...)
    screen.window, screen.shares_window = page, false
    start_drawing!(screen)
    push!(JULIA_SCREENS, screen)
    open!(page)
    ## Code on the main thread can change its figures at any time, so their pages follow on that thread. A server that shows
    ## a figure from another thread keeps the page going while the REPL computes.
    follow() = show_page(screen, page)
    errormonitor(Threads.threadid() == 1 ? Desktop.start_on_main_thread(follow) : Threads.@spawn follow())
    return
end

# Show the figure in its page until one of them closes.
function show_page(screen::JuliaScreen, page::Page)
    while screen.window === page
        wait(page.look)
        @lock FIGURE_LOCK screen.window === page && show_changes!(screen)
    end
    return
end
receive!(screen::JuliaScreen, bytes::AbstractVector{UInt8}) = (page = screen.window; page isa Page && receive!(page, bytes); nothing)
confirm!(screen::JuliaScreen, count::Integer) = (page = screen.window; page isa Page && confirm!(page, count); nothing)

for_pictures(screen::JuliaScreen, window) = screen
function for_pictures(screen::JuliaScreen, page::Page)
    unseen = screen.unseen
    if isnothing(unseen)
        unseen = screen.unseen = make_screen(Val(:julia), screen.scene, screen.config; shares_window = false)
        width, height, px = shown_size(screen)
        unseen.picture = Desktop.Picture(Desktop.device(), width, height)
        start_drawing!(unseen)
    end
    return unseen
end
