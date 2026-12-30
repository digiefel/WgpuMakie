# Never merged: ms per frame at 3024 x 1720 while the figure moves, with the default smoothing and with `msaa` alone, and whether the frame is whole. Metal shows magenta
# where a frame lost its textures.
#     julia --project=<checkout> msaa.jl <name> <results file>
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
wave(n, j) = (r = Xoshiro(j); [Point2f(x, 0.5 + 0.03j + 0.3sin(20x) + 0.05randn(r)) for x in range(0, 1; length = n)])
cloud(n, j) = (r = Xoshiro(j); [Point2f(0.5 + 0.13randn(r), 0.5 + 0.13randn(r)) for _ in 1:n])
median(x) = sort(x)[cld(length(x), 2)]
const SIZES = haskey(ENV, "QUICK") ? ((1, 1000),) : ((1, 1000), (1, 1_000_000), (1, 10_000_000), (10, 1_000_000))
open(ARGS[2], "a") do io
    for what in (:lines, :scatter), opacity in (1.0, 0.3), (k, n) in SIZES, settings in ((;), (; msaa = true, fxaa = false, gbaa = false))
        fig = Figure(size = (1512, 860)); ax = Axis(fig[1, 1])
        for j in 1:k
            looks = (; color = rand(Xoshiro(100 + j), Float32, n), colormap = (:viridis, opacity))
            what == :scatter ? scatter!(ax, cloud(n, j); looks..., markersize = 9) : lines!(ax, wave(n, j); looks...)
        end
        limits!(ax, 0, 1, 0, 1); Makie.update_state_before_display!(fig)
        description, target = Description(; settings...), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
        step!(i) = limits!(ax, 0.0005i, 0.95 + 0.0005i, 0.0005i, 0.95 + 0.0005i)
        show!() = (bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2))
        foreach(i -> (step!(i); show!(); Desktop.pixels(target)), 1:4)
        empty = median([@elapsed(Desktop.pixels(target)) for _ in 1:5])
        times, i, start = Float64[], 5, time()
        while length(times) < 3 || time() - start < 0.7 && length(times) < 40
            push!(times, (@elapsed((for _ in 1:3; step!(i); show!(); i += 1; end; Desktop.pixels(target))) - empty) / 3)
        end
        pixels = Desktop.pixels(target)
        lost = count(c -> (Int(c[1]), Int(c[2]), Int(c[3])) == (255, 0, 255), pixels)
        colored = count(c -> minimum(Int.((c[1], c[2], c[3]))) < 200, pixels)
        line = join((ARGS[1], isempty(settings) ? "default" : "msaa", "$(what)! 2D, color each, opacity $opacity", "$k x $n", round(1000median(times); digits = 1), round(1000minimum(times); digits = 1), "magenta pixels $lost", "colored $colored"), " | ")
        println(line); println(io, line); flush(io); GC.gc()
    end
end
