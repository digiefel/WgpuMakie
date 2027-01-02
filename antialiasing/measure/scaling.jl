# Measure what the webpage shows: how the time of a frame and the graphics memory grow with each setting of antialiasing. In a checkout of WgpuMakie:
#
#     julia --project=gen/core gen/core/build.jl library
#     julia --project=. <website>/antialiasing/measure/scaling.jl <folder for the results>     # 8 minutes on an M1 Pro
#     python3 <website>/antialiasing/measure/build.py <folder for the results>                 # needs Pillow
#
# ONLY='<regex>' picks plots, MOST=<points> leaves out larger ones. The results are times.txt, with the columns
# plot | what grows | value | setting | median ms | fastest ms | MB, and two pictures for each value: whole-....png without antialiasing, at a sixth of
# the size, and close-....png with the same 120 x 90 pixels for each setting, next to each other. Graphics memory is measured only on macOS.
using WgpuMakie, Random
const Makie = WgpuMakie.Makie
using .Makie
using .Makie: PNGFiles, RGB, N0f8
include("frames.jl")
include("shapes.jl")
const RESULTS = mkpath(only(ARGS))
const MOST, ONLY = parse(Int, get(ENV, "MOST", "10000000")), Regex(get(ENV, "ONLY", "."))
const ROUNDS = parse(Int, get(ENV, "ROUNDS", "5"))
const SMOOTHING = (:none, :aaa, :gbaa, :fxaa, :msaa)
# `ftbc` changes only lines and markers that something shows through.
const WITH_ORDER, SEE_THROUGH = (SMOOTHING..., Symbol("aaa+ftbc")), (:none, :aaa, :ftbc, Symbol("aaa+ftbc"))
settings(one) = NamedTuple(name => String(name) in split(String(one), '+') for name in (:aaa, :gbaa, :fxaa, :msaa, :ftbc))
function frames_of(figure, one)
    picture = Desktop.Picture(DEVICE, 2 .* size(Makie.get_scene(figure))...)
    return Frames(figure, 2, Description(; settings(one)...), picture, Desktop.Figure(DEVICE, picture))
end
function graphics_memory()
    Sys.isapple() || return 0
    card = @ccall "/System/Library/Frameworks/Metal.framework/Metal".MTLCreateSystemDefaultDevice()::Ptr{Cvoid}
    name = @ccall "/usr/lib/libobjc.dylib".sel_registerName("currentAllocatedSize"::Cstring)::Ptr{Cvoid}
    return Int(@ccall "/usr/lib/libobjc.dylib".objc_msgSend(card::Ptr{Cvoid}, name::Ptr{Cvoid})::UInt)
end
"The colors of the last frame, as a matrix of 3 x width x height."
function frame(frames)
    colors = colors_of(frames); (w, h) = 2 .* size(Makie.get_scene(frames.figure))
    return Int.(reshape(reinterpret(UInt8, vec(colors)), :, w, h)[1:3, :, :])
end
save(name, c) = PNGFiles.save(joinpath(RESULTS, name), [RGB{N0f8}((c[k, x, y] / 255 for k in 1:3)...) for y in axes(c, 3), x in axes(c, 2)])
"The corner of the 120 x 90 pixels where the settings change most, away from the axis."
function busiest(all)
    _, w, h = size(first(all)); best = (-1, 1, 1)
    for y in (h ÷ 6):45:(5h ÷ 6 - 90), x in (w ÷ 6):60:(5w ÷ 6 - 120)
        at = (:, x:(x + 119), y:(y + 89))
        change = sum(one -> sum(abs, view(one, at...) .- view(all[1], at...)), all[2:end])
        best = max(best, (change, x, y))
    end
    return best[2:3]
end
function measure(plot, grows, value, make; size = (1512, 860), settings = occursin(r"scatter|lines", plot) ? WITH_ORDER : SMOOTHING)
    occursin(ONLY, "$plot | $grows") || return
    name = replace("$plot-$grows-$value", r"[^A-Za-z0-9]+" => "-")
    try
        figure = Figure(; size); axis = make(figure); Makie.update_state_before_display!(figure)
        i = 0
        step!() = (i += 1; axis isa LScene ? rotate_cam!(axis.scene, Vec3d(0, 0.003, 0)) : limits!(axis, 0.0005 * (i % 40), 1 + 0.0005 * (i % 40), 0, 1))
        all, memory = Frames[], Int[]
        for one in settings
            GC.gc(); before = graphics_memory()
            push!(all, frames_of(figure, one))
            foreach(_ -> (draw!(all[end]); colors_of(all[end])), 1:3)
            push!(memory, graphics_memory() - before)
        end
        looks = map(frame, all); x, y = busiest(looks)
        save("close-$name.png", reduce((a, b) -> cat(a, b; dims = 2), (look[:, x:(x + 119), y:(y + 89)] for look in looks)))
        save("whole-$name.png", sum(looks[1][:, a:6:(end - 6 + a), b:6:(end - 6 + b)][:, 1:(Base.size(looks[1], 2) ÷ 6), 1:(Base.size(looks[1], 3) ÷ 6)] for a in 1:6, b in 1:6) .÷ 36)
        draw_times!(frames, count) = @elapsed((foreach(_ -> (step!(); draw!(frames)), 1:count); colors_of(frames)))
        times = [Float64[] for _ in settings]
        foreach(frames -> draw_times!(frames, 2), all)
        for round in 1:ROUNDS, k in (isodd(round) ? eachindex(all) : reverse(eachindex(all)))   # all settings in turn, so that a busy moment doesn't hit one alone
            count = clamp(round_up(0.06 / draw_times!(all[k], 1)), 1, 60)
            draw_times!(all[k], 1); push!(times[k], draw_times!(all[k], count) / count)
        end
        for (one, t, m) in zip(settings, times, memory)
            sort!(t)
            line = join((plot, grows, value, one, round(1000t[cld(end, 2)]; sigdigits = 3), round(1000t[1]; sigdigits = 3), round(Int, m / 1.0e6)), " | ")
            println(line); flush(stdout); open(io -> println(io, line), joinpath(RESULTS, "times.txt"), "a")
        end
    catch error
        println("$name | failed: ", first(sprint(showerror, error), 300))
    end
    GC.gc()
end
round_up(x) = ceil(Int, x)
function places(shape, n, dimensions)
    random = Xoshiro(1); x, y = Dict(SHAPES)[shape](random, n)
    return dimensions == 2 ? Point2f.(x, y) : Point3f.(x, y, walk(random, n))
end
const WALK, ANYWHERE = "a random walk in x and y", "points anywhere"
axis2(f) = Axis(f[1, 1]; limits = (0, 1, 0, 1))
axis3(f) = LScene(f[1, 1]; show_axis = false)
points(plot!, shape, n, d; look...) = f -> (a = (d == 2 ? axis2 : axis3)(f); plot!(a, places(shape, n, d); color = range(0.0f0, 1.0f0; length = n), look...); a)
wave(n) = (x = range(-3.0f0, 3.0f0, n); (x, x, [sin(a) * cos(b) + 0.3f0 * sin(3a) for a in x, b in x]))
waves(n) = f -> (a = axis3(f); surface!(a, wave(round(Int, sqrt(n / 2)))...); a)
cubes(n) = f -> (r = Xoshiro(1); a = axis3(f); m = n ÷ 12; meshscatter!(a, rand(r, Point3f, m); marker = Rect3f(Vec3f(-0.5), Vec3f(1)), markersize = 0.5f0 / cbrt(m), color = rand(r, m)); a)
balls(n) = f -> (r = Xoshiro(1); a = axis3(f); meshscatter!(a, rand(r, Point3f, n); markersize = 0.3f0 / cbrt(n), color = rand(r, n)); a)
bands(n) = f -> (a = axis2(f); x = range(0, 1, n ÷ 2); band!(a, x, 0.3 .+ 0.1 .* sin.(20x), 0.6 .+ 0.1 .* sin.(25x)); a)

measure("warm up", "points", 1000, points(scatter!, WALK, 1000, 2))
for n in (1_000, 10_000, 100_000, 300_000, 1_000_000, 3_000_000, 10_000_000)
    n <= MOST || continue
    measure("scatter 2D walk", "points", n, points(scatter!, WALK, n, 2))
    measure("scatter 2D anywhere", "points", n, points(scatter!, ANYWHERE, n, 2))
    measure("lines 2D walk", "points", n, points(lines!, WALK, n, 2))
    n <= 1_000_000 && measure("lines 2D anywhere", "points", n, points(lines!, ANYWHERE, n, 2))
    measure("scatter 3D anywhere", "points", n, points(scatter!, ANYWHERE, n, 3))
    measure("lines 3D walk", "points", n, points(lines!, WALK, n, 3))
    measure("scatter 2D anywhere 0.3", "points", n, points(scatter!, ANYWHERE, n, 2; alpha = 0.3); settings = SEE_THROUGH)
    measure("lines 2D walk 0.3", "points", n, points(lines!, WALK, n, 2; alpha = 0.3); settings = SEE_THROUGH)
    measure("surface", "triangles", n, waves(n))
    measure("cubes", "triangles", n, cubes(n))
    n <= 1_000_000 && measure("spheres", "spheres", n, balls(n))
    measure("band", "triangles", n, bands(n))
end
for s in (2, 5, 9, 16, 32); MOST >= 100_000 && measure("scatter 2D anywhere", "markersize", s, points(scatter!, ANYWHERE, 100_000, 2; markersize = s)); end
for s in (0.5, 1.5, 3, 6, 12); MOST >= 100_000 && measure("lines 2D walk", "linewidth", s, points(lines!, WALK, 100_000, 2; linewidth = s)); end
for s in ((378, 215), (756, 430), (1134, 645), (1512, 860), (2560, 1440))
    n = min(MOST, 1_000_000)
    measure("scatter 2D walk", "pixels", 4prod(s), points(scatter!, WALK, n, 2); size = s)
    measure("surface", "pixels", 4prod(s), waves(n); size = s)
end
