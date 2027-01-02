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
# A pixel whose center lies within a quarter of a pixel from the middle of a line can't be white: the line covers at least a quarter of it.
off(px, py, x, y, a) = (u = (px - x) * cos(a) + (py - y) * sin(a); v = (py - y) * cos(a) - (px - x) * sin(a); 0 < u < 50 ? abs(v) : Inf)
for W in (0.5, 1, 1.5, 3)
    r = Xoshiro(1); turns = 0; white = 0
    for k in 1:200
        x, y, a, da = 200 + rand(r), 150 + rand(r), 2pi * rand(r), 0.03 + 1.9 * rand(r)
        p = im(joint(x, y, a, a + da, W))
        n = count(((i, j),) -> p[i, j] > 245 && min(off(i - 0.5, 300 - j + 0.5, x, y, a), off(i - 0.5, 300 - j + 0.5, x, y, a + da)) < 0.25, [(i, j) for i in 140:262, j in 90:212])
        turns += n > 0; white += n
    end
    println("linewidth $W: white pixels at $turns of 200 turns ($white pixels)")
end
