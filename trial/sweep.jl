# A :rect marker alone at many places: how many of its sides have a neighbouring pixel that should be more than 20 % covered but is white.
using WgpuMakie, Printf; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
const ENV2 = Dict{Int, Int}()
for s in (2, 3, 5, 9, 20), m in (:rect, :circle)
    N = 48; fig = Figure(size = (N, N), figure_padding = 0); ax = Axis(fig[1, 1]); hidedecorations!(ax); hidespines!(ax)
    p = Observable([Point2f(24)]); scatter!(ax, p; marker = m, markersize = s, color = :black); limits!(ax, 0, N, 0, N); Makie.update_state_before_display!(fig)
    d, t = Description(), Desktop.Picture(DEVICE, 2N, 2N); g = Desktop.Figure(DEVICE, t)
    inks, worst = Float64[], 0.0
    for i in 0:255
        a = Vec2f(i/256, mod(0.37 + 0.618i, 1)); p[] = [Point2f(24) + a/2]
        Desktop.tell!(g, copy(describe!(d, fig)), d.new_arrays); Desktop.draw!(g, t, 2)
        k = [1 - Int(c[1])/255 for c in Desktop.pixels(t)]; S = sum(k); push!(inks, S)
        cx, cy = sum(k[i, j]*(i - .5) for i in 1:2N, j in 1:2N)/S, sum(k[i, j]*(2N + .5 - j) for i in 1:2N, j in 1:2N)/S
        o = max(abs(cx - 48 - a[1]), abs(cy - 48 - a[2])); worst = max(worst, o); push!(inks, S)
        s >= 5 && m == :rect && o > 0.1 && (global bad = get!(() -> 0, ENV2, s) + 1; ENV2[s] = bad)
    end
    @printf("%s %-7s size %2d: ink %.1f to %.1f (%.1f %%), center off by up to %.2f px, off by more than 0.1 in %d of 256\n", ARGS[1], m, s, extrema(inks)..., 100(maximum(inks)/minimum(inks) - 1), worst, m == :rect ? get(ENV2, s, 0) : 0)
end
