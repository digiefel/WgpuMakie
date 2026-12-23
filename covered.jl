# Say why a window of the Julia viewer on macOS does not draw again after a larger one covered it: julia --project=. covered.jl
#
# Two times, a larger window opens over the first one and closes again. Each line is a moment: whether the viewer thinks that the user sees the
# first window, what macOS says, which window lies over its center, and how often the viewer looked at the figure in the last half second.
using WgpuMakie, WgpuMakie.Makie, Printf
const Desktop = WgpuMakie.Desktop
struct Place
    x::Float64
    y::Float64
end
struct Frame
    x::Float64
    y::Float64
    width::Float64
    height::Float64
end
selector(name) = ccall(:sel_registerName, Ptr{Cvoid}, (Cstring,), name)
function open_figure(size, moves)
    points = Observable(Point2f.(1:10, sin.(1:10)))
    fig, _, _ = scatterlines(points; figure = (; size))
    looks = Ref(0)
    on(_ -> (looks[] += 1; moves && (points[] = Point2f.(1:10, sin.((1:10) .+ 3time())))), events(fig).tick)
    return display(WgpuMakie.Screen(; viewer = :julia), fig), looks
end
screen, looks = open_figure((600, 400), true)
native = screen.window.native
number = Desktop.send(Culong, native, "windowNumber") % Int
start = time()
function report(what, seconds)
    for _ in 1:(2seconds)
        looks[] = 0
        sleep(0.5)
        frame = ccall(:objc_msgSend, Frame, (Ptr{Cvoid}, Ptr{Cvoid}), native, selector("frame"))
        middle = Place(frame.x + frame.width / 2, frame.y + frame.height / 2)
        top = ccall(:objc_msgSend, Int, (Ptr{Cvoid}, Ptr{Cvoid}, Place, Int), Desktop.class("NSWindow"), selector("windowNumberAtPoint:belowWindowWithWindowNumber:"), middle, 0)
        app = Desktop.send(Ptr{Cvoid}, Desktop.class("NSApplication"), "sharedApplication")
        ours = ccall(:objc_msgSend, Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}, Int), app, selector("windowWithWindowNumber:"), top) != C_NULL
        @printf("%5.1f s  %-22s viewer sees it %-5s  macOS shows it %-5s  on screen %-5s  over its center: %-28s app is active %-5s  looks %d\n", time() - start, what, screen.window.seen,
            Desktop.send(Culong, native, "occlusionState") & 2 != 0, Desktop.send(Bool, native, "isVisible"),
            top == number ? "itself" : ours ? "another window of this app" : "a window of another program", Desktop.send(Bool, app, "isActive"), looks[])
    end
end
report("alone", 2)
for turn in 1:2
    Desktop.place!(screen.window, 200, 200)
    over, _ = open_figure((900, 700), false)
    Desktop.place!(over.window, 100, 100)
    report("covered", 2)
    close(over)
    report("the other one closed", 3)
end
println("The task that draws the windows: ", WgpuMakie.SHOWING[])
close(screen)
