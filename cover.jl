# When does macOS count a window of WgpuMakie as covered? Prints what the system says of both windows.
using WgpuMakie
using WgpuMakie: Desktop
struct Rect; x::Float64; y::Float64; w::Float64; h::Float64; end
sel(name) = @ccall sel_registerName(name::Cstring)::Ptr{Cvoid}
for T in (Rect, Culong, Clong, Bool, Float64)
    @eval ask(::Type{$T}, object, name) = ccall(:objc_msgSend, $T, (Ptr{Cvoid}, Ptr{Cvoid}), object, sel(name))
end
native(window) = Ptr{Cvoid}(ccall(Desktop.GLFW.address(:glfwGetCocoaWindow), Ptr{Cvoid}, (Desktop.GLFW.Window,), window.handle))
function tell(name, window)
    w = native(window)
    println(name, ": frame ", ask(Rect, w, "frame"), " occlusion ", ask(Culong, w, "occlusionState"), " shown ", ask(Bool, w, "isVisible"),
        " opaque ", ask(Bool, w, "isOpaque"), " alpha ", ask(Float64, w, "alphaValue"), " level ", ask(Clong, w, "level"), " number ", ask(Clong, w, "windowNumber"),
        " order ", ask(Clong, w, "orderedIndex"), " seen ", window.seen, " miniaturized ", ask(Bool, w, "isMiniaturized"), " space ", ask(Bool, w, "isOnActiveSpace"))
end
move!(window, x, y) = Desktop.on_viewer_thread() do
    ccall(Desktop.GLFW.address(:glfwSetWindowPos), Cvoid, (Desktop.GLFW.Window, Cint, Cint), window.handle, x, y)
end
display_bounds = @ccall "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics".CGDisplayBounds((@ccall "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics".CGMainDisplayID()::UInt32)::UInt32)::Rect
println("screen ", display_bounds)
WgpuMakie.activate!(viewer = :julia)
fig = Figure(size = (320, 240)); scatter!(Axis(fig[1, 1]), 1:3)
screen = display(fig)
println(typeof(screen)); sleep(3)
move!(screen.window, 100, 100); sleep(2)
tell("alone", screen.window)
for (place, size) in (((100, 100), (700, 600)), ((100, 60), (700, 600)), ((60, 60), (420, 340)), ((60, 60), (700, 600))), drawn in (false, true)
    cover = if drawn
        other = Figure(size = size); scatter!(Axis(other[1, 1]), 1:3)
        display(WgpuMakie.Screen(), other).window
    else
        Desktop.on_viewer_thread(() -> Desktop.Window(Desktop.device(), "cover", size...))
    end
    move!(cover, place...)
    for second in (1, 3)
        sleep(second == 1 ? 1 : 2)
        println("--- cover at $place of $size, drawn $drawn, after $second s")
        tell("  lower", screen.window); tell("  cover", cover)
    end
    Desktop.on_viewer_thread(() -> close(cover)); sleep(1)
end
