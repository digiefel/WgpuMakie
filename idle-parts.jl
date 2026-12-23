# Find what a resting window of the Julia viewer costs on macOS: julia --project=. idle-parts.jl
# It prints the use of the processor for each second, how often the library woke Julia, and how many inputs macOS counted for all programs.
using WgpuMakie, WgpuMakie.Makie
const Desktop = WgpuMakie.Desktop
WgpuMakie.activate!(viewer = :julia)
processor() = @ccall(clock()::Culong) / 1_000_000
const GRAPHICS = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
inputs(kind = typemax(UInt32)) = Int(@ccall GRAPHICS.CGEventSourceCounterForEventType(0::Int32, kind::UInt32)::UInt32)
const WAKES = Ref(0)
# The same as in src/desktop/refresh.jl, but it counts.
@eval Desktop function rest(clock::ScreenClock, window)
    clock.link == C_NULL && return wait_for_refresh(clock, window)
    tell_place!(clock, window)
    set_rests!(clock, true)
    start!(clock)
    while (@atomic window.rests) && isopen(window)
        wait(clock.signal)
        tell_place!(clock, window)
        $WAKES[] += 1
        notify(LOOK)
    end
    set_rests!(clock, false)
    return
end
function measure(name, seconds)
    for second in 1:seconds
        WAKES[] = 0
        used, start, before, moves = processor(), time(), inputs(), inputs(UInt32(5))
        sleep(1)
        println(rpad(name, 34), " ", second, " s: ", rpad(round(100 * (processor() - used) / (time() - start); digits = 2), 5), " % of a core, Julia woken ", WAKES[],
            " times, inputs of all programs ", inputs() - before, ", of these moves of the pointer ", inputs(UInt32(5)) - moves)
    end
end
sleep(1)
measure("no window", 5)
fig = Figure(size = (400, 300)); scatterlines!(Axis(fig[1, 1]), 1:10, sin.(1:10))
screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
Desktop.place!(screen.window, 20, 60)
sleep(4)
measure("window at rest", 12)
# As if another program had the keyboard, and the pointer were elsewhere or over the window.
watch = screen.window.clock.watch
println("the window has the keyboard: ", watch[].is_focused, ", the pointer was over it: ", watch[].is_over, ", it lies at ", (watch[].left, watch[].top, watch[].right, watch[].bottom))
# The same window without the signal of the screen, so that nothing wakes Julia: this is what the window itself costs.
Desktop.pause!(screen.window.clock)
measure("window at rest, no screen signal", 8)
Desktop.start!(screen.window.clock)
measure("window at rest again", 8)
close(screen)
sleep(1)
measure("window closed", 5)
