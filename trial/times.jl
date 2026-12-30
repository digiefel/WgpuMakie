# Never merged: frame times of 2D `lines!` in one color, to compare two versions of WgpuMakie.
#
#     julia --project=<checkout> trial/times.jl <name> <results>    ms per frame at 3024 x 1720 while the axis pans
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
fit(v) = (v .- minimum(v)) ./ (maximum(v) - minimum(v))
# A random walk in the plane, of which few points can be left out, and a sine with noise, which has many points in each column of pixels.
walk(n, j) = (r = Xoshiro(j); Point2f.(fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n)))))
wave(n, j) = (r = Xoshiro(j); [Point2f(x, 0.5 + 0.03mod1(j, 10) + 0.3sin(20x + j ÷ 10) + 0.05randn(r)) for x in range(0, 1; length = n)])
# A sine without noise, as from a simulation: where it is flat, many points in a row lie within half a pixel.
smooth(n, j) = [Point2f(x, 0.5 + 0.03mod1(j, 10) + 0.3sin(20x + j ÷ 10)) for x in range(0, 1; length = n)]
# The same wave from the bottom to the top, a walk with a gap every 10,000 points, 1,000 turns of an ellipse, 100 sweeps to and fro, all points in one place,
# and a spike in every 256 points.
upward(n, j) = [Point2f(p[2], p[1]) for p in wave(n, j)]
gaps(n, j) = (p = walk(n, j); p[1:10_000:n] .= Ref(Point2f(NaN)); p)
turns(n, j) = (r = Xoshiro(j); [Point2f(0.5 + 0.4cos(2000pi * i / n) + 0.001randn(r), 0.5 + 0.3sin(2000pi * i / n)) for i in 1:n])
sweeps(n, j) = (r = Xoshiro(j); [(x = abs(mod(200i / n, 2) - 1); Point2f(x, 0.5 + 0.3tanh(10(x - 0.5 + (mod(200i / n, 2) < 1 ? 0.05 : -0.05))) + 0.002randn(r))) for i in 1:n])
place(n, j) = (r = Xoshiro(j); [Point2f(0.5 + 0.0001randn(r), 0.5 + 0.0001randn(r)) for i in 1:n])
spikes(n, j) = (r = Xoshiro(j); [Point2f(i / n + (i % 256 == 0) * 0.02, 0.5 + 0.05randn(r)) for i in 1:n])
median(x) = sort(x)[cld(length(x), 2)]

function open_figure(n, k, axes, shape)
    fig = Figure(size = (1512, 860)); side = isqrt(axes)
    all = [Axis(fig[1 + (i - 1) ÷ side, 1 + (i - 1) % side]; limits = (0, 1, 0, 1)) for i in 1:axes]
    lines = [lines!(all[1 + j % axes], shape(n, j); color = :royalblue) for j in 1:k]
    Makie.update_state_before_display!(fig)
    description, target = Description(), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
    show!() = (bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2))
    return all, lines, target, show!
end
# The same, zoomed out until the lines take a fifth of the axis from left to right.
pan_far!(all, i) = foreach(ax -> limits!(ax, -2 + 0.0005i, 3 + 0.0005i, 0.0005i, 0.95 + 0.0005i), all)
pan!(all, i) = foreach(ax -> limits!(ax, 0.0005i, 0.95 + 0.0005i, 0.0005i, 0.95 + 0.0005i), all)

version, results = ARGS
function measure(name, step!, target, show!)
    foreach(i -> (step!(i); show!(); Desktop.pixels(target)), 1:4)
    times, i, start = Float64[], 5, time()
    while length(times) < 8 || time() - start < 0.7 && length(times) < 60
        push!(times, @elapsed((for _ in 1:2; step!(i); show!(); i += 1; end; Desktop.pixels(target))) / 2)
        time() - start > 8 && break
    end
    line = join((version, name, round.(1000 .* (median(times), minimum(times)); digits = 1)...), " | ")
    println(line); open(io -> println(io, line), results, "a")
end
# Zoomed in until a tenth of the axis fills it.
pan_near!(all, i) = foreach(ax -> limits!(ax, 0.45 + 0.0001i, 0.55 + 0.0001i, 0.45 + 0.0001i, 0.55 + 0.0001i), all)
# main can hang at a walk of 10M points on one of GitHub's Macs, so that version skips it.
const SKIPS_WALK = get(ENV, "SKIPS_WALK", "") != ""
for (shape, sizes) in (wave => ((1, 1000), (1000, 1000), (1, 1_000_000), (1, 10_000_000), (10, 1_000_000), (100, 50_000)), walk => ((1, 1000), (1000, 1000), (1, 1_000_000), (1, 10_000_000), (10, 1_000_000)),
        (s => ((1, 1_000_000), (10, 1_000_000)) for s in (upward, gaps, turns, sweeps, place, spikes, smooth))...), (k, n) in sizes
    n > 1_000_000 && shape == walk && SKIPS_WALK && continue
    occursin(Regex(get(ENV, "ONLY", "")), "$k x $n, $shape") || continue
    all, lines, target, show! = open_figure(n, k, 1, shape)
    show!()
    for (move!, view) in ((pan!, "pan"), (pan_far!, "zoomed out"), (pan_near!, "zoomed in"))
        measure("$k x $n, $shape, $view", i -> move!(all, i), target, show!)
    end
    GC.gc()
end
haskey(ENV, "ONLY") || let (all, lines, target, show!) = open_figure(1000, 1000, 100, wave)
    show!(); measure("1000 x 1000, wave, in 100 axes, one pans", i -> pan!(all[1:1], i), target, show!)
end
for (k, n) in ((1, 1000), (1000, 1000), (1, 1_000_000))
    haskey(ENV, "ONLY") && break
    all, lines, target, show! = open_figure(n, k, 1, wave); data = [wave(n, j) for j in 1:(k + 1)]
    show!(); measure("$k x $n, wave, all get new points", i -> foreach(j -> (lines[j][1] = data[j + i % 2]), 1:k), target, show!)
end
