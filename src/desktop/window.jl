# Windows, which GLFW opens. GLFW gets their events only on Julia's main thread, as macOS demands.

abstract type Event end
# The window has a new size, in pixels.
struct Resized <: Event
    width::Int
    height::Int
end

"""
    Window(device, title, width, height; visible = true)

A window with a part to draw on of `width` × `height` points. `events!(window)` takes what the user did since
the last call.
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
    GLFW.SetFramebufferSizeCallback(handle, (_, width, height) -> push!(window.events, Resized(width, height)))
    listen_to_scrolls!(window)
    return window
end

Base.isopen(window::Window) = haskey(WINDOWS, window.handle) && !GLFW.WindowShouldClose(window.handle)
# Close the window. Close its host before, because the host draws on the surface of the window.
function Base.close(window::Window)
    isnothing(pop!(WINDOWS, window.handle, nothing)) || GLFW.DestroyWindow(window.handle)
    return
end

"What the user did in `window` since the last call. Call it on Julia's main thread."
function events!(window::Window)
    GLFW.PollEvents()
    events = copy(window.events)
    empty!(window.events)
    for event in events
        event isa Resized && resize!(window.surface, event.width, event.height)
    end
    return events
end
