# Time a turning or panning figure with one of the two viewers, without a window:
#
#     WGPUMAKIE_FEWEST_PIECES=<limit> julia --project=<environment with WgpuMakie> large-plots.jl <rust or julia> [<regular expression for the names of figures>]
#
# A limit of 4000000000 draws every plot whole, and 1000 draws every plot in parts. Each line gives the median time of a picture of 3000 x 1726
# pixels in milliseconds, and in brackets the times below and above which a quarter of the pictures lie. Reading a picture back can take longer than
# drawing it, and changes with the load of the computer. So each time is a difference: right before each picture, the script times one with a single marker.
using WgpuMakie, WgpuMakie.Makie, Statistics

const VIEWER = Symbol(ARGS[1])
const LIMIT = parse(Int, get(ENV, "WGPUMAKIE_FEWEST_PIECES", "0"))
const ONLY = get(ARGS, 2, "")
WgpuMakie.activate!()

# Three functions: draw `fig` in the viewer and wait for it, give its picture, and close it. The Rust viewer can only give the whole picture, and the
# Julia viewer gives a picture of one pixel after it.
function drawer(::Val{:rust}, fig)
    screen = display(WgpuMakie.Screen(; visible = false, px_per_unit = 2), fig.scene; figure = fig)
    return () -> Makie.colorbuffer(screen), () -> Makie.colorbuffer(screen), () -> close(screen)
end
function drawer(::Val{:julia}, fig)
    Desktop = WgpuMakie.Desktop
    device, pixels = Desktop.device(), 2 .* size(fig.scene)
    picture, corner = Desktop.Picture(device, pixels...), Desktop.Picture(device, 1, 1)
    description, drawing = WgpuMakie.Description(), Desktop.Figure(device, picture)
    batch = description.batch
    LIMIT > 0 && Desktop.set_fewest_pieces!(drawing, LIMIT)
    draw!() = begin
        WgpuMakie.describe!(description, fig.scene)
        isempty(batch) || Desktop.tell!(drawing, batch.bytes, description.new_arrays; last = batch.used)
        empty!(description.new_arrays)
        Desktop.draw!(drawing, picture, 2)
        ## The graphics card works through its orders one after another, so this small picture arrives after the large one is drawn.
        Desktop.pixels(corner)
    end
    return draw!, () -> Desktop.pixels(picture), () -> nothing
end

# 100 trajectories on the Aizawa attractor, as in the figure of 22 December.
function attractor(count; a = 0.95, d = 3.5)
    points, speeds = Point3f[], Float32[]
    for k in 0:99
        x, y, z = 0.3cos(2.4k), 0.3sin(2.4k), -0.2 + 1.6 * mod(k * 0.618034, 1)
        for i in -2000:(count ÷ 100 - 1)
            dx, dy = (z - 0.7) * x - d * y, d * x + (z - 0.7) * y
            dz = 0.6 + a * z - z^3 / 3 - (x^2 + y^2) * (1 + 0.25z) + 0.1z * x^3
            x, y, z = x + 0.01dx, y + 0.01dy, z + 0.01dz
            i < 0 || (push!(points, Point3f(x, y, z)); push!(speeds, sqrt(dx^2 + dy^2 + dz^2)))
        end
    end
    return points, speeds
end
function space(draw!)
    fig = Figure(size = (1500, 863))
    ax = LScene(fig[1, 1]; show_axis = false)
    draw!(ax)
    Makie.update_cam!(ax.scene, Vec3d(4, 0, 1.2), Vec3d(0, 0, 0.6), Vec3d(0, 0, 1))
    return fig, k -> Makie.rotate_cam!(ax.scene, 0.0, 0.02, 0.0)
end
function plane(draw!, size)
    fig = Figure(size = (1500, 863))
    ax = Axis(fig[1, 1])
    draw!(ax)
    return fig, k -> limits!(ax, (size[1] .* (1 + k / 100))..., size[2]...)
end
in_space(count; options...) = () -> space(ax -> ((p, s) = attractor(count); scatter!(ax, p; color = s, markersize = 2.6, options...)))
in_plane(count) = () -> plane(ax -> ((p, s) = attractor(count); scatter!(ax, [Point2f(q[1], q[3]) for q in p]; color = s, markersize = 5)), ((-2, 2), (-1, 2.5)))
line(count) = () -> plane(ax -> lines!(ax, 1:count, sin.((1:count) .^ 1.5); linewidth = 1.5), ((0, count), (-1.2, 1.2)))
function lines_in_space(count)
    points, speeds = attractor(count)
    gap(values, nothing_there) = reduce(vcat, [[part; [nothing_there]] for part in Iterators.partition(values, count ÷ 100)])
    return space(ax -> lines!(ax, gap(points, Point3f(NaN)); color = gap(speeds, NaN32), linewidth = 1.5))
end
on_sphere(count) = () -> space(ax -> scatter!(ax, [Point3f(sin(2.4k) * sqrt(1 - z^2), cos(2.4k) * sqrt(1 - z^2), z) for (k, z) in enumerate(range(-1, 1; length = count))]; color = 1:count, markersize = 9))
balls(count) = () -> space(ax -> ((p, s) = attractor(count); meshscatter!(ax, p; color = s, markersize = 0.01, marker = Makie.uv_normal_mesh(Makie.Tessellation(Sphere(Point3f(0), 1.0f0), 8)))))

figures = Any["one marker" => in_space(100)]
for (label, count) in ("125,000" => 125_000, "250,000" => 250_000, "500,000" => 500_000, "1M" => 1_000_000, "3M" => 3_000_000)
    push!(figures, "$label markers in space" => in_space(count), "$label markers in a plane" => in_plane(count), "$label points, line in a plane" => line(count))
    count <= 1_000_000 && push!(figures, "$label points, lines in space" => () -> lines_in_space(count), "$label markers on a sphere" => on_sphere(count))
end
push!(figures, "3M points, lines in space" => () -> lines_in_space(3_000_000))
for (label, count) in ("25,000" => 25_000, "50,000" => 50_000, "200,000" => 200_000)
    push!(figures, "$label balls" => balls(count))
end
for (label, count) in ("5,000" => 5_000, "20,000" => 20_000, "50,000" => 50_000)
    push!(figures, "$label points, line in a plane" => line(count))
end
push!(figures, "100,000 balls" => balls(100_000), "1M see-through markers" => in_space(1_000_000; alpha = 0.2, transparency = true))

# With the environment variable `PICTURES`, a folder, the last picture of each figure goes there.
upright(picture::AbstractMatrix{<:Makie.Colorant}) = picture
upright(picture) = permutedims([Makie.RGBf((c[1:3] ./ 255)...) for c in picture])

milliseconds(draw!) = 1000 * @elapsed draw!()
one_marker, move_one! = in_space(100)()
draw_one!, _, _ = drawer(Val(VIEWER), one_marker)
function time_figure(name, make; frames = 30)
    fig, move! = make()
    draw!, picture, close! = drawer(Val(VIEWER), fig)
    differences = map(1:frames) do k
        move_one!(k)
        base = milliseconds(draw_one!)
        move!(k)
        milliseconds(draw!) - base
    end
    haskey(ENV, "PICTURES") && save(joinpath(ENV["PICTURES"], "$VIEWER-$(replace(name, ' ' => '_', ',' => "")).png"), upright(picture()))
    close!()
    ## The first pictures also compile shaders and copy the arrays to the graphics card.
    return round.(quantile(differences[11:end], (0.5, 0.25, 0.75)); digits = 1)
end
foreach(k -> (move_one!(k); draw_one!()), 1:10)
println("viewer $VIEWER, limit ", get(ENV, "WGPUMAKIE_FEWEST_PIECES", "its own"), ", one marker takes ",
    round(median(milliseconds(draw_one!) for _ in 1:10); digits = 1), " ms")
for (name, make) in figures
    name != "one marker" && !occursin(Regex(ONLY), name) && continue
    middle, low, high = time_figure(name, make)
    println(rpad(name, 34), lpad(middle, 8), "  (", low, " to ", high, ")")
    flush(stdout)
end
