# Draw plots with one version of WgpuMakie and save the pixels: julia --project=<checkout> draw.jl <version> <folder> [whole]
using WgpuMakie, Random, Serialization; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
version, folder = ARGS; whole = length(ARGS) > 2
N = parse(Int, get(ENV, "N", "1200000")); only = Regex(get(ENV, "ONLY", ""))
fit(v) = (v .- minimum(v)) ./ (maximum(v) - minimum(v))
walk(n, j) = (r = Xoshiro(j); Point2f.(fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n)))))
wave(n, j) = (r = Xoshiro(j); [Point2f(x, 0.5 + 0.3sin(20x + j) + 0.05randn(r)) for x in range(0, 1; length = n)])
cluster(n, j) = (r = Xoshiro(j); [Point2f(0.5 + 0.1randn(r), 0.5 + 0.1randn(r)) for _ in 1:n])
path(n, j) = (r = Xoshiro(j); Point3f.(fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n))), fit(cumsum(randn(r, n)))))
shades(p) = range(0.0f0, 1.0f0; length = length(p))
mark(ax, p) = scatter!(ax, p; color = :royalblue, markersize = 9)
stars(ax, p) = scatter!(ax, p; color = :royalblue, markersize = 15, marker = :star5)
small(ax, p) = scatter!(ax, p; color = :royalblue, markersize = 3)
line(ax, p) = lines!(ax, p; color = :royalblue)
many(ax, p) = lines!(ax, p; color = shades(p))
helix(n, j) = [Point3f(cos(t), sin(t), t / 1000) for t in range(0, 2000; length = n)]
noisy3(n, j) = (r = Xoshiro(j); [Point3f(x, 0.5 + 0.3sin(20x) + 0.05randn(r), 0.5 + 0.3cos(13x) + 0.05randn(r)) for x in range(0, 1; length = n)])
cases = Any[("$d 3D $s px$px", shape, draw!, px, zoom) for (s, shape) in (("path", path), ("helix", helix), ("noisy", noisy3)), (d, draw!) in (("line", line), ("line colors", many)), px in (1, 2), zoom in (1.0,)][:]
for (name, shape, draw!, px, w) in cases
    occursin(only, name) || continue
    fig = Figure(size = (600, 400)); ax = LScene(fig[1, 1]; show_axis = false); draw!(ax, shape(N, 1))
    Makie.update_state_before_display!(fig)
    description, target = Description(), Desktop.Picture(DEVICE, 600px, 400px); drawing = Desktop.Figure(DEVICE, target)
    whole && Desktop.set_fewest_pieces!(drawing, 2_000_000_000)
    for _ in 1:2
        bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, px)
    end
    serialize(joinpath(folder, "$version | $name"), copy(Desktop.pixels(target)))
end
