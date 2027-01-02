# Times one version of WgpuMakie with every shape of `shapes.jl`, at 1,000, 1M, 10M and 10 x 1M points. One line per plot and view:
#   version | what | median ms | fastest ms | MB of graphics memory
#     julia --project=<checkout of the version> times.jl <version> <file for the results> <markers, edges, lines, colored-lines or space>
using WgpuMakie, Random
const Makie = WgpuMakie.Makie
using .Makie
include("frames.jl")
include("shapes.jl")
const VERSION_NAME, RESULTS, GROUP = ARGS
const MOST = parse(Int, get(ENV, "MOST", "10000000"))
const SIZES = filter(((count, n),) -> count * n <= MOST, [(1, 1_000), (1, 1_000_000), (1, 10_000_000)])

function graphics_memory()
    Sys.isapple() || return 0
    card = @ccall "/System/Library/Frameworks/Metal.framework/Metal".MTLCreateSystemDefaultDevice()::Ptr{Cvoid}
    name = @ccall "/usr/lib/libobjc.dylib".sel_registerName("currentAllocatedSize"::Cstring)::Ptr{Cvoid}
    return Int(@ccall "/usr/lib/libobjc.dylib".objc_msgSend(card::Ptr{Cvoid}, name::Ptr{Cvoid})::UInt)
end
# Three groups, as in the picture with the edges.
groups(random, n) = (k = rand(random, 1:3, n); (Float32[(0.3, 0.55, 0.72)[i] for i in k] .+ 0.07f0 .* randn(random, Float32, n), Float32[(0.35, 0.65, 0.3)[i] for i in k] .+ 0.08f0 .* randn(random, Float32, n)))
const ALL = Dict(SHAPES..., "three groups" => groups)
function places(shape, n, seed, dimensions)
    random = Xoshiro(seed); x, y = ALL[shape](random, n)
    return dimensions == 2 ? Point2f.(x, y) : Point3f.(x, y, walk(random, n))
end

function measure(name, frames, step!, before)
    i = 0
    next!() = (step!(i += 1); draw!(frames))
    foreach(_ -> (next!(); colors_of(frames)), 1:3)
    memory = graphics_memory() - before
    draw_times!(count) = @elapsed((foreach(_ -> next!(), 1:count); colors_of(frames)))
    count = clamp(round(Int, 0.05 / draw_times!(1)), 1, 100)
    times, start = Float64[], time()
    while length(times) < 5 || (length(times) < 20 && time() - start < 0.8)
        push!(times, draw_times!(count) / count)
    end
    sort!(times)
    line = join((VERSION_NAME, name, round(1000times[cld(end, 2)]; sigdigits = 3), round(1000times[1]; sigdigits = 3), round(Int, memory / 1.0e6)), " | ")
    println(line); flush(stdout); open(io -> println(io, line), RESULTS, "a")
end
function plot(plot!, what, shape, (count, n), dimensions; colored = false, look...)
    GC.gc(); before = graphics_memory()
    figure = Figure(size = (1512, 860))
    axis = dimensions == 2 ? Axis(figure[1, 1]; limits = (0, 1, 0, 1)) : LScene(figure[1, 1])
    middle = nothing
    for i in 1:count
        data = places(shape, n, i, dimensions)
        i == 1 && (middle = data[n ÷ 2 + 1])
        plot!(axis, data; look..., color = colored ? range(0.0f0, 1.0f0; length = n) : Makie.wong_colors()[mod1(i, 7)])
    end
    frames = Frames(figure, 2); name = "$what | $shape | $(count == 1 ? "" : "$count x ")$n"
    if dimensions == 3
        measure("$name | all", frames, i -> rotate_cam!(axis.scene, Vec3d(0, 0.003, 0)), before)
    else
        measure("$name | all", frames, i -> (d = 0.0005 * (i % 40); limits!(axis, d, 1 + d, 0, 1)), before)
        x, y = middle
        measure("$name | zoomed in 20 times", frames, i -> (d = 0.00003 * (i % 40); limits!(axis, x - 0.025 + d, x + 0.025 + d, y - 0.025, y + 0.025)), before)
    end
end
const CHOSEN = split(get(ENV, "SHAPES_TO_TIME", "a noisy wave,a random walk in x and y,nearly all points in one place,points anywhere,three groups"), ",")
for size in SIZES, shape in [first.(SHAPES)..., "three groups"]
    shape in CHOSEN || continue
    GROUP != "markers" && GROUP != "small" && GROUP != "edges" && shape == "three groups" && continue # only for markers
    try
        GROUP == "markers" && plot(scatter!, "scatter!", shape, size, 2)
        GROUP == "small" && plot(scatter!, "scatter! :rect, markersize = 2", shape, size, 2; marker = :rect, markersize = 2)
        GROUP == "edges" && plot(scatter!, "scatter! strokewidth = 1", shape, size, 2; strokewidth = 1, strokecolor = :black)
        GROUP == "lines" && plot(lines!, "lines!", shape, size, 2)
        GROUP == "colored-lines" && plot(lines!, "lines! color per point", shape, size, 2; colored = true)
        GROUP == "space" && (plot(lines!, "lines! 3D", shape, size, 3); plot(scatter!, "scatter! 3D", shape, size, 3))
    catch error
        @error "$size $shape failed" exception = (error, catch_backtrace())
    end
end
