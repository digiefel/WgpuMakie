# Never merged: frame times of large plots of which most lies out of view, to compare versions of WgpuMakie.
#     julia --project=<checkout> trial/view-times.jl <version> <results> [<folder for pictures>]
# ONLY: a pattern for the names of the cases. SMALL: a divisor of all sizes, for a check without a graphics card.
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE, SMALL = Desktop.device(), parse(Int, get(ENV, "SMALL", "1"))
version, results = ARGS
fit(v) = (v .- minimum(v)) ./ (maximum(v) - minimum(v))
mean(x) = sum(x) / length(x)
median(x) = sort(x)[cld(length(x), 2)]

# Neighbors in the data are neighbors in the plot in `walk`, `wave` and `path`, and lie anywhere in `cloud`.
walk(n, j) = (r = Xoshiro(j); Point2f.(fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n)))))
wave(n, j) = (r = Xoshiro(j); [Point2f(x, 0.5 + 0.3sin(20x + j) + 0.05randn(r)) for x in range(0, 1; length = n)])
cloud(n, j) = (r = Xoshiro(j); [Point2f(rand(r), rand(r)) for _ in 1:n])
path(n, j) = (r = Xoshiro(j); Point3f.(fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n)))))
cloud3(n, j) = (r = Xoshiro(j); [Point3f(rand(r), rand(r), rand(r)) for _ in 1:n])

function shown(fig)
    Makie.update_state_before_display!(fig)
    description, target = Description(), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
    return target, () -> (bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2))
end
function measure(name, step!, target, show!)
    i = 0
    draw!() = (step!(i += 1); show!())
    foreach(_ -> (draw!(); Desktop.pixels(target)), 1:4)
    times, start = Float64[], time()
    while length(times) < 10 || time() - start < 1 && length(times) < 60
        push!(times, @elapsed((for _ in 1:4; draw!(); end; Desktop.pixels(target))) / 4)
        time() - start > 6 && break
    end
    ink = count(!=(Desktop.pixels(target)[1]), Desktop.pixels(target))
    line = join((version, name, round.(1000 .* (mean(times), median(times)); digits = 1)..., ink), " | ")
    println(line); open(io -> println(io, line), results, "a")
    length(ARGS) > 2 && Makie.FileIO.save(joinpath(ARGS[3], replace(name, r"[^A-Za-z0-9]+" => "-") * ".png"), map(c -> Makie.RGBf(c[1] / 255, c[2] / 255, c[3] / 255), Desktop.pixels(target)))
end

wants(name) = occursin(Regex(get(ENV, "ONLY", "")), name)
# Flat plots. Each view is a square of the axis, given by its middle and its width, and moves by some pixels for each frame.
function flat(draw!, name, n, k, shape, views, moves)
    wants(name) || return
    fig = Figure(size = (1512, 860)); ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
    n = cld(n, SMALL); all = [shape(n, j) for j in 1:k]; middle = all[1][n ÷ 2]
    foreach(points -> draw!(ax, points), all)
    target, show! = shown(fig); show!()
    for (view, width) in views, pixels in moves
        w = width; at = width == 1 ? Point2f(0.5) : middle
        measure("$name, $view, $pixels px per frame", i -> (d = w * pixels * (mod(i, 40) < 20 ? mod(i, 20) : 20 - mod(i, 20)) / 2800; limits!(ax, at[1] - w / 2 + d, at[1] + w / 2 + d, at[2] - w / 2, at[2] + w / 2)), target, show!)
    end
    GC.gc()
end
# Plots in space. The camera looks at the whole plot, or from near at its middle, and turns a little for each frame.
function space(draw!, name, n, k, shape)
    wants(name) || return
    fig = Figure(size = (1512, 860)); scene = Scene(fig.scene; viewport = Rect2i(0, 0, 1512, 860), camera = cam3d!)
    n = cld(n, SMALL); all = [shape(n, j) for j in 1:k]; middle = Vec3f(all[1][n ÷ 2])
    foreach(points -> draw!(scene, points), all)
    target, show! = shown(fig); show!()
    for (view, at, distance) in (("all in view", Vec3f(0.5), 1.8f0), ("near", middle, 0.12f0), ("nearer", middle, 0.03f0), ("nearest", middle, 0.01f0))
        update_cam!(scene, at + distance * Vec3f(1, 0, 0.5), at, Vec3f(0, 0, 1)); matrix = scene.camera.projectionview[]
        share = mean([(q = matrix * Vec4f(p..., 1); q[4] > 0 && abs(q[1]) < q[4] && abs(q[2]) < q[4]) for p in all[1]])
        measure("$name, $view, $(round(100share; digits = 2)) % of the points in view", i -> update_cam!(scene, at + distance * Vec3f(cos(0.002i), sin(0.002i), 0.5), at, Vec3f(0, 0, 1)), target, show!)
    end
    GC.gc()
end

line!(ax, p) = lines!(ax, p; color = :royalblue)
dots!(ax, p) = scatter!(ax, p; color = :royalblue, markersize = 9)
segments!(ax, p) = linesegments!(ax, p; color = :royalblue)
for (k, n) in ((1, 1_000_000), (1, 10_000_000), (10, 1_000_000)), (name, draw!) in (("lines!", line!), ("linesegments!", segments!), ("scatter!", dots!))
    space(draw!, "3D $name $k x $n", n, k, path)
end
# How the time of large markers grows with the number of plots, with the same 10M markers or with few of them.
for (k, n) in ((1, 1_000_000), (2, 1_000_000), (5, 1_000_000), (10, 1_000_000), (10, 100_000), (10, 1000))
    flat(dots!, "scatter! $k x $n along a walk", n, k, walk, (("zoomed in", 0.05), ("far away", 0.0005)), (3,))
end
