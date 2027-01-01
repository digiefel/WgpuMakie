# Never merged: median ms for a frame of 3024 x 1720 pixels: julia --project=<checkout> times.jl <version> <results>
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
version, results = ARGS
fit(v) = (v .- minimum(v)) ./ (maximum(v) - minimum(v))
median(x) = sort(x)[cld(length(x), 2)]
walk(n, j) = (r = Xoshiro(j); Point2f.(fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n)))))
wave(n, j) = (r = Xoshiro(j); [Point2f(x, 0.5 + 0.3sin(20x + j) + 0.05randn(r)) for x in range(0, 1; length = n)])
cloud(n, j) = (r = Xoshiro(j); [Point2f(rand(r), rand(r)) for _ in 1:n])
path(n, j) = (r = Xoshiro(j); Point3f.(fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n)))))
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
    while length(times) < 5 || time() - start < 2 && length(times) < 40
        push!(times, @elapsed((for _ in 1:4; draw!(); end; Desktop.pixels(target))) / 4)
        time() - start > 8 && break
    end
    line = join((version, name, round(1000median(times); digits = 1)), " | ")
    println(line); open(io -> println(io, line), results, "a")
end
wants(name) = occursin(Regex(get(ENV, "ONLY", "")), name)
function flat(draw!, name, n, k, shape)
    wants(name) || return
    fig = Figure(size = (1512, 860)); ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
    all = [shape(n, j) for j in 1:k]; middle = all[1][n ÷ 2]
    foreach(points -> draw!(ax, points), all)
    target, show! = shown(fig); show!()
    for (view, w) in (("all in view", 1), ("zoomed in", 0.05))
        at = w == 1 ? Point2f(0.5) : middle
        measure("$name, $view", i -> (d = w * 3 * (mod(i, 40) < 20 ? mod(i, 20) : 20 - mod(i, 20)) / 2800; limits!(ax, at[1] - w / 2 + d, at[1] + w / 2 + d, at[2] - w / 2, at[2] + w / 2)), target, show!)
    end
    GC.gc()
end
function space(draw!, name, n, k, shape)
    wants(name) || return
    fig = Figure(size = (1512, 860)); scene = Scene(fig.scene; viewport = Rect2i(0, 0, 1512, 860), camera = cam3d!)
    foreach(j -> draw!(scene, shape(n, j)), 1:k)
    target, show! = shown(fig); show!(); at = Vec3f(0.5)
    measure("$name, all in view", i -> update_cam!(scene, at + 1.8f0 * Vec3f(cos(0.002i), sin(0.002i), 0.5), at, Vec3f(0, 0, 1)), target, show!)
    GC.gc()
end
shades(p) = range(0.0f0, 1.0f0; length = length(p))
line!(ax, p) = lines!(ax, p; color = :royalblue)
many!(ax, p) = lines!(ax, p; color = shades(p))
dots!(ax, p) = scatter!(ax, p; color = :royalblue, markersize = 9)
for (k, n) in ((1, 1000), (1, 1_000_000), (1, 10_000_000), (10, 1_000_000)), (name, shape) in (("noisy sine", wave), ("random walk", walk))
    flat(line!, "line $k x $n $name", n, k, shape)
    flat(many!, "colored line $k x $n $name", n, k, shape)
    name == "random walk" && space(line!, "3D line $k x $n $name", n, k, path)
    flat(dots!, "scatter $k x $n $(name == "random walk" ? name : "random places")", n, k, name == "random walk" ? walk : cloud)
end
flat(line!, "line 100 x 50000 noisy sine", 50_000, 100, wave)
