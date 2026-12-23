# What a resting window costs while the user works in other programs, for 5 minutes: julia --project=. input-elsewhere.jl
using WgpuMakie, WgpuMakie.Makie
const Desktop = WgpuMakie.Desktop
WgpuMakie.activate!(viewer = :julia)
processor() = @ccall(clock()::Culong) / 1_000_000
const GRAPHICS = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
inputs() = Int(@ccall GRAPHICS.CGEventSourceCounterForEventType(0::Int32, typemax(UInt32)::UInt32)::UInt32)
fig = Figure(size = (300, 200)); scatterlines!(Axis(fig[1, 1]), 1:10, sin.(1:10))
screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
Desktop.place!(screen.window, 20, 60)
sleep(4)
for second in 1:300
    used, start, before, over = processor(), time(), inputs(), 0
    for _ in 1:10
        sleep(0.1)
        over += screen.window.clock.watch[].is_over
    end
    count = inputs() - before
    count == 0 && continue
    println(second, " s: ", round(100 * (processor() - used) / (time() - start); digits = 2), " % of a core, inputs of all programs ", count, ", pointer over the window ", over,
        " of 10 times, has the keyboard ", screen.window.clock.watch[].is_focused, ", rests ", screen.window.rests)
end
close(screen)
