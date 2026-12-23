# Measure what a window of the Julia viewer needs while nothing changes: julia --project=. idle.jl. It is open for about 20 seconds.
using WgpuMakie, WgpuMakie.Makie
const Desktop = WgpuMakie.Desktop
WgpuMakie.activate!(viewer = :julia)
# The kinds of the events that the window got.
const EVENTS = Dict{Symbol, Int}()
fig = Figure(size = (400, 300))
scatterlines!(Axis(fig[1, 1]), 1:10, sin.(1:10))
screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
Desktop.place!(screen.window, 20, 60)
on(_ -> (EVENTS[:moves] = get(EVENTS, :moves, 0) + 1), events(fig).mouseposition)
on(_ -> (EVENTS[:entered] = get(EVENTS, :entered, 0) + 1), events(fig).entered_window)
on(_ -> (EVENTS[:focus] = get(EVENTS, :focus, 0) + 1), events(fig).hasfocus)
on(_ -> (EVENTS[:sizes] = get(EVENTS, :sizes, 0) + 1), events(fig).window_area)
processor() = @ccall(clock()::Culong) / 1_000_000
for second in 1:18
    empty!(EVENTS)
    used, start = processor(), time()
    sleep(1)
    println(second, " s: ", round(100 * (processor() - used) / (time() - start); digits = 1), " % of a core, seen ", screen.window.seen, ", pointer over it ", screen.window.is_hovered,
        ", rests ", screen.window.rests, ", last change ", round(time() - screen.changed; digits = 2), " s ago, messages of the last description ", screen.description.batch.used,
        " bytes, listeners of ticks ", length(events(fig).tick.listeners), ", events ", EVENTS)
end
close(screen)
