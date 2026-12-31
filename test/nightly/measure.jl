# Draw many plots with one version of WgpuMakie. For each plot, save the time of a frame, the graphics memory and the picture.
#
#     julia --project=<environment with the version> test/nightly/measure.jl <group> <folder for the results>
#
# The groups are `lines`, `other-lines`, `markers`, `markers-in-space`, `hard` and `makie`.
using Makie, JSON, PNGFiles, SHA, WgpuMakie
include(joinpath(pkgdir(WgpuMakie), "test", "nightly", "frames.jl"))

const GROUP, FOLDER = ARGS
const PICTURES = mkpath(joinpath(FOLDER, "pictures"))
const RESULTS = open(joinpath(FOLDER, "results.jsonl"), "a")

"""
The graphics memory of this process in bytes, as macOS counts it: the property `currentAllocatedSize` of the graphics card. Elsewhere, 0.
"""
function graphics_memory()
    Sys.isapple() || return 0
    card = @ccall "/System/Library/Frameworks/Metal.framework/Metal".MTLCreateSystemDefaultDevice()::Ptr{Cvoid}
    name = @ccall "/usr/lib/libobjc.dylib".sel_registerName("currentAllocatedSize"::Cstring)::Ptr{Cvoid}
    return Int(@ccall "/usr/lib/libobjc.dylib".objc_msgSend(card::Ptr{Cvoid}, name::Ptr{Cvoid})::UInt)
end

"Measure `figure` for about `seconds`. `step!(i)` changes it before frame `i`."
function measure(name, figure, step! = i -> nothing; seconds = 1.5)
    GC.gc()
    before = graphics_memory()
    frames = Frames(figure, 2)
    i = 0
    draw_next!() = (step!(i += 1); draw!(frames))
    # The first frames compile the shaders and find out which parts of the plot are hidden. The picture is the third one, so that each run shows the same step.
    foreach(_ -> (draw_next!(); colors_of(frames)), 1:2)
    draw_next!()
    colors = colors_of(frames)
    memory = graphics_memory() - before
    # A graphics card that waits between frames runs slower. So a small plot is drawn many times before Julia waits for the card, for about 0.05 s together.
    draw_times!(count) = @elapsed((foreach(_ -> draw_next!(), 1:count); colors_of(frames)))
    count = clamp(round(Int, 0.05 / draw_times!(1)), 1, 100)
    times, start = Float64[], time()
    while length(times) < 5 || (length(times) < 20 && time() - start < seconds)
        push!(times, draw_times!(count) / count)
    end
    picture = bytes2hex(sha256(reinterpret(UInt8, vec(colors))))[1:12]
    path = joinpath(PICTURES, "$picture.png")
    isfile(path) || PNGFiles.save(path, permutedims(reinterpret(Makie.Colors.RGBA{Makie.Colors.N0f8}, colors)))
    println(RESULTS, JSON.json((; name, ms = round(1000minimum(times); sigdigits = 3), mb = round(memory / 1.0e6; digits = 1), picture)))
    flush(RESULTS)
end

if GROUP == "makie"
    include("makie.jl")
else
    include(GROUP == "hard" ? "hard.jl" : "shapes.jl")
    figures = GROUP == "hard" ? HARD_PLOTS : Dict("lines" => LARGE_LINES, "other-lines" => OTHER_LINES, "markers" => LARGE_MARKERS, "markers-in-space" => LARGE_MARKERS_IN_SPACE)[GROUP]
    for (name, draw) in figures
        # One plot that fails doesn't end the others. It is then missing in the report.
        try
            measure(name, draw()...)
        catch error
            @error "$name failed" exception = (error, catch_backtrace())
        end
    end
end
