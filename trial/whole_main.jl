# Never merged: whether main draws a whole frame of a very large plot in one pass. Metal shows magenta where a frame lost its textures.
#     julia --project=<checkout> whole_main.jl <name>
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
const MSAA = (; msaa = true, fxaa = false, gbaa = false)
points3(n) = (r = Xoshiro(1); [Point3f(randn(r), randn(r), randn(r)) .* 0.3f0 for _ in 1:n])
walk3(n) = (r = Xoshiro(1); [Point3f(cos(0.02i), sin(0.02i), 2i / n - 1) .* (0.8f0 + 0.05f0 * randn(r, Float32)) for i in 1:n])
heights(k) = [Float32(0.3sin(8x) * cos(8y)) for x in range(-1, 1; length = k), y in range(-1, 1; length = k)]
function grid(k)   # 2(k - 1)² triangles
    z = heights(k); places = [Point3f(-1 + 2(i - 1) / (k - 1), -1 + 2(j - 1) / (k - 1), z[i, j]) for i in 1:k for j in 1:k]
    faces = Makie.GeometryBasics.GLTriangleFace[]
    for i in 1:(k - 1), j in 1:(k - 1); a = (i - 1) * k + j; push!(faces, (a, a + 1, a + k), (a + 1, a + k + 1, a + k)); end
    return Makie.GeometryBasics.Mesh(places, faces)
end
const K = haskey(ENV, "QUICK") ? 40 : 2240
const N = haskey(ENV, "QUICK") ? 1000 : 10_000_000
const PLOTS = (
    ("mesh! 3D, 10M triangles", ax -> mesh!(ax, grid(K); color = :orange)),
    ("mesh! 3D, 10M triangles, opacity 0.5", ax -> mesh!(ax, grid(K); color = (:orange, 0.5))),
    ("surface! 3D, 10M triangles", ax -> surface!(ax, -1 .. 1, -1 .. 1, heights(K))),
    ("scatter! 3D, 10M, color each", ax -> scatter!(ax, points3(N); color = rand(Float32, N), markersize = 9)),
    ("scatter! 3D, 10M, color each, opacity 0.3", ax -> scatter!(ax, points3(N); color = rand(Float32, N), colormap = (:viridis, 0.3), markersize = 9)),
    ("lines! 3D, 10M, color each", ax -> lines!(ax, walk3(N); color = rand(Float32, N))),
    ("lines! 3D, 10M, color each, opacity 0.3", ax -> lines!(ax, walk3(N); color = rand(Float32, N), colormap = (:viridis, 0.3))),
    ("linesegments! 3D, 10M points", ax -> linesegments!(ax, walk3(N); color = :black)),
    ("wireframe! 3D, 10M triangles", ax -> wireframe!(ax, grid(K); color = :black)),
)
for (what, plot!) in PLOTS, settings in ((;), MSAA)
    fig = Figure(size = (1512, 860)); ax = LScene(fig[1, 1]; show_axis = false)
    plot!(ax); Makie.update_state_before_display!(fig)
    description, target = Description(; settings...), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
    lost = 0; time = 0.0
    for _ in 1:4
        rotate_cam!(ax.scene, Vec3f(0, 0.01, 0)); bytes = copy(describe!(description, fig))
        time = @elapsed (Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2); Desktop.pixels(target))
        lost = max(lost, count(c -> (Int(c[1]), Int(c[2]), Int(c[3])) == (255, 0, 255), Desktop.pixels(target)))
    end
    colored = count(c -> minimum(Int.((c[1], c[2], c[3]))) < 200, Desktop.pixels(target))
    println(join((ARGS[1], what, isempty(settings) ? "default" : "msaa", "magenta pixels $lost", "colored $colored", "last frame $(round(1000time; digits = 1)) ms"), " | ")); flush(stdout); GC.gc()
end
