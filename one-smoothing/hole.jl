ENV["FIGS_ONLY"]="1"; include(joinpath(@__DIR__, "thin.jl"))
# one joint at a known place of a figure without an axis, at many places inside a pixel
using Printf
function joint(x, y, a, b, W)
    s = Scene(size = S, camera = campixel!); lines!(s, [Point2f(x + 60cos(a), y + 60sin(a)), Point2f(x, y), Point2f(x + 60cos(b), y + 60sin(b))]; color = :black, linewidth = W); s
end
function im(s)
    Makie.update_state_before_display!(s); d, t = Description(), Desktop.Picture(DEVICE, S...); g = Desktop.Figure(DEVICE, t)
    for _ in 1:2; Desktop.tell!(g, copy(describe!(d, s)), d.new_arrays); Desktop.draw!(g, t, 1); end
    Float32[c[1] for c in Desktop.pixels(t)]   # red, 0 to 255
end
r = Xoshiro(1); holes = 0; total = 0
for k in 1:150
    x, y, a, da = 200 + rand(r), 150 + rand(r), 2pi * rand(r), 0.1 + 1.8 * rand(r)
    p = im(joint(x, y, a, a + da, 8)); global total += 1
    # the joint's own pixels, within 2 of it, have to be black
    bad = [(i, j, p[i, j]) for i in 197:205, j in 147:156 if hypot(i - 0.5 - x, (size(p, 2) == 300 ? 300 - j + 0.5 : j - 0.5) - y) < 2.5 && p[i, j] > 20]
    isempty(bad) || (global holes += 1; holes < 8 && println((x, y, a, da), " ", [(i - 0.5 - x, 300 - j + 0.5 - y, v) for (i, j, v) in bad]))
end
println(holes, " of ", total)
