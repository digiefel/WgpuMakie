# Never merged: frame times of 2D `lines!`, to compare two versions of WgpuMakie.
#
#     julia --project=<checkout> thin_every_line.jl pictures <folder>         frames with all points and with the chosen ones, as raw RGBA
#     julia --project=<checkout> thin_every_line.jl times <name> <results>    ms per frame at 3024 x 1720 while the axis pans
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()

# A sine with noise, which has many points in each column of pixels (each one shifted, so that all are in view), and a random walk in the plane, of which no point can be left out.
walk(n, j) = (r = Xoshiro(j); x = cumsum(randn(r, n)); y = cumsum(randn(r, n)); scale(v) = (v .- minimum(v)) ./ (maximum(v) - minimum(v)); Point2f.(scale(x), scale(y)))
wave(n, j) = (r = Xoshiro(j); [Point2f(x, 0.5 + 0.03mod1(j, 10) + 0.3sin(20x + j ÷ 10) + 0.05randn(r)) for x in range(0, 1; length = n)])
# The color of each point: by its place along the line, by its height, or random.
colorings(points, j) = (along = Float32.(eachindex(points)), height = Float32[p[2] for p in points], random = rand(Xoshiro(100 + j), Float32, length(points)))

function open_figure(n, k, coloring, width, height, px; fewest = 0, shape = wave, ftbc = false)
    fig = Figure(size = (width, height)); ax = Axis(fig[1, 1])
    for j in 1:k
        points = shape(n, j)
        coloring == :one ? lines!(ax, points; color = :royalblue) :
            coloring == :see_through ? lines!(ax, points; color = (:royalblue, 0.3)) :
            coloring == :markers ? scatter!(ax, points; color = (:royalblue, 0.3), markersize = 6) :
            lines!(ax, points; color = colorings(points, j)[coloring], colormap = :viridis)
    end
    limits!(ax, 0, 1, 0, 1)
    Makie.update_state_before_display!(fig)
    description, target = (ftbc ? Description(; ftbc) : Description()), Desktop.Picture(DEVICE, px * width, px * height); drawing = Desktop.Figure(DEVICE, target)
    fewest > 0 && Desktop.set_fewest_pieces!(drawing, fewest)
    show!() = (bytes = copy(describe!(description, fig)); Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, px))
    return ax, target, show!
end

const SIZES = haskey(ENV, "MID") ? ((1, 20_000), (1, 50_000), (1, 90_000), (10, 50_000), (100, 50_000)) : haskey(ENV, "MANY") ? ((1000, 1000),) : haskey(ENV, "QUICK") ? ((1, 1000),) : ((1, 1000), (1000, 1000), (1, 1_000_000), (1, 10_000_000), (10, 1_000_000))
median(x) = sort(x)[cld(length(x), 2)]
if ARGS[1] == "pictures"
    folder = ARGS[2]; mkpath(folder)
    for coloring in (:along, :height, :random), px in (1, 2), (name, fewest) in (("chosen", 0), ("all", 2_000_000_000))
        _, target, show! = open_figure(1_000_000, 1, coloring, 480, 300, px; fewest)
        show!(); show!()
        colors = Desktop.pixels(target)
        write(joinpath(folder, "$coloring-$px-$name-$(size(colors, 1))x$(size(colors, 2)).rgba"), reinterpret(UInt8, vec(colors)))
        println(coloring, " ", px, " ", name)
    end
else
    version, results, ftbc = ARGS[2], ARGS[3], get(ARGS, 4, "") == "ftbc"
    ftbc && (version *= " with ftbc")
    open(results, "a") do io
        for shape in (wave, walk), coloring in (haskey(ENV, "MANY") || haskey(ENV, "MID") ? (:one,) : (:one, :along, :see_through, :markers)), (k, n) in SIZES
            ax, target, show! = open_figure(n, k, coloring, 1512, 860, 2; shape, ftbc)
            first = @elapsed (show!(); Desktop.pixels(target))
            step!(i) = limits!(ax, 0.0005i, 0.95 + 0.0005i, 0.0005i, 0.95 + 0.0005i)
            foreach(i -> (step!(i); show!(); Desktop.pixels(target)), 1:4)
            times, i, start = Float64[], 5, time()
            while length(times) < 8 || time() - start < 1.0 && length(times) < 60
                push!(times, @elapsed((for _ in 1:2; step!(i); show!(); i += 1; end; Desktop.pixels(target))) / 2)
                time() - start > 20 && break
            end
            line = join((version, (coloring == :markers ? "scatter! in 2D, $shape, opacity 0.3, 6 px" : coloring == :see_through ? "lines! in 2D, $shape, opacity 0.3" : "lines! in 2D, $shape, color $coloring"), "$k x $n", round.(1000 .* (first, median(times), minimum(times)); digits = 1)...), " | ")
            println(line); println(io, line); flush(io)
            GC.gc()
        end
    end
end
