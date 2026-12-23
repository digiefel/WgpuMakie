# Windows, which GLFW opens, and what the user does in them. All functions here run on the viewer's thread, except where they
# say otherwise.

abstract type Event end
# The window has a new size, in pixels.
struct Resized <: Event
    width::Int
    height::Int
end
# The pointer moved to `x`, `y`, in pixels from the upper left corner of the part to draw on.
struct Moved <: Event
    x::Float64
    y::Float64
end
# A button of the mouse, or a key, by its number in GLFW.
struct ButtonPressed <: Event
    button::Int
    pressed::Bool
end
struct KeyPressed <: Event
    key::Int
    # `GLFW.PRESS`, `GLFW.RELEASE`, or `GLFW.REPEAT` while the user holds the key.
    action::Cint
end
struct Typed <: Event
    character::Char
end
# The pointer came into the window or left it, and the window got the keyboard or lost it.
struct Entered <: Event
    inside::Bool
end
struct Focused <: Event
    focused::Bool
end
struct Dropped <: Event
    files::Vector{String}
end

"""
    Window(device, title, width, height; visible = true)

A window with a part to draw on of `width` × `height` points. `events!(window)` takes what the user did since
the last call. Make, change and close a window with [`on_viewer_thread`](@ref).

Set `window.draw` to a function that draws the window if something changed. It runs after each event of a window and each call
of [`wake`](@ref). Set `window.resized` to one that
draws it at once, because the user is changing its size.
"""
mutable struct Window
    const handle::GLFW.Window
    const surface::Surface
    const events::Vector{Event}
    const events_lock::Base.Threads.SpinLock
    # The pixels of a point: 2 on most screens of a Mac, and what the user chose in the settings elsewhere.
    scale::Float64
    # Whether the system asks for the picture again, for example after another window covered this one.
    uncovered::Bool
    # Whether the user minimized the window, and whether they can see some of it: see `refresh.jl`.
    minimized::Bool
    seen::Bool
    # Whether the screen has refreshed since the figure was last looked at.
    refreshed::Bool
    const clock::ScreenClock
    # Whether the pointer is over the window.
    hovered::Bool
    draw::Any
    resized::Any
    open::Bool
end

const WINDOWS = Dict{GLFW.Window, Window}()

# Any thread can read this.
scale(window::Window) = window.scale
Base.isopen(window::Window) = window.open

"Start GLFW. A computer without a screen gives an error."
function start_glfw()
    GLFW.Init() || error("The viewer finds no screen for a window: ", GLFW.last_error())
    return
end

# ## What GLFW calls for each event

function note!(window::Window, event::Event)
    @lock window.events_lock push!(window.events, event)
    return
end
note!(handle::GLFW.Window, event::Event) = haskey(WINDOWS, handle) ? note!(WINDOWS[handle], event) : nothing

# GLFW gives a new size while the user still drags the edge of the window. macOS and Windows then return from
# `GLFW.WaitEvents` only when the user lets go, so the window has to draw within this call.
function changed_size(handle, width, height)::Cvoid
    haskey(WINDOWS, handle) || return
    window = WINDOWS[handle]
    try
        window.scale = GLFW.GetWindowContentScale(handle)
        resize!(window.surface, width, height)
        note!(window, Resized(width, height))
        min(width, height) > 0 && draw_with_new_size(() -> Base.invokelatest(window.resized), handle)
    catch error
        report("Failed to change the size of a window", CapturedException(error, catch_backtrace()))
    end
    return
end
uncovered(handle)::Cvoid = (haskey(WINDOWS, handle) && (WINDOWS[handle].uncovered = true); return)
# The window vanishes at once, and its figure learns of it when Julia has time.
function closes(handle)::Cvoid
    GLFW.HideWindow(handle)
    haskey(WINDOWS, handle) || return
    window = WINDOWS[handle]
    window.open = false
    stop!(window.clock)
    notify(LOOK)
    return
end
minimized(handle, now)::Cvoid = (haskey(WINDOWS, handle) && (WINDOWS[handle].minimized = now == 1); return)
function moved_pointer(handle, x, y)::Cvoid
    haskey(WINDOWS, handle) && note!(handle, Moved((x, y) .* pixels_per_step(WINDOWS[handle])...))
    return
end
pressed_button(handle, button, action, _)::Cvoid = note!(handle, ButtonPressed(button, action == GLFW.PRESS))
pressed_key(handle, key, _, action, _)::Cvoid = note!(handle, KeyPressed(key, action))
typed(handle, character)::Cvoid = note!(handle, Typed(Char(character)))
function entered_window(handle, inside)::Cvoid
    haskey(WINDOWS, handle) || return
    WINDOWS[handle].hovered = inside == 1
    note!(handle, Entered(inside == 1))
    return
end
got_focus(handle, focused)::Cvoid = note!(handle, Focused(focused == 1))
dropped(handle, count, files)::Cvoid = note!(handle, Dropped([unsafe_string(unsafe_load(files, i)) for i in 1:count]))

# ## Opening a window

function Window(device::Device, title, width, height; visible = true)
    start_glfw()
    ## wgpu draws in the window, and OpenGL doesn't.
    GLFW.WindowHint(GLFW.CLIENT_API, GLFW.NO_API)
    GLFW.WindowHint(GLFW.VISIBLE, visible)
    GLFW.WindowHint(GLFW.SCALE_TO_MONITOR, true)
    handle = try
        GLFW.CreateWindow(width, height, title)
    finally
        GLFW.DefaultWindowHints()
    end
    size = GLFW.GetFramebufferSize(handle)
    surface = @lock DEVICE_LOCK Surface(device, native_window(handle), size.width, size.height)
    window = Window(handle, surface, Event[], Base.Threads.SpinLock(), GLFW.GetWindowContentScale(handle), false, false, true, true,
        ScreenClock(handle, main_rate()), GLFW.GetWindowAttrib(handle, GLFW.HOVERED) == 1, Returns(nothing), Returns(nothing), true)
    WINDOWS[handle] = window
    GLFW.listen!(handle, :FramebufferSize, @cfunction(changed_size, Cvoid, (GLFW.Window, Cint, Cint)))
    GLFW.listen!(handle, :WindowRefresh, @cfunction(uncovered, Cvoid, (GLFW.Window,)))
    GLFW.listen!(handle, :WindowIconify, @cfunction(minimized, Cvoid, (GLFW.Window, Cint)))
    GLFW.listen!(handle, :WindowClose, @cfunction(closes, Cvoid, (GLFW.Window,)))
    GLFW.listen!(handle, :CursorPos, @cfunction(moved_pointer, Cvoid, (GLFW.Window, Cdouble, Cdouble)))
    GLFW.listen!(handle, :MouseButton, @cfunction(pressed_button, Cvoid, (GLFW.Window, Cint, Cint, Cint)))
    GLFW.listen!(handle, :Key, @cfunction(pressed_key, Cvoid, (GLFW.Window, Cint, Cint, Cint, Cint)))
    GLFW.listen!(handle, :Char, @cfunction(typed, Cvoid, (GLFW.Window, Cuint)))
    GLFW.listen!(handle, :CursorEnter, @cfunction(entered_window, Cvoid, (GLFW.Window, Cint)))
    GLFW.listen!(handle, :WindowFocus, @cfunction(got_focus, Cvoid, (GLFW.Window, Cint)))
    GLFW.listen!(handle, :Drop, @cfunction(dropped, Cvoid, (GLFW.Window, Cint, Ptr{Cstring})))
    listen_to_scrolls!(window)
    start_on_main_thread(() -> follow_screen(window))
    return window
end

"What the user did in `window` since the last call. Any thread can call it."
function events!(window::Window)
    taken = @lock window.events_lock splice!(window.events, eachindex(window.events))
    events = Event[]
    for event in taken
        ## Only the last of several places of the pointer counts.
        event isa Moved && !isempty(events) && last(events) isa Moved && pop!(events)
        push!(events, event)
    end
    return events
end

"Take the user's input that the viewer's thread doesn't get, for all windows. Only Julia's main thread may call it."
take_input!() = (HAS_THREAD || GLFW.PollEvents(); read_scrolls!(); nothing)
"Draw the windows that changed."
draw_windows!() = foreach(window -> Base.invokelatest(window.draw), collect(values(WINDOWS)))

# ## Changing a window

# macOS counts the size of a window and the place of the pointer in points, and the other systems in pixels.
function pixels_per_step(window::Window)
    points, pixels = GLFW.GetWindowSize(window.handle), GLFW.GetFramebufferSize(window.handle)
    return points.width == 0 ? 1.0 : pixels.width / points.width
end

"Give the window a new size in points. `events!` tells when it has it."
function Base.resize!(window::Window, width, height)
    steps = scale(window) / pixels_per_step(window)
    GLFW.SetWindowSize(window.handle, round(Int, width * steps), round(Int, height * steps))
    return window
end
title!(window::Window, title) = GLFW.SetWindowTitle(window.handle, title)

"The pixels of a point on the main screen, or 1 on a computer without one."
function main_scale()
    GLFW.Init() || return 1.0
    monitor = GLFW.GetPrimaryMonitor()
    return monitor.handle == C_NULL ? 1.0 : GLFW.GetMonitorContentScale(monitor)
end
"How many frames the main screen shows in a second."
function main_rate()
    monitor = GLFW.GetPrimaryMonitor()
    rate = monitor.handle == C_NULL ? 0 : Int(GLFW.GetVideoMode(monitor).frames_per_second)
    ## A display that doesn't tell its rate gives 0.
    return rate == 0 ? 60 : clamp(rate, 30, 240)
end

"Close the window. A host that drew in it must not draw any more."
function Base.close(window::Window)
    isnothing(pop!(WINDOWS, window.handle, nothing)) && return
    window.open = false
    stop!(window.clock)
    @lock DEVICE_LOCK close(window.surface)
    GLFW.DestroyWindow(window.handle)
    return
end
