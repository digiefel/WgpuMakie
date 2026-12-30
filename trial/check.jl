# Never merged: whether the frame is complete at each size. For 2D `lines!` in both orders: the pixels that are not white, and those that differ between the orders.
#     julia --project=<checkout> check.jl
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
wave(n, j) = (r = Xoshiro(j); [Point2f(x, 0.5 + 0.03j + 0.3sin(20x) + 0.05randn(r)) for x in range(0, 1; length = n)])
function frame(n, k, ftbc, opacity, moves)
    fig = Figure(size = (1512, 860)); ax = Axis(fig[1, 1])
    for j in 1:k
        lines!(ax, wave(n, j); color = rand(Xoshiro(100 + j), Float32, n), colormap = (:viridis, opacity))
    end
    limits!(ax, 0, 1, 0, 1); Makie.update_state_before_display!(fig)
    description, target = Description(; ftbc), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
    time = 0.0
    for i in 0:moves
        limits!(ax, 0.0005i, 0.95 + 0.0005i, 0.0005i, 0.95 + 0.0005i)
        bytes = copy(describe!(description, fig))
        time = @elapsed (Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2); Desktop.pixels(target))
    end
    return copy(Desktop.pixels(target)), time
end
far(a, b) = maximum(abs(Int(a[i]) - Int(b[i])) for i in 1:3)
for opacity in (1.0, 0.3), (k, n) in (haskey(ENV, "QUICK") ? ((1, 1000),) : ((1, 1_000_000), (1, 3_000_000), (1, 10_000_000), (10, 1_000_000)))
    (old, t), (new, u) = frame(n, k, false, opacity, 5), frame(n, k, true, opacity, 5)
    colored(p) = count(c -> minimum(Int.((c[1], c[2], c[3]))) < 200, p)
    println("opacity $opacity | $k x $n | colored pixels: oldest first $(colored(old)), newest first $(colored(new)) | differ by more than 50: $(count(far.(old, new) .> 50)) | ms $(round(1000t; digits = 1)), $(round(1000u; digits = 1))")
    GC.gc()
end
