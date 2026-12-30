# Never merged: ms per frame at 3024 x 1720 while the axis pans, for opaque 2D `scatter!`.
#     julia --project=<checkout> times.jl <name> <results file>
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
cloud(n, j) = (r = Xoshiro(j); [Point2f(0.5 + 0.13randn(r), 0.5 + 0.13randn(r)) for _ in 1:n])
wave(n, j) = (r = Xoshiro(j); [Point2f(x, 0.5 + 0.03j + 0.3sin(20x) + 0.05randn(r)) for x in range(0, 1; length = n)])
function open_figure(n, k, shape, coloring, ftbc)
    fig = Figure(size = (1512, 860)); ax = Axis(fig[1, 1])
    for j in 1:k
        color = coloring == :one ? :royalblue : rand(Xoshiro(100 + j), Float32, n)
        scatter!(ax, shape(n, j); color, markersize = 9)
    end
    limits!(ax, 0, 1, 0, 1); Makie.update_state_before_display!(fig)
    description, target = Description(; ftbc), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
    show!() = (bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2))
    return ax, target, show!
end
median(x) = sort(x)[cld(length(x), 2)]
const SIZES = haskey(ENV, "QUICK") ? ((1, 1000),) : ((1, 1000), (1, 100_000), (1, 1_000_000), (1, 10_000_000), (10, 1_000_000), (1000, 1000))
any(key -> haskey(ENV, key), ("FAINT", "ORDER", "SPACE")) || open(ARGS[2], "a") do io
    for ftbc in (false, true), shape in (wave, cloud), coloring in (:one, :each), (k, n) in SIZES
        coloring == :each && !(k == 1 && n >= 1_000_000 && shape == cloud) && !haskey(ENV, "QUICK") && continue
        ax, target, show! = open_figure(n, k, shape, coloring, ftbc)
        step!(i) = limits!(ax, 0.0005i, 0.95 + 0.0005i, 0.0005i, 0.95 + 0.0005i)
        foreach(i -> (step!(i); show!(); Desktop.pixels(target)), 1:4)
        empty = median([@elapsed(Desktop.pixels(target)) for _ in 1:5])
        times, i, start = Float64[], 5, time()
        while length(times) < 5 || time() - start < 0.7 && length(times) < 40
            push!(times, (@elapsed((for _ in 1:4; step!(i); show!(); i += 1; end; Desktop.pixels(target))) - empty) / 4)
        end
        line = join((ARGS[1], ftbc ? "ftbc" : "default", "scatter! $shape", coloring, "$k x $n", round(1000median(times); digits = 1), round(1000minimum(times); digits = 1)), " | ")
        println(line); println(io, line); flush(io); GC.gc()
    end
end

# With FAINT=1: plots with opacity 0.3, in 2D dashed lines with a color for each point, in 3D markers while the camera turns.
haskey(ENV, "FAINT") && open(ARGS[2], "a") do io
    for ftbc in (false, true), what in (:dashed, :space), (k, n) in (haskey(ENV, "QUICK") ? ((1, 1000),) : ((1, 1000), (1, 100_000), (1, 1_000_000), (10, 1_000_000)))
        fig = Figure(size = (1512, 860)); ax = what == :dashed ? Axis(fig[1, 1]) : LScene(fig[1, 1])
        for j in 1:k
            color = rand(Xoshiro(100 + j), Float32, n)
            what == :dashed ? lines!(ax, wave(n, j); color, colormap = (:viridis, 0.3), linestyle = :dash) : scatter!(ax, [randn(Xoshiro(1000j + i), Point3f) for i in 1:n]; color, colormap = (:viridis, 0.3), markersize = 9)
        end
        what == :dashed && limits!(ax, 0, 1, 0, 1); Makie.update_state_before_display!(fig)
        description, target = Description(; ftbc), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
        show!() = (bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2))
        step!(i) = what == :dashed ? limits!(ax, 0.0005i, 0.95 + 0.0005i, 0.0005i, 0.95 + 0.0005i) : rotate_cam!(ax.scene, Vec3f(0, 0.01, 0))
        foreach(i -> (step!(i); show!(); Desktop.pixels(target)), 1:4)
        empty = median([@elapsed(Desktop.pixels(target)) for _ in 1:5])
        times, i, start = Float64[], 5, time()
        while length(times) < 4 || time() - start < 0.7 && length(times) < 40
            push!(times, (@elapsed((for _ in 1:3; step!(i); show!(); i += 1; end; Desktop.pixels(target))) - empty) / 3)
        end
        line = join((ARGS[1], ftbc ? "ftbc" : "default", what == :dashed ? "lines! 2D dashed, opacity 0.3, color each" : "scatter! 3D, opacity 0.3, color each", "$k x $n", round(1000median(times); digits = 1), round(1000minimum(times); digits = 1)), " | ")
        println(line); println(io, line); flush(io); GC.gc()
    end
end

# With ORDER=1: lines and markers in 2D in both orders.
haskey(ENV, "ORDER") && open(ARGS[2], "a") do io
    for what in (:markers, :faint_markers, :lines, :faint_lines), (k, n) in (haskey(ENV, "QUICK") ? ((1, 1000),) : ((1, 1000), (1, 1_000_000), (1, 10_000_000), (10, 1_000_000))), ftbc in (false, true)
        fig = Figure(size = (1512, 860)); ax = Axis(fig[1, 1])
        for j in 1:k
            looks = (; color = rand(Xoshiro(100 + j), Float32, n), colormap = (:viridis, what in (:faint_markers, :faint_lines) ? 0.3 : 1.0))
            what in (:lines, :faint_lines) ? lines!(ax, wave(n, j); looks...) : scatter!(ax, cloud(n, j); looks..., markersize = 9)
        end
        limits!(ax, 0, 1, 0, 1); Makie.update_state_before_display!(fig)
        description, target = Description(; ftbc), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
        show!() = (bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2))
        step!(i) = limits!(ax, 0.0005i, 0.95 + 0.0005i, 0.0005i, 0.95 + 0.0005i)
        foreach(i -> (step!(i); show!(); Desktop.pixels(target)), 1:4)
        empty = median([@elapsed(Desktop.pixels(target)) for _ in 1:5])
        times, i, start = Float64[], 5, time()
        while length(times) < 3 || time() - start < 0.7 && length(times) < 40
            push!(times, (@elapsed((for _ in 1:3; step!(i); show!(); i += 1; end; Desktop.pixels(target))) - empty) / 3)
        end
        line = join((ARGS[1], ftbc ? "newest first" : "oldest first", "$what 2D, color each", "$k x $n", round(1000median(times); digits = 1), round(1000minimum(times); digits = 1)), " | ")
        println(line); println(io, line); flush(io); GC.gc()
    end
end

# With SPACE=1: opaque markers and lines in 3D while the camera turns, as today, and sorted: an opacity of 0.998 looks opaque and takes the way of see-through plots.
haskey(ENV, "SPACE") && open(ARGS[2], "a") do io
    for what in (:markers, :lines), (k, n) in (haskey(ENV, "QUICK") ? ((1, 1000),) : ((1, 1000), (1, 100_000), (1, 1_000_000), (1, 10_000_000), (10, 1_000_000))), sorted in (false, true)
        fig = Figure(size = (1512, 860)); ax = LScene(fig[1, 1]; show_axis = false)
        for j in 1:k
            r = Xoshiro(j); looks = (; color = rand(r, Float32, n), colormap = (:viridis, sorted ? 0.998 : 1.0))
            what == :markers ? scatter!(ax, [0.3f0 .* randn(r, Point3f) for _ in 1:n]; looks..., markersize = 9) :
                lines!(ax, [Point3f(cos(0.02i / k), sin(0.02i / k), 2i / n - 1) .* (0.8f0 + 0.05f0 * randn(r, Float32)) for i in 1:n]; looks...)
        end
        Makie.update_state_before_display!(fig)
        description, target = Description(; ftbc = sorted), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
        show!() = (rotate_cam!(ax.scene, Vec3f(0, 0.01, 0)); bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2))
        foreach(_ -> (show!(); Desktop.pixels(target)), 1:4)
        colored = count(c -> minimum(Int.((c[1], c[2], c[3]))) < 200, Desktop.pixels(target))
        empty = median([@elapsed(Desktop.pixels(target)) for _ in 1:5])
        times, start = Float64[], time()
        while length(times) < 3 || time() - start < 0.7 && length(times) < 40
            push!(times, (@elapsed((for _ in 1:3; show!(); end; Desktop.pixels(target))) - empty) / 3)
        end
        line = join((ARGS[1], sorted ? "sorted, nearest first" : "as today", "$what 3D, color each", "$k x $n", round(1000median(times); digits = 1), round(1000minimum(times); digits = 1), "colored pixels $colored"), " | ")
        println(line); println(io, line); flush(io); GC.gc()
    end
end
