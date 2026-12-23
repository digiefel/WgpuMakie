# Time plots of 10 million markers without a window: julia --project=. near-mac.jl <viewer>
# <viewer> is a folder in `viewers`: now (WgpuMakie's main branch), two or three (rounds of drawing the missing markers).
# Each time is that of a picture in ms while the figure zooms or turns, less that of a picture with ten markers.
using WgpuMakie, WgpuMakie.Makie, Statistics
using WgpuMakie: Description, describe!, Desktop
include(joinpath("viewers", ARGS[1], "ViewerCore.jl"))
const DEVICE = Desktop.device()
include("test/open_viewer.jl")
const COUNT = parse(Int, get(ARGS, 2, "10000000"))
const CORNER = Desktop.Picture(DEVICE, 1, 1)
wave(n) = Point2f[(x, sin(40x) + 0.2f0 * sinpi(2 * mod(i * 0.6180339887, 1))) for (i, x) in enumerate(range(0f0, 1f0; length = n))]
even(n) = Point2f[(mod(i * 0.7548776662466927, 1), 2.6 * mod(i * 0.5698402909980532, 1) - 1.3) for i in 1:n]
cloud(n) = Point3f[(z = 2f0 * i / n - 1; Point3f(sincos(2.4 * i)..., z) .* (0.7f0 + 0.3f0 * sinpi(2 * mod(i * 0.7548776662, 1)))) for i in 1:n]
ball(n) = Point3f[(z = 2.0 * i / n - 1; Point3f((sqrt(1 - z^2) .* sincos(2.399963229728653 * i))..., z)) for i in 1:n]
function plane(points; options...)
    fig = Figure(size = (3000, 1726)); ax = Axis(fig[1, 1]; limits = (0, 1, -1.5, 1.5))
    scatter!(ax, points; options...)
    return fig, k -> limits!(ax, 0.001k, 1 - 0.003k, -1.5, 1.5)
end
function space(points; options...)
    fig = Figure(size = (3000, 1726)); ax = LScene(fig[1, 1]; show_axis = false)
    scatter!(ax, points; options...)
    return fig, k -> Makie.rotate_cam!(ax.scene, 0.0, 0.02, 0.0)
end
function send!(v, fig)
    Desktop.run!(v.figure, v.picture, ViewerCore.read!(v.core, copy(describe!(v.description, fig))).words, v.description.new_arrays)
    Desktop.pixels(CORNER)
end
function picture_time(v, fig)
    send!(v, fig)
    return 1000 * @elapsed begin
        Desktop.run!(v.figure, v.picture, ViewerCore.draw!(v.core, v.picture.width, v.picture.height, 1.0f0).words)
        Desktop.pixels(CORNER)
    end
end
const BASE, base_move = plane(wave(10); markersize = 4)
const BASE_VIEWER = OpenViewer(BASE, 0)
foreach(k -> (base_move(k); picture_time(BASE_VIEWER, BASE)), 1:10)
for (name, make) in (
        "in a plane, sorted by x, size 16" => () -> plane(wave(COUNT); markersize = 16),
        "the same with smooth colors" => () -> plane(wave(COUNT); markersize = 16, color = 1:COUNT),
        "the same in red and blue" => () -> plane(wave(COUNT); markersize = 16, color = repeat(Float32[0, 1], COUNT ÷ 2), colormap = [:red, :blue]),
        "in a plane, sorted by x, size 9" => () -> plane(wave(COUNT); markersize = 9),
        "in a plane, in no order, size 16" => () -> plane(even(COUNT); markersize = 16),
        "in space, loose, size 12" => () -> space(cloud(COUNT); markersize = 12),
        "on a sphere, size 12" => () -> space(ball(COUNT); markersize = 12),
    )
    fig, move! = make()
    v = OpenViewer(fig, 0)
    first_time = picture_time(v, fig)
    foreach(_ -> draw!(v, fig), 1:3)
    rest = count_drawn(v)[1]
    still = median(picture_time(v, fig) for _ in 1:8)
    base = median(picture_time(BASE_VIEWER, BASE) for _ in 1:8)
    foreach(k -> (move!(k); picture_time(v, fig)), 1:3)
    times = map(4:23) do k
        base_move(k); own = picture_time(BASE_VIEWER, BASE)
        move!(k); picture_time(v, fig) - own
    end
    println(rpad(name, 34), "first ", round(Int, first_time), "   at rest ", round(still - base; digits = 1), "   moving ", round(median(times); digits = 1), " (", round(minimum(times); digits = 1), " to ", round(maximum(times); digits = 1),
        ")   visible at rest ", rest[1], ", moving ", count_drawn(v)[1]); flush(stdout)
    close(v.figure); GC.gc()
end
