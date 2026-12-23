# # GLFW
#
# GLFW is a C library that opens windows and gets the user's input, on every system. The program that uses the viewer loads it, and the
# viewer finds its functions by their names.

@functions(Glfw, glfwInit, glfwGetError, glfwGetPlatform, glfwWindowHint, glfwDefaultWindowHints, glfwCreateWindow, glfwDestroyWindow, glfwHideWindow,
    glfwSetWindowTitle, glfwSetWindowSize, glfwSetWindowPos, glfwGetWindowPos, glfwGetWindowAttrib, glfwGetWindowSize, glfwGetWindowFrameSize, glfwGetFramebufferSize, glfwGetWindowContentScale,
    glfwGetPrimaryMonitor, glfwGetMonitorContentScale, glfwGetVideoMode, glfwPollEvents, glfwWaitEvents, glfwWaitEventsTimeout,
    glfwPostEmptyEvent, glfwGetTime, glfwGetWin32Window, glfwGetCocoaWindow, glfwGetX11Window, glfwGetWaylandDisplay, glfwGetWaylandWindow,
    glfwSetFramebufferSizeCallback, glfwSetWindowRefreshCallback, glfwSetWindowIconifyCallback, glfwSetWindowCloseCallback, glfwSetCursorPosCallback,
    glfwSetMouseButtonCallback, glfwSetKeyCallback, glfwSetCharCallback, glfwSetCursorEnterCallback, glfwSetWindowFocusCallback, glfwSetDropCallback,
    glfwSetScrollCallback)

# The numbers of `glfw3.h`.
const PRESS = Cint(1)
const HAS_KEYBOARD, VISIBLE, HOVERED, SCALE_TO_MONITOR, CLIENT_API, NO_API = Cint(0x00020001), Cint(0x00020004), Cint(0x0002000B), Cint(0x0002200C), Cint(0x00022001), Cint(0)
const PLATFORM_WAYLAND, PLATFORM_X11 = Cint(0x00060003), Cint(0x00060004)

# A window of GLFW is an address.
const Handle = Ptr{Cvoid}

# The way to call the function `name` of GLFW: `@glfw app.glfw.glfwHideWindow(handle::Handle)::Cvoid`.
macro glfw(call)
    (; args) = call
    f, result = args
    types = Expr(:tuple, (argument.args[2] for argument in f.args[2:end])...)
    return esc(:(ccall(there($(f.args[1])), $result, $types, $((argument.args[1] for argument in f.args[2:end])...))))
end

# Two numbers that GLFW writes to addresses.
@inline function two(ask, region::At{Region}, ::Type{T}) where {T}
    both = given!(region, (T(0), T(0)))
    ask(Ptr{T}(both), Ptr{T}(both) + sizeof(T))
    values = unsafe_load(both)
    give_back!(region, both)
    return values
end
window_size(app, handle::Handle) = two((x, y) -> (@glfw app.glfw.glfwGetWindowSize(handle::Handle, x::Ptr{Cint}, y::Ptr{Cint})::Cvoid), app.own, Cint)
frame_size(app, handle::Handle) = two((x, y) -> (@glfw app.glfw.glfwGetFramebufferSize(handle::Handle, x::Ptr{Cint}, y::Ptr{Cint})::Cvoid), app.own, Cint)
function title_height(app, handle::Handle)
    none = Ptr{Cint}(C_NULL)
    return Float64(two((top, _) -> (@glfw app.glfw.glfwGetWindowFrameSize(handle::Handle, none::Ptr{Cint}, top::Ptr{Cint}, none::Ptr{Cint}, none::Ptr{Cint})::Cvoid), app.own, Cint)[1])
end
# How many pixels a unit of the figure has: 2 on most screens of a Mac, and what the user chose in the settings elsewhere.
window_scale(app, handle::Handle) = Float64(two((x, y) -> (@glfw app.glfw.glfwGetWindowContentScale(handle::Handle, x::Ptr{Cfloat}, y::Ptr{Cfloat})::Cvoid), app.own, Cfloat)[1])
