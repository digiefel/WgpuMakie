# Draws realistic figures with one version of WgpuMakie: julia --project=<checkout> figs.jl <name> <exact 0/1> [msaa]
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
@isdefined(DEVICE) || (const DEVICE = Desktop.device()); const S = (400, 300); const V = ARGS[1]

# Ordinary figures with thin lines and small markers. W is the line width, and markers are 3 W + 1 wide.
iv(fig, W) = (ax = Axis(fig[1, 1]); v = range(0, 3, 300); for g in range(0.2, 2, 10); lines!(ax, v, g^2 .* tanh.(v ./ g) .* (1 .+ 0.05v); color = g, colorrange = (0.1, 2.2), colormap = :viridis, linewidth = W); end)
function sweeps(fig, W) # resistance against field at several temperatures: oscillations on a slope, up and down
    ax = Axis(fig[1, 1]); b = range(0, 1, 1500)
    for (k, c) in zip(0:5, Makie.wong_colors()); lines!(ax, b, 0.5k .+ 0.9b .+ exp(-0.3k) .* b .^ 2 .* sin.(12 ./ (b .+ 0.12)); color = c, linewidth = W); end
end
function noisy(fig, W)
    ax = Axis(fig[1, 1]); r = Xoshiro(2); t = range(0, 1, 1200)
    lines!(ax, t, sin.(9t) .+ 0.06 .* randn(r, 1200); color = :steelblue, linewidth = W); lines!(ax, t, sin.(9t) .+ 0.5; color = :black, linewidth = W)
end
function orbit(fig, W)
    ax = LScene(fig[1, 1]); p = [Point3f(1, 1, 20)]
    for _ in 1:3000; x, y, z = p[end]; push!(p, p[end] + 0.006f0 * Point3f(10(y - x), x * (28 - z) - y, x * y - 8z / 3)); end
    lines!(ax, p; color = 1:length(p), colormap = :viridis, linewidth = W)
end
grid(fig, W) = (ax = LScene(fig[1, 1]); x = range(-2, 2, 25); wireframe!(ax, x, x, [sin(1.5a) * cos(1.5b) for a in x, b in x]; color = :black, linewidth = W))
function points2(fig, W)
    ax = Axis(fig[1, 1]); r = Xoshiro(4); n = 1500; k = rand(r, 1:3, n)
    scatter!(ax, [Point2f((0.3, 0.55, 0.72)[i] + 0.07randn(r), (0.35, 0.65, 0.3)[i] + 0.08randn(r)) for i in k]; color = Makie.wong_colors()[k], markersize = 3W + 1)
end
const FIGS = (; iv, sweeps, noisy, orbit, grid, points2)
function img(make, px; kw...)
    fig = Figure(size = S, figure_padding = 8); make(fig); Makie.update_state_before_display!(fig)
    w = round.(Int, px .* S); d, t = Description(; kw...), Desktop.Picture(DEVICE, w...); g = Desktop.Figure(DEVICE, t)
    for _ in 1:2; Desktop.tell!(g, copy(describe!(d, fig)), d.new_arrays); Desktop.draw!(g, t, px); end
    p = Desktop.pixels(t); UInt8[p[i, j][c] for c in 1:3, i in axes(p, 1), j in axes(p, 2)]
end

haskey(ENV, "FIGS_ONLY") || for (name, make) in pairs(FIGS), W in (0.5, 1), px in (1, 2)
    m = fig -> make(fig, W); file = "/tmp/e/g/$name.$W.$px"
    if ARGS[2] == "1"
        K = 6; p = img(m, K * px; gbaa = false, fxaa = false)
        q = reshape(Float32.(p), 3, K, size(p, 2) ÷ K, K, size(p, 3) ÷ K); write("$file.exact", round.(UInt8, dropdims(sum(q; dims = (2, 4)); dims = (2, 4)) ./ K^2))
    end
    write("$file.$V", length(ARGS) > 2 ? img(m, px; msaa = true) : img(m, px))
end
