# The time of one frame at 3024 x 1720 pixels, without the copy back from the graphics card: 60 frames in a row.
ENV["PLOTS"] = "1"; const NAME = ARGS[1]
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
walk(n, j) = (r = Xoshiro(j); p = cumsum(randn(r, Vec3f, n)); Point3f.(p ./ (2 * maximum(maximum.(p)))))
cloud(n, j) = (r = Xoshiro(j); [Point3f(randn(r, Vec3f) ./ 3) for _ in 1:n])
figures = ["empty frame, one line of 2 points" => ax -> lines!(ax, [Point3f(-1), Point3f(1)]; linewidth = 1.5),
    "lines! in 3D, 1000 points" => ax -> lines!(ax, walk(1000, 1); linewidth = 1.5),
    "scatter! in 3D, 1000 markers" => ax -> scatter!(ax, cloud(1000, 1); markersize = 9),
    "scatter! in 3D, 100000 markers" => ax -> scatter!(ax, cloud(100_000, 1); markersize = 6, color = rand(Xoshiro(1), 100_000)),
    "lines! in 3D, 100000 points" => ax -> lines!(ax, cloud(100_000, 1); linewidth = 1, color = rand(Xoshiro(1), 100_000))]
for (name, add!) in figures
    fig = Figure(size = (1512, 860)); ax = LScene(fig[1, 1]; show_axis = false); add!(ax)
    cam3d!(ax.scene; eyeposition = Vec3f(2, 2, 1.5), lookat = Vec3f(0), upvector = Vec3f(0, 0, 1), center = false)
    d = NAME == "MSAA" ? Description() : Description(; smoothing = Symbol(lowercase(first(split(NAME, "-")))))
    target = Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
    bytes = copy(describe!(d, fig)); Desktop.tell!(drawing, bytes, d.new_arrays)
    frames(n) = (foreach(_ -> Desktop.draw!(drawing, target, 2), 1:n); Desktop.pixels(target))
    frames(5); times = [(@elapsed(frames(61)) - @elapsed(frames(1))) / 60 * 1000 for _ in 1:7]
    println("COST | ", NAME, " | ", name, " | ", round(sort(times)[4]; digits = 2), " | ", round(minimum(times); digits = 2)); flush(stdout)
end
