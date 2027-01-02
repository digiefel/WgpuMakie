# Draw the plots that the page `pipeline` takes apart, with the WgpuMakie that the website is built with:
#
#     each of 13 plots, alone ──▶ WgpuMakie without its last step, smooth.wgsl ──▶ figures/pipeline/plots.bin ──▶ frame.js puts any selection together
#     14 selections of plots  ──▶ WgpuMakie                                    ──▶ figures/pipeline/checks.bin ─▶ check.mjs compares both
#
# A frame has 48 x 30 pixels, and the page shows them enlarged. `pieces.jl` draws the pictures of the steps for large plots.
include(joinpath(@__DIR__, "..", "scripts", "page.jl"))
using WgpuMakie: Description, describe!, Desktop, GzipCompressor, JSON
set_theme!()
const OUT = mkpath(joinpath(FIGURES, "pipeline"))
const W, H = 48, 30

# WgpuMakie's viewer, as it is or with one more line in `smooth.wgsl`, after the line that reads the pixel.
function viewer(line = "")
    folder = joinpath(mktempdir(), "src")
    cp(joinpath(PKG, "src"), folder)
    file = joinpath(folder, "viewer", "shaders", "smooth.wgsl")
    code, start = read(file, String), "  let own = at_pixel(place);\n"
    count(start, code) == 1 || error("smooth.wgsl no longer has one line `$(strip(start))`.")
    chmod(file, 0o644)
    write(file, replace(code, start => start * line))
    space = Module(:Viewer)
    Base.include(space, joinpath(folder, "viewer", "ViewerCore.jl"))
    return Base.invokelatest(getglobal, space, :ViewerCore)
end
const WHOLE = viewer()
const WITHOUT_SMOOTH = viewer("  if (own.a <= 1) { return own; }\n")
const MARKS_SMOOTH = viewer("  if (own.a <= 1) { return vec4f(1, 0, 1, 1); }\n")

const DEVICE = Desktop.device()
# The red, green, blue and alpha of each pixel, from the top left on.
function pixels(viewer, scene; width = W, height = H, settings...)
    Makie.update_state_before_display!(scene)
    picture = Desktop.Picture(DEVICE, width, height)
    description, core, figure = Description(; settings...), viewer.Viewer(), Desktop.Figure(DEVICE, picture)
    Desktop.run!(figure, picture, viewer.read!(core, copy(describe!(description, scene))).words, description.new_arrays)
    ## The first frame also makes the lists that later ones only read.
    for _ in 1:2
        Desktop.run!(figure, picture, viewer.draw!(core, width, height, 1f0).words)
    end
    return Int.(reshape(reinterpret(UInt8, vec(Desktop.pixels(picture))), 4, :))
end

const GREEN, ORANGE, BLUE = RGBf(0.1, 0.55, 0.3), RGBf(0.9, 0.35, 0.1), RGBf(0.36, 0.62, 0.9)
const VIOLET, PINK, TEAL = RGBf(0.5, 0.2, 0.7), RGBf(0.85, 0.2, 0.5), RGBf(0.0, 0.6, 0.65)
const CLOUD = [exp(-((x - 7)^2 + (y - 7)^2 + (z - 7)^2) / 9) for x in 0:14, y in 0:14, z in 0:14]
const TRIANGLE = [1 2 3]
# A point has a height only in 3D. In 2D the order of the plots says which one is in front.
at(points, height, in_space) = in_space ? [Point3f(p..., height) for p in points] : Point2f.(points)

# The plots from the back to the front, by the names that the page has for them.
function plots(d)
    place(points, height) = at(points, height, d == 3)
    turned(s, x, y, z, size) = begin
        cubes = voxels!(s, (-size, size), (-size, size), (-size, size), rand(Makie.Random.Xoshiro(1), Float32, 3, 3, 3))
        Makie.rotate!(cubes, Makie.qrotation(Vec3f(1, 0, 0), -1.0) * Makie.qrotation(Vec3f(0, 0, 1), 0.6))
        translate!(cubes, x, y, z)
    end
    all = [
        "heatmap" => s -> translate!(heatmap!(s, [2.6, 8.2, 14.1, 20.0], [2.2, 7.3, 12.4], [1 5; 4 3; 2 6.0]), 0, 0, d == 3 ? -45 : 0),
        "mesh" => s -> mesh!(s, place([(13, 8.2), (28.3, 12.5), (18.2, 28.3)], -40), TRIANGLE; color = BLUE, shading = NoShading),
        "voxels" => s -> turned(s, 40, 8, -25, 4.5),
        "meshscatter" => s -> meshscatter!(s, place([(24.5, 5.4), (31.5, 8.3)], -10); markersize = 4.4, color = TEAL),
        "volume" => s -> volume!(s, (-1, 15), (14, 30), (-4, 6), CLOUD; algorithm = :absorption, absorption = 5f0, colormap = [(PINK, 0), (PINK, 0.8)]),
        "seemesh" => s -> mesh!(s, place([(26.3, 19.5), (42.3, 15.5), (37.2, 28.7)], 12), TRIANGLE; color = (BLUE, 0.5), shading = NoShading),
        "sum" => s -> begin
            mesh!(s, place([(3, 10.5), (16.5, 12), (8, 22.5)], 15), TRIANGLE; color = (GREEN, 0.5), shading = NoShading, transparency = true)
            mesh!(s, place([(8, 21), (21, 19.5), (15, 9.7)], 16), TRIANGLE; color = (ORANGE, 0.5), shading = NoShading, transparency = true)
        end,
        "fast" => s -> scatter!(s, place([(5, 26), (11, 24), (16, 27), (21, 23), (26, 26), (31, 23), (36, 27), (41, 21), (45, 25), (44, 14)], 20); marker = FastPixel(), markersize = 3, color = TEAL),
        "lines" => s -> lines!(s, place([(-2, 9), (13, 19.3), (28, 11.2), (50, 21.8)], 24); color = ORANGE, linewidth = 2.5),
        "scatter" => s -> scatter!(s, place([(30.3, 17.2)], 28); color = GREEN, markersize = 13),
        "seescatter" => s -> scatter!(s, place([(19.3, 7.2), (25.2, 8.4)], 32); color = (GREEN, 0.5), markersize = 11),
        "seelines" => s -> lines!(s, place([(28, 32), (37, 15), (33, -2)], 36); color = (VIOLET, 0.5), linewidth = 4),
        "text" => s -> text!(s, place([(9.2, 15.2)], 40); text = "a", fontsize = 20, align = (:center, :center), color = :black),
    ]
    return d == 3 ? all : filter(plot -> first(plot) ∉ ("voxels", "volume"), all)
end
# Lies outside the frame. With it, `smooth.wgsl` runs whenever a setting for it is on, as it does beside any opaque line.
outside(d) = s -> lines!(s, at([(-90, -90), (-80, -95)], 0, d == 3); color = :black, linewidth = 2)

# One unit is one pixel. In 3D the camera looks along z, turned by so little that no pixel changes: without the turn, WgpuMakie would draw it as 2D.
function scene_of(draws, d; background = :white, shift = (0, 0))
    scene = Scene(size = (W, H), backgroundcolor = background)
    campixel!(scene)
    if d == 3
        turn = Makie.rotationmatrix_y(0.00003) * Makie.rotationmatrix_x(0.00003)
        view = Mat4d(turn * Makie.translationmatrix(Vec3d(-W / 2, -H / 2, 0)))
        Makie.set_proj_view!(scene.camera, Makie.orthographicprojection(-W / 2, W / 2, -H / 2, H / 2, -100.0, 100.0), view)
    end
    translate!(scene, shift..., 0)
    foreach(draw -> draw(scene), draws)
    return scene
end

const SETTINGS = (none = (false, false, false), fxaa = (false, true, false), gbaa = (true, false, false), both = (true, true, false), msaa = (false, false, true))
settings(name) = NamedTuple{(:gbaa, :fxaa, :msaa)}(SETTINGS[name])
# With msaa, a pixel has four samples, at these places from its top left corner.
const SAMPLES = [(0.375, 0.125), (0.875, 0.375), (0.125, 0.625), (0.625, 0.875)]

# What a plot adds to the frame. On white it shows `color + 255 (1 - opacity)`, on black only `color`, so the two give the color and the opacity.
function layer(draws, d, name; shift = (0, 0), is_sample = false)
    white, black = (pixels(WITHOUT_SMOOTH, scene_of(draws, d; background, shift); settings(name)...) for background in (:white, :black))
    opacity = [clamp(round(Int, 255 - sum(white[c, i] - black[c, i] for c in 1:3) / 3), 0, 255) for i in 1:(W * H)]
    drew = [opacity[i] > 0 || !is_sample && white[4, i] != 255 for i in 1:(W * H)]
    alpha = is_sample ? fill(255, W * H) : white[4, :]
    return UInt8[vec(black[1:3, :] .* drew'); opacity; alpha; drew]
end

# The four samples of a plot with msaa. WgpuMakie only gives their mean, so they come from frames without msaa. Most shapes have another edge in each sample, which
# a frame shows after a shift. The cells inside a heatmap have the color of the middle of the pixel in all of them, and text and `FastPixel()` are the same in all four.
# The frame with msaa says which of these a plot is.
function samples(draw, d)
    shifted = [layer([draw], d, :none; shift = (0.5 - x, y - 0.5), is_sample = true) for (x, y) in SAMPLES]
    middle, blended = (layer([draw], d, name; is_sample = true) for name in (:none, :gbaa))
    is_in_middle = repeat(middle[(3W * H + 1):(4W * H)] .> 0; inner = 3)
    cells = [[ifelse.(is_in_middle, middle[1:(3W * H)], sample[1:(3W * H)]) .* repeat(sample[(3W * H + 1):(4W * H)] .> 0; inner = 3); sample[(3W * H + 1):end]] for sample in shifted]
    real = pixels(WHOLE, scene_of([draw], d); settings(:msaa)...)[1:3, :]
    function fault(four)
        on_white(layer) = reshape(layer[1:(3W * H)], 3, :) .+ 255.0 .- layer[(3W * H + 1):(4W * H)]'
        return sum(abs, sum(on_white, four) ./ 4 .- real)
    end
    return argmin(fault, [shifted, cells, fill(middle, 4), fill(blended, 4)])
end

# A file with a line of JSON, which says what is where, and the bytes after it, compressed with gzip. Equal parts are saved once.
function save_parts(file, about, parts)
    places, unique = Dict{Vector{UInt8}, Int}(), Vector{UInt8}[]
    index = Dict(name => get!(() -> (push!(unique, part); length(unique) - 1), places, part) for (name, part) in parts)
    text = JSON.json((; about..., parts = index)) * "\n"
    write(joinpath(OUT, file), transcode(GzipCompressor, [codeunits(text); reduce(vcat, unique)]))
    return
end

include("pieces.jl")

layers, smooths = Dict{String, Vector{UInt8}}(), Dict{String, Vector{String}}()
for d in (2, 3), (plot, draw) in plots(d)
    for name in (:none, :fxaa, :gbaa, :both)
        layers["$d $plot $name"] = layer([outside(d), draw], d, name)
    end
    for (number, sample) in enumerate(samples(draw, d))
        layers["$d $plot sample $number"] = sample
    end
    smooths["$d $plot"] = [String(name) for name in (:fxaa, :gbaa, :both) if
        pixels(MARKS_SMOOTH, scene_of([draw], d); settings(name)...) != pixels(WITHOUT_SMOOTH, scene_of([draw], d); settings(name)...)]
end

const CHECKED = [["lines"], ["lines", "scatter"], ["lines", "mesh", "scatter"], ["heatmap", "mesh", "lines", "scatter", "text", "seelines"], ["fast", "mesh", "lines"],
    ["fast", "seelines", "scatter", "heatmap", "sum"], ["sum", "seescatter", "lines", "text"], ["seemesh", "seelines", "scatter"], ["voxels", "meshscatter", "volume", "seelines", "text"],
    ["text", "heatmap"], ["text"], ["volume", "sum", "lines", "mesh"], first.(plots(3)), setdiff(first.(plots(2)), ["fast"])]
checks = Dict{String, Vector{UInt8}}()
for d in (2, 3), (number, names) in enumerate(CHECKED), name in keys(SETTINGS)
    draws = [draw for (plot, draw) in plots(d) if plot in names]
    checks["$d $number $name"] = UInt8.(vec(pixels(WHOLE, scene_of(draws, d); settings(name)...)[1:3, :]))
end

# From how many pieces on WgpuMakie takes the extra steps for large plots.
many(names...) = NamedTuple(name => getglobal(WHOLE, name) for name in names)
limits = many(:LARGE_LINE, :FEWEST_NEAREST_FIRST, :LARGE, :LARGE_SHORT, :MANY_BALLS)
defaults = NamedTuple(name => WgpuMakie._DEFAULT_CONFIG[name][] for name in (:gbaa, :fxaa, :msaa))
shaders = readdir(joinpath(PKG, "src", "viewer", "shaders"))
commit = try readchomp(`git -C $PKG rev-parse HEAD`) catch; "" end
save_parts("plots.bin", (; width = W, height = H, plots = first.(plots(3)), smooths, limits, defaults, shaders, commit), layers)
save_parts("checks.bin", (; checked = CHECKED), checks)
