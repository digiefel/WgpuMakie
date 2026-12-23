"""
The functions of GLFW, a C library that opens windows and gets the user's input.

A program may use a copy of GLFW on one thread only. GLMakie uses the copy of `GLFW_jll` on Julia's main thread. On Linux and
Windows, the viewer has a thread of its own for its windows, so it loads a second copy of the file:

    GLMakie     ──▶ libglfw of `GLFW_jll`            ──▶ Julia's main thread
    WgpuMakie   ──▶ copy in the scratch space        ──▶ the viewer's thread

macOS allows windows only on the main thread, so there both use the same copy.
"""
module GLFW

using GLFW_jll: GLFW_jll
using Libdl: Libdl
using Scratch: @get_scratch!

@static if Sys.isapple()
    library_file() = GLFW_jll.libglfw_path
else
    function library_file()
        original = realpath(GLFW_jll.libglfw_path)
        ## The folder of the original is named after its contents.
        folder = mkpath(joinpath(@get_scratch!("glfw"), basename(dirname(dirname(original)))))
        file = joinpath(folder, "wgpumakie-" * basename(original))
        if !isfile(file)
            ## Another Julia can do the same at this moment, so the finished file appears at once.
            unfinished = tempname(folder)
            cp(original, unfinished)
            try
                mv(unfinished, file; force = true)
            catch
                isfile(file) || rethrow()
            end
        end
        return file
    end
end
const LIBRARY = Base.OncePerProcess{Ptr{Cvoid}}(() -> Libdl.dlopen(library_file()))
address(name) = Libdl.dlsym(LIBRARY(), name)

struct Window
    handle::Ptr{Cvoid}
end
struct Monitor
    handle::Ptr{Cvoid}
end
struct VideoMode
    width::Cint
    height::Cint
    red::Cint
    green::Cint
    blue::Cint
    pictures_per_second::Cint
end

# The numbers of `glfw3.h`.
const RELEASE, PRESS, REPEAT = Cint(0), Cint(1), Cint(2)
const VISIBLE, HOVERED, SCALE_TO_MONITOR, CLIENT_API, NO_API = 0x00020004, 0x0002000B, 0x0002200C, 0x00022001, 0
const PLATFORM_WAYLAND, PLATFORM_X11 = Cint(0x00060003), Cint(0x00060004)

"Start GLFW, and return whether the computer has a screen for it."
Init() = ccall(address(:glfwInit), Cint, ()) == 1
function last_error()
    text = Ref{Cstring}(C_NULL)
    code = ccall(address(:glfwGetError), Cint, (Ref{Cstring},), text)
    return code == 0 ? "" : unsafe_string(text[])
end
GetPlatform() = ccall(address(:glfwGetPlatform), Cint, ())

WindowHint(hint, value) = ccall(address(:glfwWindowHint), Cvoid, (Cint, Cint), hint, value)
DefaultWindowHints() = ccall(address(:glfwDefaultWindowHints), Cvoid, ())
function CreateWindow(width, height, title)
    window = ccall(address(:glfwCreateWindow), Window, (Cint, Cint, Cstring, Ptr{Cvoid}, Ptr{Cvoid}), width, height, title, C_NULL, C_NULL)
    window.handle == C_NULL && error("GLFW opened no window: ", last_error())
    return window
end
DestroyWindow(window) = ccall(address(:glfwDestroyWindow), Cvoid, (Window,), window)
HideWindow(window) = ccall(address(:glfwHideWindow), Cvoid, (Window,), window)
SetWindowTitle(window, title) = ccall(address(:glfwSetWindowTitle), Cvoid, (Window, Cstring), window, title)
SetWindowSize(window, width, height) = ccall(address(:glfwSetWindowSize), Cvoid, (Window, Cint, Cint), window, width, height)
GetWindowAttrib(window, attribute) = ccall(address(:glfwGetWindowAttrib), Cint, (Window, Cint), window, attribute)
WindowShouldClose(window) = ccall(address(:glfwWindowShouldClose), Cint, (Window,), window) == 1
SetWindowShouldClose(window, value) = ccall(address(:glfwSetWindowShouldClose), Cvoid, (Window, Cint), window, value)
for name in (:GetWindowSize, :GetFramebufferSize)
    @eval function $name(window)
        width, height = Ref{Cint}(0), Ref{Cint}(0)
        ccall(address($(QuoteNode(Symbol(:glfw, name)))), Cvoid, (Window, Ref{Cint}, Ref{Cint}), window, width, height)
        return (width = Int(width[]), height = Int(height[]))
    end
end
# The pixels of a point, across and down.
for (name, T) in ((:GetWindowContentScale, Window), (:GetMonitorContentScale, Monitor))
    @eval function $name(thing)
        x, y = Ref{Cfloat}(1), Ref{Cfloat}(1)
        ccall(address($(QuoteNode(Symbol(:glfw, name)))), Cvoid, ($T, Ref{Cfloat}, Ref{Cfloat}), thing, x, y)
        return Float64(x[])
    end
end
GetPrimaryMonitor() = ccall(address(:glfwGetPrimaryMonitor), Monitor, ())
GetVideoMode(monitor) = unsafe_load(ccall(address(:glfwGetVideoMode), Ptr{VideoMode}, (Monitor,), monitor))

# Call the C functions of the windows for what happened. Julia's garbage collector runs while these wait.
PollEvents() = @ccall gc_safe = true $(address(:glfwPollEvents))()::Cvoid
WaitEvents(seconds) = @ccall gc_safe = true $(address(:glfwWaitEventsTimeout))(seconds::Cdouble)::Cvoid
"End `WaitEvents` on the thread that waits in it. Any thread can call this."
PostEmptyEvent() = ccall(address(:glfwPostEmptyEvent), Cvoid, ())

GetWin32Window(window) = ccall(address(:glfwGetWin32Window), Ptr{Cvoid}, (Window,), window)
GetCocoaWindow(window) = ccall(address(:glfwGetCocoaWindow), Ptr{Cvoid}, (Window,), window)
GetX11Display() = ccall(address(:glfwGetX11Display), Ptr{Cvoid}, ())
GetX11Window(window) = ccall(address(:glfwGetX11Window), Culong, (Window,), window)
GetWaylandDisplay() = ccall(address(:glfwGetWaylandDisplay), Ptr{Cvoid}, ())
GetWaylandWindow(window) = ccall(address(:glfwGetWaylandWindow), Ptr{Cvoid}, (Window,), window)

"Let GLFW call the C function `reaction` for each event of the kind `name`, such as `:Key`."
listen!(window, name, reaction) = ccall(address(Symbol(:glfwSet, name, :Callback)), Ptr{Cvoid}, (Window, Ptr{Cvoid}), window, reaction)

end
