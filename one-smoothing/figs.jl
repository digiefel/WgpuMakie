# Draws realistic figures with one version of WgpuMakie: julia --project=<checkout> figs.jl <name> <exact 0/1> [msaa]
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
@isdefined(DEVICE) || (const DEVICE = Desktop.device()); const S = (360, 260); const V = ARGS[1]
wave(r, n) = cumsum(randn(r, n)) ./ sqrt(n)
function diode(fig)   # a hysteresis: the sweep up and the sweep down nearly touch
    ax = Axis(fig[1, 1]); v = range(-1, 1, 400)
    for (k, c) in zip(0:4, Makie.wong_colors()); lines!(ax, v, tanh.(4v .- 0.05) .+ 0.25k; color = c); lines!(ax, v, tanh.(4v .+ 0.05) .+ 0.25k; color = c); end
end
function fan(fig)     # output curves of a transistor that leave one point
    ax = Axis(fig[1, 1]); v = range(0, 3, 300)
    for g in range(0.1, 2, 24); lines!(ax, v, g^2 .* tanh.(v ./ g) .* (1 .+ 0.05v); color = g, colorrange = (0.1, 2), colormap = :viridis); end
end
function signal(fig)  # many samples per pixel
    ax = Axis(fig[1, 1]); r = Xoshiro(2); t = range(0, 1, 20_000)
    lines!(ax, t, sin.(20t) .+ 0.15 .* randn(r, length(t)) .* (t .> 0.5) .+ 0.02 .* randn(r, length(t)); color = :black, linewidth = 1)
    lines!(ax, t, sin.(20t); color = :red, linewidth = 1)
end
function shallow(fig) # slowly drifting measurements
    ax = Axis(fig[1, 1]); t = range(0, 1, 200)
    for k in 1:12; lines!(ax, t, k .+ 0.35t .* sin(k) .+ 0.02 .* sin.(9t); color = :black, linewidth = 1); end
end
function trajectory(fig) # Lorenz, colored by time
    ax = LScene(fig[1, 1]); p = [Point3f(1, 1, 20)]
    for _ in 1:1500; x, y, z = p[end]; push!(p, p[end] + 0.006f0 * Point3f(10(y - x), x * (28 - z) - y, x * y - 8z / 3)); end
    lines!(ax, p; color = 1:length(p), colormap = [:black, :orangered, :gold, :deepskyblue])
end
function wires(fig)   # a near black grid in front of a colored surface's grid
    ax = LScene(fig[1, 1]); x = range(-2, 2, 30)
    wireframe!(ax, x, x, [sin(a) * cos(b) for a in x, b in x]; color = :orangered); wireframe!(ax, x, x, [1.2 + sin(a + 1) * cos(b) for a in x, b in x]; color = :black)
end
function cloud(fig)   # clusters in 3D
    ax = LScene(fig[1, 1]); r = Xoshiro(3); n = 3000
    k = rand(r, 1:4, n); m = [Point3f(0, 0, 0), Point3f(1.5, 0, 1), Point3f(0, 1.5, 1), Point3f(1, 1, 0)]
    scatter!(ax, [m[i] + 0.45f0 * randn(r, Point3f) for i in k]; color = Makie.wong_colors()[k], markersize = 9)
end
function groups(fig)  # a colored scatter plot with small markers
    ax = Axis(fig[1, 1]); r = Xoshiro(4); n = 4000; k = rand(r, 1:3, n)
    scatter!(ax, [Point2f((0.3, 0.55, 0.72)[i] + 0.07randn(r), (0.35, 0.65, 0.3)[i] + 0.08randn(r)) for i in k]; color = Makie.wong_colors()[k], markersize = 4)
end
function measured(fig) # measured points with a stroke on a fitted line
    ax = Axis(fig[1, 1]); r = Xoshiro(5); x = range(0, 1, 120); lines!(ax, x, x .^ 2; color = :red, linewidth = 2)
    scatter!(ax, x, x .^ 2 .+ 0.02 .* randn(r, 120); color = :royalblue, strokewidth = 0.7, strokecolor = :white, markersize = 8)
end
const FIGS = (; diode, fan, signal, shallow, trajectory, wires, cloud, groups, measured)
function img(make, px; kw...)
    fig = Figure(size = S, figure_padding = 8); make(fig); Makie.update_state_before_display!(fig)
    w = round.(Int, px .* S); d, t = Description(; kw...), Desktop.Picture(DEVICE, w...); g = Desktop.Figure(DEVICE, t)
    for _ in 1:2; Desktop.tell!(g, copy(describe!(d, fig)), d.new_arrays); Desktop.draw!(g, t, px); end
    p = Desktop.pixels(t); UInt8[p[i, j][c] for c in 1:3, i in axes(p, 1), j in axes(p, 2)]
end
haskey(ENV, "FIGS_ONLY") || for (name, make) in pairs(FIGS), px in (1, 2)
    if ARGS[2] == "1"
        K = 6; p = img(make, K * px; gbaa = false, fxaa = false)
        q = reshape(Float32.(p), 3, K, K * 0 + size(p, 2) ÷ K, K, size(p, 3) ÷ K); m = dropdims(sum(q; dims = (2, 4)); dims = (2, 4)) ./ K^2
        write("/tmp/e/f/$name.$px.exact", round.(UInt8, m))
    end
    length(ARGS) > 2 || write("/tmp/e/f/$name.$px.$V", img(make, px))
    length(ARGS) > 2 && write("/tmp/e/f/$name.$px.$V", img(make, px; msaa = true))
end
