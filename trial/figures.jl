# The figures to look at, each at a low and a high resolution.
using Random
s = range(0, 2pi, 200)
signal(n, j) = (r = Xoshiro(j); [Point2f(x, 0.6sin(9x + j) + 0.04randn(r)) for x in range(0, 1; length = n)])
walk(n, j) = (r = Xoshiro(j); p = cumsum(randn(r, Vec3f, n)); Point3f.(p ./ (2 * maximum(maximum.(p)))))
cloud(n, j) = (r = Xoshiro(j); [Point3f(randn(r, Vec3f) ./ 3) for _ in 1:n])
flat3(f) = (fig = Figure(size = (240, 180)); ax = Axis(fig[1, 1]); hidedecorations!(ax; grid = false); f(ax); fig)
deep(f) = (fig = Figure(size = (240, 180)); ax = LScene(fig[1, 1]; show_axis = false); f(ax);
    cam3d!(ax.scene; eyeposition = Vec3f(1.6, 1.6, 1.2), lookat = Vec3f(0), upvector = Vec3f(0, 0, 1), center = false); fig)
circle(r, c) = [Point3f(cos(t), sin(t) * cos(r + 0.01), sin(t) * sin(r + 0.01) + 0.0001t) for t in s]
FIGURES = [
    "lines! 2D, wide" => () -> flat3(ax -> for (j, c) in enumerate((:black, :tomato, :royalblue)); lines!(ax, signal(60, j) .* 1; color = c, linewidth = 3); end),
    "lines! 2D, thin" => () -> flat3(ax -> for (j, c) in enumerate((:black, :tomato, :royalblue)); lines!(ax, [Point2f(x, 0.6sin(7x + j)) for x in range(0, 1; length = 200)]; color = c, linewidth = 1); lines!(ax, [0, 1], [-0.5 + 0.1j, 0.5 - 0.3j]; color = c, linewidth = 1); end),
    "scatter! 2D" => () -> flat3(ax -> (scatter!(ax, rand(Xoshiro(1), Point2f, 60); markersize = 9); scatter!(ax, rand(Xoshiro(2), Point2f, 40); markersize = 12, marker = :star5, color = :tomato); scatter!(ax, rand(Xoshiro(3), Point2f, 60); markersize = 5, color = :black))),
    "scatter! 2D, stroke" => () -> flat3(ax -> scatter!(ax, rand(Xoshiro(1), Point2f, 50); markersize = 12, strokewidth = 1, color = :gold)),
    "lines! 3D, wide" => () -> deep(ax -> for (c, r) in ((:red, 0), (:blue, 1), (:black, 2)); lines!(ax, circle(r, c); color = c, linewidth = 4); end),
    "lines! 3D, thin" => () -> deep(ax -> for i in -1:0.2:1; lines!(ax, [Point3f(i, -1, 0), Point3f(i, 1, 0.3)]; color = :black, linewidth = 1); lines!(ax, [Point3f(-1, i, 0.1), Point3f(1, i, 0)]; color = :orange, linewidth = 1); end),
    "scatter! 3D" => () -> deep(ax -> scatter!(ax, cloud(250, 1); markersize = 9, color = rand(Xoshiro(1), 250))),
    "lines! 3D, 3000 points" => () -> deep(ax -> (lines!(ax, walk(3000, 1); color = :black, linewidth = 1.5); lines!(ax, walk(3000, 2); color = :tomato, linewidth = 1.5))),
]
