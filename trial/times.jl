# The time of a frame at 3024 x 1720 pixels while the figure is zoomed or turned, in ms: julia --project=<checkout> times.jl <version> <results> [<sizes>]
# Sizes: "1x1000 1x1000000 1x10000000 10x1000000". Each result has: version, plot, plots x points, first frame, frame (median), fastest frame.
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
const VERSION_NAME, RESULTS = ARGS[1], ARGS[2]
const SIZES = [parse.(Int, split(s, 'x')) for s in split(get(ARGS, 3, "1x1000 1x1000000 1x10000000 10x1000000"))]
const WAYS = Dict("FXAA" => (; gbaa = false), "SMAA" => (; gbaa = false, smaa = true), "MSAA" => (; gbaa = false, fxaa = false, msaa = true), "GBAA" => (;))
describing() = Description(; WAYS[VERSION_NAME]...)
wave(n, j) = (r = Xoshiro(j); [Point2f(x, 0.5 + 0.03j + 0.3sin(20x) + 0.05randn(r)) for x in range(0, 1; length = n)])
flat(n, j) = rand(Xoshiro(j), Point2f, n)
cloud(n, j) = (r = Xoshiro(j); [Point3f(randn(r, Vec3f) ./ 3) for _ in 1:n])
walk(n, j) = (r = Xoshiro(j); p = cumsum(randn(r, Vec3f, n)); Point3f.(p ./ (2 * maximum(maximum.(p)))))
colors(n) = rand(Xoshiro(9), Float32, n)
grid(n, j) = (r = range(-1, 1; length = round(Int, sqrt(n))); (r, r, [0.2f0 * sin(9x + j) * cos(9y) + 0.05f0 * j for x in r, y in r]))
const PLOTS = [
    "lines! in 2D, a color per point" => (Axis, (a, n, j) -> lines!(a, wave(n, j); linewidth = 1.5, color = colors(n))),
    "lines! in 2D" => (Axis, (a, n, j) -> lines!(a, wave(n, j); linewidth = 1.5)),
    "scatter! in 2D" => (Axis, (a, n, j) -> scatter!(a, flat(n, j); markersize = 6)),
    "scatter! in 2D, transparent" => (Axis, (a, n, j) -> scatter!(a, flat(n, j); markersize = 6, color = (:blue, 0.2))),
    "lines! in 3D" => (LScene, (a, n, j) -> lines!(a, walk(n, j); linewidth = 1.5)),
    "scatter! in 3D, a color per point" => (LScene, (a, n, j) -> scatter!(a, cloud(n, j); markersize = 6, color = colors(n))),
    "surface! in 3D" => (LScene, (a, n, j) -> surface!(a, grid(n, j)...)),
]
median(x) = sort(x)[cld(length(x), 2)]
function measure(A, draw!, n, k)
    fig = Figure(size = (1512, 860)); ax = A(fig[1, 1]); foreach(j -> draw!(ax, n, j), 1:k)
    if A == Axis
        limits!(ax, 0, 1, 0, 1); step! = i -> limits!(ax, 0.0005i, 0.95 + 0.0005i, 0.0005i, 0.95 + 0.0005i)
    else
        cam3d!(ax.scene; eyeposition = Vec3f(2, 2, 1.5), lookat = Vec3f(0), upvector = Vec3f(0, 0, 1), center = false)
        step! = i -> Makie.rotate_cam!(ax.scene, 0.0, 0.01, 0.0)
    end
    Makie.update_state_before_display!(fig)
    description, target = describing(), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
    show!() = (bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2))
    bytes = copy(describe!(description, fig))
    first = @elapsed (Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2); Desktop.pixels(target))
    foreach(i -> (step!(i); show!(); Desktop.pixels(target)), 1:4)
    ## Two frames at a time, as a window has them, for at least a second.
    times, i, start = Float64[], 5, time()
    while length(times) < 8 || time() - start < 1.0 && length(times) < 60
        push!(times, @elapsed((for _ in 1:2; step!(i); show!(); i += 1; end; Desktop.pixels(target))) / 2)
        time() - start > 20 && break
    end
    return round.(1000 .* (first, median(times), minimum(times)); digits = 1)
end
open(RESULTS, "a") do io
    for (name, (A, draw!)) in PLOTS[parse.(Int, split(ENV["PLOTS"], ","))], (k, n) in SIZES
        result = try Base.invokelatest(measure, A, draw!, n, k) catch e; (sprint(showerror, e)[1:min(end, 200)],) end
        foreach(to -> (println(to, join((VERSION_NAME, name, "$k x $n", result...), " | ")); flush(to)), (stdout, io))
        GC.gc()
    end
end
