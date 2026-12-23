# A window with 10 million points: julia --project=<environment with WgpuMakie> ten-million.jl [<number of points>] [<regular expression for the names of figures>]
# For each figure, one window opens. The times are milliseconds from the change in Julia until the window has drawn it. Each is the median of 9 changes.
using WgpuMakie, WgpuMakie.Makie, Statistics
const Desktop = WgpuMakie.Desktop
WgpuMakie.activate!(viewer = :julia)
const COUNT = parse(Int, get(ARGS, 1, "10000000"))
const ONLY = Regex(get(ARGS, 2, ""))
is_drawn(screen) = !screen.description.changed && Desktop.look_up!(screen.window).is_drawn
function milliseconds(change!, screen)
    start = time_ns()
    change!()
    sleep(0.001)
    while !is_drawn(screen)
        time_ns() - start > 60_000_000_000 && return NaN
        sleep(0.0005)
    end
    return (time_ns() - start) / 1e6
end
memory() = round(Int, parse(Int, readchomp(`ps -o rss= -p $(getpid())`)) / 1024)
wave(count, shift = 0) = Float32[sin(i * 40f0 / count + shift) + 0.2f0 * sinpi(2 * mod(i * 0.6180339887, 1)) for i in 1:count]
xs = collect(range(0f0, 1f0; length = COUNT))
cloud(shift = 0) = Point2f.(xs, wave(COUNT, shift))
in_space() = [(z = 2f0 * i / COUNT - 1; Point3f(sincos(2.4 * i)..., z) .* (0.7f0 + 0.3f0 * sinpi(2 * mod(i * 0.7548776662, 1)))) for i in 1:COUNT]
axis(fig) = Axis(fig[1, 1]; limits = (0, 1, -1.5, 1.5))
zoom!(ax, k) = limits!(ax, 0.01k, 1 - 0.03k, -1.5, 1.5)
turn!(ax, k) = Makie.rotate_cam!(ax.scene, 0.0, 0.05, 0.0)
space(fig) = LScene(fig[1, 1]; show_axis = false)
figures = [
    "line in a plane" => fig -> (ax = axis(fig); (ax, lines!(ax, cloud()), zoom!)),
    "markers in a plane" => fig -> (ax = axis(fig); (ax, scatter!(ax, cloud(); markersize = 4), zoom!)),
    "markers in space" => fig -> (ax = space(fig); (ax, scatter!(ax, in_space(); markersize = 3), turn!)),
    "line in space" => fig -> (ax = space(fig); (ax, lines!(ax, in_space()), turn!)),
    "heatmap" => fig -> (n = round(Int, sqrt(COUNT)); ax = Axis(fig[1, 1]); (ax, heatmap!(ax, range(0, 1; length = n), range(-1, 1; length = n), rand(Float32, n, n)), zoom!)),
]
println("$COUNT points, Julia uses $(memory()) MB before the first window")
for (name, draw!) in figures
    occursin(ONLY, name) || continue
    fig = Figure(size = (900, 600))
    ax, plot, move! = draw!(fig)
    first_picture = @elapsed begin
        screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
        while !is_drawn(screen) sleep(0.001) end
    end
    Desktop.place!(screen.window, 40, 60)
    sleep(1)
    moves = [milliseconds(() -> move!(ax, k), screen) for k in 1:10][2:end]
    colors = name == "heatmap" ? Float64[] : [milliseconds(() -> plot.color = RGBAf(k / 10, 0.3, 0.6, 1), screen) for k in 1:10][2:end]
    old, new = name == "heatmap" ? (plot[3][], 1 .- plot[3][]) : (plot[1][], -1 .* plot[1][])
    put!(data) = name == "heatmap" ? (plot[3] = data) : (plot[1] = data)
    data = [milliseconds(() -> put!(isodd(k) ? new : old), screen) for k in 1:10][2:end]
    put!(old)
    sleep(1)
    pictures() = (Desktop.look_up!(screen.window); screen.window.pictures)
    ## A transition of 2 seconds, to other limits and to other data.
    function play(change!)
        start = pictures()
        called = @elapsed WgpuMakie.play!(change!, fig; duration = 2)
        sleep(2.5)
        return "$(pictures() - start) pictures in 2 s, after $(round(Int, 1000called)) ms"
    end
    moved = play(() -> move!(ax, 3))
    replaced = play(() -> put!(new))
    show_time(times) = isempty(times) ? "-" : string(round(median(times); digits = 1), " (", round(maximum(times); digits = 1), ")")
    println(rpad(name, 20), "first picture ", round(first_picture; digits = 2), " s; median and longest ms: move ", show_time(moves), ", color ", show_time(colors), ", new data ", show_time(data))
    println("    play the move: ", moved, "; play the new data: ", replaced, "; ", memory(), " MB; failed: ", screen.window.has_failed)
    haskey(ENV, "PICTURES") && save(joinpath(ENV["PICTURES"], replace(name, ' ' => '-') * ".png"), Makie.colorbuffer(screen))
    close(screen)
    GC.gc()
end
