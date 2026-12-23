# Windows, which GLFW opens. GLFW gets their events only on Julia's main thread, as macOS demands.

abstract type Event end
# The window has a new size, in pixels.
struct Resized <: Event
    width::Int
    height::Int
end
# The system asks for the picture again, for example after another window covered this one.
struct Uncovered <: Event end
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
    action::GLFW.Action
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
the last call. Make, change and close a window on Julia's main thread: see [`on_main_thread`](@ref).
"""
struct Window
    handle::GLFW.Window
    surface::Surface
    events::Vector{Event}
end

const WINDOWS = Dict{GLFW.Window, Window}()

function Window(device::Device, title, width, height; visible = true)
    GLFW.Init()
    ## wgpu draws in the window, and OpenGL doesn't.
    GLFW.WindowHint(GLFW.CLIENT_API, GLFW.NO_API)
    GLFW.WindowHint(GLFW.VISIBLE, visible)
    GLFW.WindowHint(GLFW.SCALE_TO_MONITOR, true)
    handle = try
        GLFW.CreateWindow(width, height, title)
    finally
        GLFW.DefaultWindowHints()
    end
    window = Window(handle, Surface(device, handle), Event[])
    WINDOWS[handle] = window
    note(event) = (push!(window.events, event); nothing)
    GLFW.SetFramebufferSizeCallback(handle, (_, width, height) -> note(Resized(width, height)))
    GLFW.SetWindowRefreshCallback(handle, _ -> note(Uncovered()))
    GLFW.SetCursorPosCallback(handle, (_, x, y) -> note(Moved((x, y) .* pixels_per_step(window)...)))
    GLFW.SetMouseButtonCallback(handle, (_, button, action, _) -> note(ButtonPressed(Int(button), action == GLFW.PRESS)))
    GLFW.SetKeyCallback(handle, (_, key, _, action, _) -> note(KeyPressed(Int(key), action)))
    GLFW.SetCharCallback(handle, (_, character) -> note(Typed(character)))
    GLFW.SetCursorEnterCallback(handle, (_, inside) -> note(Entered(inside)))
    GLFW.SetWindowFocusCallback(handle, (_, focused) -> note(Focused(focused)))
    GLFW.SetDropCallback(handle, (_, files) -> note(Dropped(files)))
    listen_to_scrolls!(window)
    return window
end

# macOS counts the size of a window and the place of the pointer in points, and the other systems in pixels.
function pixels_per_step(window::Window)
    points, pixels = GLFW.GetWindowSize(window.handle), GLFW.GetFramebufferSize(window.handle)
    return points.width == 0 ? 1.0 : pixels.width / points.width
end

"The pixels of a point: 2 on most screens of a Mac, and what the user chose in the settings elsewhere."
scale(window::Window) = Float64(GLFW.GetWindowContentScale(window.handle).xscale)

"Give the window a new size in points. `events!` tells when it has it."
function Base.resize!(window::Window, width, height)
    steps = scale(window) / pixels_per_step(window)
    GLFW.SetWindowSize(window.handle, round(Int, width * steps), round(Int, height * steps))
    return window
end
title!(window::Window, title) = GLFW.SetWindowTitle(window.handle, title)

"The pixels of a point on the main screen, or 1 on a computer without one."
function main_scale()
    try
        GLFW.Init()
        return Float64(GLFW.GetMonitorContentScale(GLFW.GetPrimaryMonitor()).xscale)
    catch error
        error isa GLFW.GLFWError || rethrow()
        return 1.0
    end
end
# How many pictures the main screen shows in a second.
function pictures_per_second()
    monitor = GLFW.GetPrimaryMonitor()
    rate = monitor.handle == C_NULL ? 0 : Int(GLFW.GetVideoMode(monitor).refreshrate)
    ## A display that doesn't tell its rate gives 0.
    return rate == 0 ? 60 : clamp(rate, 30, 240)
end

"""
    on_main_thread(f)

Start `f` as a task on Julia's main thread, the only one on which the systems let a program use windows. The task waits
while the main thread computes something else, such as what the user typed in the REPL.
"""
function on_main_thread(f)
    task = Task(f)
    task.sticky = true
    ccall(:jl_set_task_tid, Cint, (Any, Cint), task, 0) == 1 || error("Julia's main thread takes no task")
    return schedule(task)
end

Base.isopen(window::Window) = haskey(WINDOWS, window.handle) && !GLFW.WindowShouldClose(window.handle)
# Close the window. A host that drew in it must not draw any more.
function Base.close(window::Window)
    isnothing(pop!(WINDOWS, window.handle, nothing)) && return
    close(window.surface)
    GLFW.DestroyWindow(window.handle)
    return
end

# TODO: On macOS, `GLFW.PollEvents` returns only when the user lets go of the edge of a window, so until then the window
# shows its last picture, stretched. Draw in the callback that GLFW calls meanwhile.
"What the user did in `window` since the last call. Call it on Julia's main thread."
function events!(window::Window)
    GLFW.PollEvents()
    read_scrolls!()
    events = Event[]
    for event in window.events
        ## Only the last of several places of the pointer counts.
        event isa Moved && !isempty(events) && last(events) isa Moved && pop!(events)
        push!(events, event)
    end
    empty!(window.events)
    for event in events
        event isa Resized && resize!(window.surface, event.width, event.height)
    end
    return events
end
