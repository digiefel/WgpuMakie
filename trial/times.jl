# Never merged. The view of the wave with 500 markers lies around x = 0, because Makie converts all points anew in each frame if the numbers in view are close to each other but far from 0.
# ms per frame of `scatter!` at 3024 x 1720 while the axis pans, in the whole view and in one with about 500 markers.
#     julia --project=<checkout> times.jl <name> <results>
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
wave(n, j) = (r = Xoshiro(j); [Point2f(i - n ÷ 2, 0.5 + 0.03j + 0.3sin(20i / n) + 0.05randn(r)) for i in 1:n])
cloud(n, j) = (r = Xoshiro(j); [Point2f(0.5 + 0.12randn(r), 0.5 + 0.12randn(r)) for i in 1:n])
median(x) = sort(x)[cld(length(x), 2)]
version, results = ARGS
open(results, "a") do io
    for (k, n) in ((1, 1000), (1, 1_000_000), (1, 10_000_000), (10, 1_000_000)), shape in (wave, cloud), near in (false, true)
        fig = Figure(size = (1512, 860)); ax = Axis(fig[1, 1])
        foreach(j -> scatter!(ax, shape(n, j); color = :royalblue, markersize = 9), 1:k)
        across = shape == wave ? (near ? 500.0 : 0.95n) : !near ? 0.95 : sqrt(500 / n) * 0.3
        step!(i) = (left = (shape == wave ? -across / 2 : near ? 0.45 : 0.0) + 0.0005across * i; low = near && shape == cloud ? 0.45 : 0.0; limits!(ax, left, left + across, low, near && shape == cloud ? low + across : 1.0))
        step!(0); Makie.update_state_before_display!(fig)
        description, target = Description(), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
        show!() = (bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2))
        foreach(i -> (step!(i); show!(); Desktop.pixels(target)), 1:4)
        times, i, start = Float64[], 5, time()
        while length(times) < 8 || time() - start < 1.0 && length(times) < 60
            push!(times, @elapsed((for _ in 1:2; step!(i); show!(); i += 1; end; Desktop.pixels(target))) / 2)
            time() - start > 15 && break
        end
        line = join((version, "$k x $n", shape, near ? "500 in view" : "all in view", round.(1000 .* (median(times), minimum(times)); digits = 1)...), " | ")
        println(line); println(io, line); flush(io); GC.gc()
    end
end
