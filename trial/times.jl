# ms per frame of see-through circles at 3024 x 1720 while the figure is zoomed or turned, and of the first frame with new shaders.
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
const NAME, RUNS = ARGS[1], ARGS[2]
flat(n, j) = rand(Xoshiro(j), Point2f, n)
# crowded in the middle, as a normal distribution is
heap(n, j) = (r = Xoshiro(j); [Point2f((0.5f0 .+ 0.1f0 .* randn(r, Vec2f))...) for _ in 1:n])
cloud(n, j) = (r = Xoshiro(j); [Point3f(randn(r, Vec3f) ./ 3) for _ in 1:n])
function measure(A, side, n, k, opacity; points = A == Axis ? flat : cloud)
    fig = Figure(size = (1512, 860)); ax = A(fig[1, 1])
    colors = rand(Xoshiro(9), Float32, n)
    foreach(j -> scatter!(ax, points(n, j); markersize = side / 2, color = colors, alpha = opacity), 1:k)
    if A == Axis
        limits!(ax, 0, 1, 0, 1); step! = i -> (s = 0.0001 * (i % 100); limits!(ax, s, 0.95 + s, s, 0.95 + s))
    else
        cam3d!(ax.scene; eyeposition = Vec3f(2, 2, 1.5), lookat = Vec3f(0), upvector = Vec3f(0, 0, 1), center = false)
        step! = i -> Makie.rotate_cam!(ax.scene, 0.0, 0.01, 0.0)
    end
    Makie.update_state_before_display!(fig)
    d, target = Description(), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
    i = 0
    frames(m) = @elapsed begin
        for _ in 1:m; step!(i += 1); b = copy(describe!(d, fig)); Desktop.tell!(drawing, b, d.new_arrays); Desktop.draw!(drawing, target, 2); end
        Desktop.pixels(target)
    end
    first = frames(1) * 1000; m = clamp(round(Int, 0.3 / frames(4) * 4), 2, 40); frames(2)
    times = [(frames(m + 1) - frames(1)) / m * 1000 for _ in 1:7]
    return round.((sort(times)[4], minimum(times), first); digits = 2)
end
## The shaders of the axes and of opaque circles come first, so `first` is about what see-through ones add.
measure(Axis, 9, 10, 1, 1.0); measure(LScene, 9, 10, 1, 1.0)
for run in split(RUNS)
    dims, side, k, n, opacity = split(run, ',')
    r = try measure(dims != "3D" ? Axis : LScene, parse(Int, side), parse(Int, n), parse(Int, k), parse(Float64, opacity); points = Dict("2D" => flat, "2Dheap" => heap, "3D" => cloud)[dims]) catch e; (sprint(showerror, e)[1:min(end, 200)],) end
    println("TIME | ", join((NAME, dims, "$side px", "$k x $n", "opacity $opacity", r...), " | ")); flush(stdout); GC.gc()
end
