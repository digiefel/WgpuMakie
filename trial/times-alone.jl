# Times WgpuMakie with one setting of antialiasing alone. One line per plot: setting | what | median ms | fastest ms | MB of graphics memory
#     julia --project=<checkout> times-alone.jl <none, aaa, gbaa, fxaa or msaa> <file for the results>
using WgpuMakie, Random
const Makie = WgpuMakie.Makie
using .Makie
include("frames.jl")
include("shapes.jl")
const SETTING, RESULTS = ARGS
const MOST, ONLY = parse(Int, get(ENV, "MOST", "10000000")), Regex(get(ENV, "ONLY", "."))
settings() = (off = (; aaa = false, gbaa = false, fxaa = false, msaa = false); SETTING == "none" ? off : merge(off, NamedTuple{(Symbol(SETTING),)}((true,))))
function frames_of(figure)
    Makie.update_state_before_display!(figure)
    picture = Desktop.Picture(DEVICE, 2 .* size(Makie.get_scene(figure))...)
    return Frames(figure, 2, Description(; settings()...), picture, Desktop.Figure(DEVICE, picture))
end
function graphics_memory()
    Sys.isapple() || return 0
    card = @ccall "/System/Library/Frameworks/Metal.framework/Metal".MTLCreateSystemDefaultDevice()::Ptr{Cvoid}
    name = @ccall "/usr/lib/libobjc.dylib".sel_registerName("currentAllocatedSize"::Cstring)::Ptr{Cvoid}
    return Int(@ccall "/usr/lib/libobjc.dylib".objc_msgSend(card::Ptr{Cvoid}, name::Ptr{Cvoid})::UInt)
end
function measure(name, make)
    occursin(ONLY, name) || return
    GC.gc(); before = graphics_memory()
    try
        figure = Figure(size = (1512, 860)); axis = make(figure); frames = frames_of(figure); i = 0
        step!() = (i += 1; axis isa LScene ? rotate_cam!(axis.scene, Vec3d(0, 0.003, 0)) : limits!(axis, 0.0005 * (i % 40), 1 + 0.0005 * (i % 40), 0, 1); draw!(frames))
        foreach(_ -> (step!(); colors_of(frames)), 1:3)
        memory = graphics_memory() - before
        draw_times!(count) = @elapsed((foreach(_ -> step!(), 1:count); colors_of(frames)))
        count = clamp(round(Int, 0.05 / draw_times!(1)), 1, 100)
        times, start = Float64[], time()
        while length(times) < 3 || (length(times) < 15 && time() - start < 0.6); push!(times, draw_times!(count) / count); end
        sort!(times)
        line = join((SETTING, name, round(1000times[cld(end, 2)]; sigdigits = 3), round(1000times[1]; sigdigits = 3), round(Int, memory / 1.0e6)), " | ")
        println(line); flush(stdout); open(io -> println(io, line), RESULTS, "a")
    catch error
        println("$SETTING | $name | failed: ", first(sprint(showerror, error), 200))
    end
end
function places(get, n, dimensions)
    random = Xoshiro(1); x, y = get(random, n)
    return dimensions == 2 ? Point2f.(x, y) : Point3f.(x, y, walk(random, n))
end
axis2(f) = Axis(f[1, 1]; limits = (0, 1, 0, 1))
axis3(f) = LScene(f[1, 1])
colors(n) = range(0.0f0, 1.0f0; length = n)
for n in (1_000, 1_000_000, 10_000_000), (shape, get) in pairs(Dict(SHAPES...)), dimensions in (2, 3)
    n <= MOST && (n == 1_000_000 || shape in ("a random walk in x and y", "points anywhere")) || continue
    axis = dimensions == 2 ? axis2 : axis3
    for (kind, plot!, look) in (("scatter! :circle", scatter!, (;)), ("scatter! :rect", scatter!, (; marker = :rect)), ("lines!", lines!, (;)))
        measure("$kind $(dimensions)D | $shape | $n", f -> (a = axis(f); plot!(a, places(get, n, dimensions); color = colors(n), look...); a))
    end
end
wave(n) = (x = range(-3.0f0, 3.0f0, n); (x, x, [sin(a) * cos(b) + 0.3f0 * sin(3a) for a in x, b in x]))
for n in (1_000, 100_000, 1_000_000, 10_000_000)
    n <= MOST || continue
    random = Xoshiro(1)
    measure("surface! | waves | $n triangles", f -> (a = axis3(f); surface!(a, wave(round(Int, sqrt(n / 2)))...); a))
    measure("meshscatter! of cubes | anywhere | $n triangles", f -> (a = axis3(f); m = n ÷ 12; meshscatter!(a, rand(random, Point3f, m); marker = Rect3f(Vec3f(-0.5), Vec3f(1)), markersize = 0.5f0 / cbrt(m), color = rand(random, m)); a))
    measure("meshscatter! of spheres | anywhere | $(n ÷ 10) spheres", f -> (a = axis3(f); m = n ÷ 10; meshscatter!(a, rand(random, Point3f, m); markersize = 0.3f0 / cbrt(m), color = rand(random, m)); a))
    measure("band! | wave | $n triangles", f -> (a = axis2(f); x = range(0, 1, n ÷ 2); band!(a, x, 0.3 .+ 0.1 .* sin.(20x), 0.6 .+ 0.1 .* sin.(25x)); a))
end
