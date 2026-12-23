# Measure what a window of the Julia viewer needs while nothing changes: julia --project=. idle.jl. It opens for 15 seconds.
using WgpuMakie, WgpuMakie.Makie
WgpuMakie.activate!(viewer = :julia)
fig = Figure(size = (600, 400))
scatterlines!(Axis(fig[1, 1]), 1:10, sin.(1:10))
screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
sleep(4)
processor() = @ccall(clock()::Culong) / 1_000_000
for _ in 1:2
    used, start = processor(), time()
    sleep(5)
    println("Nothing changes: ", round(100 * (processor() - used) / (time() - start); digits = 2), " % of a core. The user sees the window: ", screen.window.seen,
        ", the pointer is over it: ", screen.window.is_hovered, ", it rests: ", screen.window.rests)
end
close(screen)
