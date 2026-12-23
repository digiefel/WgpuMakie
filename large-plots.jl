# Time a turning or panning figure with one of the two viewers, without a window:
#
#     WGPUMAKIE_FEWEST_PIECES=<limit> julia --project=<environment with WgpuMakie> large-plots.jl <rust or julia> [<part of a figure's name>]
#
# A limit of 4000000000 draws every plot whole, and 1000 draws every plot in parts. Each line gives the median time of a picture of 3000 x 1726
# pixels in milliseconds, without the time that a picture with one marker takes, which is mostly for reading the pixels back.
using WgpuMakie, WgpuMakie.Makie, Statistics

const VIEWER = Symbol(ARGS[1])
const ONLY = get(ARGS, 2, "")
WgpuMakie.activate!()

# A function that draws `fig` in the viewer and reads the picture back.
function drawer(::Val{:rust}, fig)
    screen = display(WgpuMakie.Screen(; visible = false, px_per_unit = 2), fig.scene; figure = fig)
    return () -> Makie.colorbuffer(screen), () -> close(screen)
end
const DEVICE = Ref{Any}(nothing)
function drawer(::Val{:julia}, fig)
    Desktop, ViewerCore = WgpuMakie.Desktop, WgpuMakie.ViewerCore
    DEVICE[] === nothing && (DEVICE[] = Desktop.device())
    device = DEVICE[]
    description, core, pixels = WgpuMakie.Description(), ViewerCore.Viewer(), 2 .* size(fig.scene)
    host = Desktop.Host(device, Desktop.Picture(device, pixels...))
    draw!() = begin
        bytes = copy(WgpuMakie.describe!(description, fig))
        Desktop.run!(host, ViewerCore.read!(core, bytes), description.new_arrays)
        Desktop.run!(host, ViewerCore.draw!(core, pixels..., 2.0f0))
        Desktop.pixels(host.screen)
    end
    return draw!, () -> nothing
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
balls(count) = () -> space(ax -> ((p, s) = attractor(count); meshscatter!(ax, p; color = s, markersize = 0.01, marker = Makie.uv_normal_mesh(Tessellation(Sphere(Point3f(0), 1.0f0), 8)))))

figures = Any["one marker" => in_space(100)]
for (label, count) in ("125,000" => 125_000, "250,000" => 250_000, "500,000" => 500_000, "1M" => 1_000_000, "3M" => 3_000_000)
    push!(figures, "$label markers in space" => in_space(count), "$label markers in a plane" => in_plane(count), "$label points, line in a plane" => line(count))
    count <= 1_000_000 && push!(figures, "$label points, lines in space" => () -> lines_in_space(count), "$label markers on a sphere" => on_sphere(count))
end
for (label, count) in ("5,000" => 5_000, "20,000" => 20_000, "50,000" => 50_000)
    push!(figures, "$label points, line in a plane" => line(count))
end
push!(figures, "100,000 balls" => balls(100_000), "1M see-through markers" => in_space(1_000_000; alpha = 0.2, transparency = true))

# With the environment variable `PICTURES`, a folder, the last picture of each figure goes there.
upright(picture::AbstractMatrix{<:Makie.Colorant}) = picture
upright(picture) = permutedims([Makie.RGBf((c[1:3] ./ 255)...) for c in picture])

function time_figure(name, make; frames = 24)
    fig, move! = make()
    draw!, close! = drawer(Val(VIEWER), fig)
    ms = map(1:frames) do k
        move!(k)
        1000 * @elapsed draw!()
    end
    haskey(ENV, "PICTURES") && save(joinpath(ENV["PICTURES"], "$VIEWER-$(replace(name, ' ' => '_', ',' => "")).png"), upright(draw!()))
    close!()
    return median(ms[(frames ÷ 3):end])
end
base = time_figure(figures[1]...)
println("viewer $VIEWER, limit ", get(ENV, "WGPUMAKIE_FEWEST_PIECES", "its own"), ", reading a picture takes ", round(base; digits = 1), " ms")
for (name, make) in figures[2:end]
    occursin(ONLY, name) || continue
    println(rpad(name, 34), round(time_figure(name, make) - base; digits = 1))
    flush(stdout)
end
