# Milliseconds per frame of lines!, with the limits of the axis moving in every frame. Run it in a checkout of each version, after its library is built.
#     julia --project=. stripes.jl
using WgpuMakie, Random, Printf, Statistics; using WgpuMakie: Makie; using .Makie
const D = WgpuMakie.Desktop
WgpuMakie.activate!(; visible = false, px_per_unit = 2)
const PLACES = (
    random = (r, n) -> [Point2f((i - 0.5) / n, rand(r)) for i in 1:n],                                 # the repair keeps the most points here
    noise = (r, n) -> [Point2f((i - 0.5) / n, 0.5 + 0.3sin(12i / n) + 0.05randn(r)) for i in 1:n],
    slanted = (r, n) -> [(u = (i - 0.5) / n; v = 0.15randn(r); Point2f(u + v, 0.5 + 0.3(u - 0.5) - v)) for i in 1:n],
    walk = (r, n) -> (y = cumsum(randn(r, n)); y .-= minimum(y); [Point2f((i - 0.5) / n, 0.05 + 0.9y[i] / maximum(y)) for i in 1:n]),
    smooth = (r, n) -> [Point2f((i - 0.5) / n, 0.5 + 0.4sin(40i / n)) for i in 1:n])                 # goes back nowhere: no change expected
function frame_time(place, n, plots, width, colors)
    r = Xoshiro(1); fig = Figure(size = (1194, 791), figure_padding = 0); ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
    for _ in 1:plots; lines!(ax, PLACES[place](r, n); linewidth = width, color = colors ? rand(r, Float32, n) : :blue); end
    screen = display(fig); Makie.colorbuffer(screen); i = 0
    step!() = (i += 1; limits!(ax, 0.0005 * (i % 40), 1 + 0.0005 * (i % 40), 0, 1); @lock WgpuMakie.FIGURE_LOCK begin; WgpuMakie.tell_library!(screen); D.draw!(screen.drawing, screen.picture, 2f0); end)
    frames(m) = (foreach(_ -> step!(), 1:m); D.pixels(screen.picture))
    frames(4); first_ = @elapsed frames(1); m = clamp(round(Int, 0.12 / first_), 1, 20)
    ms = median(map(_ -> (t = @elapsed(frames(m)); (t - @elapsed(D.pixels(screen.picture))) / m * 1000), 1:5)); close(screen); return ms
end
for place in keys(PLACES), (n, plots) in ((1000, 1), (100_000, 1), (1_000_000, 1), (10_000_000, 1), (1_000_000, 10)), width in (0.5, 1.5), colors in (place == :random && plots == 1 ? (false, true) : (false,))
    @printf("%s | %d x %d | width %.1f | %s | %.2f\n", place, plots, n, width, colors ? "a color each" : "one color", frame_time(place, n, plots, width, colors)); flush(stdout); GC.gc()
end
