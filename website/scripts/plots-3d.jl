# Six plots in three dimensions.
# julia --project=website/scripts website/scripts/plots-3d.jl
include("page.jl")
import WgpuMakie.Makie.GeometryBasics as GB

# The corners of the triangles of a binary STL file.
triangles(path) = open(path) do io
    skip(io, 80)
    [(j == 1 && skip(io, 12); p = read!(io, Vector{Float32}(undef, 3)); j == 3 && skip(io, 2); Point3f(p)) for j in 1:3, _ in 1:read(io, UInt32)] |> vec
end

# The colors of the volume begin with the one of the page.
const GLOW = [RGBAf(GROUND, 1); [RGBAf(max(c.r, GROUND.r), max(c.g, GROUND.g), max(c.b, GROUND.b), 1) for c in to_colormap(:magma)]]

# One drag turns all of them.
function plots(size, columns)
    fig = Figure(; size, figure_padding = 0)
    places = [fig[(k - 1) ÷ columns + 1, (k - 1) % columns + 1] for k in 1:6]
    function new(k)
        block = LScene(places[k]; show_axis = false, scenekw = (; camera = scene -> cam3d!(scene; center = false), clear = false))
        update_cam!(block.scene, 3.9 .* Vec3d(cos(0.5) * cos(0.7), cos(0.5) * sin(0.7), sin(0.5)), Vec3d(0), Vec3d(0, 0, 1))
        return block
    end
    r = range(-1, 1; length = 90)
    surface!(new(1), r, r, [0.9 * sinc(3.2 * hypot(x, y)) - 0.15 for x in r, y in r]; colormap = :viridis)
    ps = triangles(Makie.assetpath("brain.stl")); lo, hi = reduce((a, b) -> min.(a, b), ps), reduce((a, b) -> max.(a, b), ps)
    ## The file repeats each corner for all of its triangles. Keep it once.
    corners = unique(ps); at = Dict(c => k for (k, c) in enumerate(corners))
    m = GB.normal_mesh([Point3f((p .- (lo .+ hi) ./ 2) ./ maximum(hi .- lo) .* 2) for p in corners], [GB.GLTriangleFace(at[ps[k]], at[ps[k+1]], at[ps[k+2]]) for k in 1:3:length(ps)])
    mesh!(new(2), m; color = [p[3] for p in GB.coordinates(m)], colormap = :lipari)
    g = range(-1, 1; length = 48)
    ## The values change slowly, so 64 steps along each ray look like Makie's 200, and a phone draws them in a third of the time.
    volume!(new(3), -1 .. 1, -1 .. 1, -1 .. 1, [exp(-9 * (hypot(x, y) - 0.62)^2 - 9z^2) * (1.2 + sin(5 * atan(y, x))) for x in g, y in g, z in g]; algorithm = :mip, samples = 64, colormap = GLOW, transparency = false)
    ## The Lorenz attractor. A point where the line has hardly turned adds work and nothing to see, so it is left out.
    place(p) = Point3f(p[1] / 27, p[2] / 27, (p[3] - 25) / 27)
    p, path, way = Point3f(1, 1, 1), [place(Point3f(1, 1, 1))], Vec3f(0)
    for _ in 1:12000
        q = p + 0.006f0 * Point3f(10 * (p[2] - p[1]), p[1] * (28 - p[3]) - p[2], p[1] * p[2] - 8p[3] / 3)
        now = normalize(Vec3f(q - p))
        dot(way, now) < cos(0.07) && (push!(path, place(p)); way = now)
        p = q
    end
    lines!(new(4), path; color = 1:length(path), colormap = :managua, linewidth = 1.2)
    k = 0:239; h = @. 1 - 2 * (k + 0.5) / 240; a = @. k * 2.399963
    d = [Point3f(sqrt(1 - z^2) * cos(t), sqrt(1 - z^2) * sin(t), z) for (z, t) in zip(h, a)]
    ## The spheres are small, so a coarser one than Makie's looks the same.
    meshscatter!(new(5), d; marker = GB.normal_mesh(GB.Tessellation(Sphere(Point3f(0), 1f0), 14)), color = h, colormap = :hawaii, markersize = [0.045 + 0.035 * sin(3t) for t in a])
    v = [x^2 + y^2 + z^2 < 1.02 && !(x > 0 && y > 0 && z > 0) ? Float32(sqrt(x^2 + y^2 + z^2)) : NaN32 for x in range(-1, 1; length = 17), y in range(-1, 1; length = 17), z in range(-1, 1; length = 17)]
    voxels!(new(6), -1 .. 1, -1 .. 1, -1 .. 1, v; colormap = :batlow, gap = 0.12)
    colgap!(fig.layout, 0); rowgap!(fig.layout, 0)
    return fig
end

save_page("3d-plots/plots-desktop", plots((1440, 800), 3))
save_page("3d-plots/plots-phone", plots((390, 585), 2))
