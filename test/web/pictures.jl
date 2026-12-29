# Write a few figures for `check.mjs`, which draws them in a browser: the description of each figure, what changed after a
# step, and the pictures that the desktop host draws, as bytes with red, green, blue and alpha for each pixel. For a
# transition, write the descriptions of its two figures and pictures of moments between them.
#
#     julia --project=test/web test/web/pictures.jl <folder>
using WgpuMakie, WebGPU, Random
using WgpuMakie: Animation, Description, Desktop, Shader, Transition, describe, describe!, play!, with_arrays

const FOLDER = mkpath(ARGS[1])
const DEVICE = Desktop.device()

function lines_and_letters()
    fig = Figure(size = (400, 300))
    ax = Axis(fig[1, 1]; title = "Dashes and letters", xlabel = "time (s)")
    x = 0:0.05:10
    y = Observable(sin.(x))
    lines!(ax, x, y; linestyle = :dash, linewidth = 3, label = "a wave")
    band!(ax, x, sin.(x) .- 0.3, sin.(x) .+ 0.3; color = (:orange, 0.4))
    scatter!(ax, x[1:10:end], cos.(x[1:10:end]); marker = :star5, markersize = 20, color = x[1:10:end], strokewidth = 1)
    axislegend(ax)
    return fig, () -> (y[] = 0.5 .* sin.(x); ylims!(ax, -1, 1))
end
function pictures_and_points()
    random = Xoshiro(1)
    fig = Figure(size = (400, 300))
    heatmap!(Axis(fig[1, 1]), rand(random, 20, 20))
    ax = Axis(fig[1, 2])
    points = Observable(rand(random, Point2f, 500))
    scatter!(ax, points; color = rand(random, 500))
    return fig, () -> (points[] = rand(random, Point2f, 500); hidespines!(ax))
end
# Light, one mesh at many places, see-through plots, a volume and voxels.
function depths()
    fig = Figure(size = (400, 300))
    r = range(-1, 1; length = 16)
    heights = Observable([sin(3x) * cos(3y) / 3 for x in r, y in r])
    ax = Axis3(fig[1, 1])
    surface!(ax, r, r, heights)
    mesh!(ax, Sphere(Point3f(0, 0, 0.5), 0.3f0); color = (:red, 0.5), transparency = true)
    ## A browser allows 8 arrays for the corners of a plot, so these markers differ in all that they can.
    scatter!(ax, [Point3f(x, -x, 0.8) for x in r]; color = 1:16, markersize = range(6, 20; length = 16), rotation = range(0, 3; length = 16), marker = :hexagon)
    meshscatter!(LScene(fig[1, 2]; show_axis = false), [Point3f(i, j, 0) for i in 1:3 for j in 1:3]; color = 1:9, markersize = 0.4)
    values = [Float32(exp(-3(x^2 + y^2 + z^2))) for x in r, y in r, z in r]
    volume!(LScene(fig[2, 1]; show_axis = false), -1 .. 1, -1 .. 1, -1 .. 1, values; algorithm = :absorption, absorption = 4.0f0)
    voxels!(LScene(fig[2, 2]; show_axis = false), -1 .. 1, -1 .. 1, -1 .. 1, [v > 0.3 ? v : NaN32 for v in values]; gap = 0.1)
    return fig, () -> (heights[] = -heights[])
end

# Plots in space that something shows through, whose pieces the graphics card sorts together, a box whose color is mixed without an order,
# and a plot so dense that it leaves out the hidden ones.
function sorted_by_depth()
    random = Xoshiro(1)
    fig = Figure(size = (400, 300))
    ax = LScene(fig[1, 1]; show_axis = false)
    places(count) = rand(random, Point3f, count) .- Point3f(0.5)
    ## A browser allows 8 arrays for the corners of a plot, so these markers differ in all that they can.
    scatter!(ax, places(500); color = 1:500, colormap = (:viridis, 0.5), markersize = range(6, 20; length = 500), rotation = range(0, 3; length = 500), marker = :hexagon)
    linesegments!(ax, places(100); color = 1:100, colormap = (:plasma, 0.5), linewidth = range(2, 8; length = 100))
    meshscatter!(ax, places(50); color = 1:50, colormap = (:viridis, 0.5), markersize = range(0.02, 0.1; length = 50))
    mesh!(ax, Sphere(Point3f(0), 0.4f0); color = (:red, 0.3))
    mesh!(ax, Rect3f(Point3f(-0.2), Vec3f(0.6)); color = (:blue, 0.3), transparency = true)
    dense = LScene(fig[1, 2]; show_axis = false)
    points = randn(random, Point3f, 30_000) ./ 2
    scatter!(dense, points; color = first.(points), colormap = (:viridis, 0.4), markersize = 10)
    return fig, () -> foreach(ax -> Makie.rotate_cam!(ax.scene, 0.0, 2.0, 0.0), (ax, dense))
end

# So many markers that the hidden ones are left out, a line that is drawn with fewer points, and one with transparency that is drawn from its end on.
function large_plots()
    random = Xoshiro(1)
    fig = Figure(size = (400, 300))
    ax = Axis(fig[1, 1])
    lines!(ax, range(-3, 3; length = 100_000), randn(random, 100_000); linewidth = 2)
    lines!(ax, range(-3, 3; length = 30_000), 1 .+ randn(random, 30_000) ./ 2; color = (:orange, 0.4), linestyle = :dash, linewidth = 3)
    ## Markers beside each other have nearly the same color, so their edges look the same with any graphics driver.
    points = randn(random, Point2f, 260_000) ./ 2
    scatter!(ax, points; color = first.(points), marker = Rect, markersize = 4)
    return fig, () -> limits!(ax, -1, 2, -2, 1)
end

# So many spheres that they are drawn without triangles, once also with something that shows through them.
function spheres()
    fig = Figure(size = (400, 300))
    axes = map((1, 0.5)) do alpha
        ax = LScene(fig[1, alpha == 1 ? 1 : 2])
        meshscatter!(ax, randn(Xoshiro(1), Point3f, 10_000) ./ 2; color = 1:10_000, colormap = (:viridis, alpha), markersize = 0.05)
        return ax
    end
    return fig, () -> foreach(ax -> Makie.rotate_cam!(ax.scene, 0.0, 0.7, 0.0), axes)
end

# So many small markers that a computation writes them into the picture, with some that are too large for it.
function fast_pixels()
    fig = Figure(size = (400, 300))
    points = randn(Xoshiro(1), Point3f, 300_000)
    ax = LScene(fig[1, 1])
    scatter!(ax, points; color = last.(points), marker = Makie.FastPixel(), markersize = 0.1, markerspace = :data)
    mesh!(ax, Rect3f(Vec3f(-1), Vec3f(3)); color = :orange)
    return fig, () -> Makie.rotate_cam!(ax.scene, 0.0, 0.7, 0.0)
end

# Markers of 10 pixels. They are drawn as pixels only in a plot of millions, and most of these are at one place to keep the drawing short.
function large_fast_pixels()
    fig = Figure(size = (400, 300))
    points = fill(Point2f(0), 4_000_000)
    points[(end - 2999):end] = randn(Xoshiro(1), Point2f, 3000)
    scatter(fig[1, 1], points; color = first.(points), marker = Makie.FastPixel(), markersize = 5)
    return fig, () -> limits!(fig.content[1], -1, 1, -1, 1)
end

# Where the messages of a description end, and its arrays begin.
messages(bytes) = 4 + Int(only(reinterpret(UInt32, bytes[1:4])))

# Each figure with the default settings, some with lines and markers that find their own edges, and with four samples in each pixel those that read the depths of others.
figures = [figure => (;) for figure in (lines_and_letters, pictures_and_points, depths, sorted_by_depth, large_plots, spheres, fast_pixels, large_fast_pixels)]
with_samples = [figure => (; gbaa = false, fxaa = false, msaa = true) for figure in (lines_and_letters, depths, sorted_by_depth, large_plots)]
with_edges = [figure => (; gbaa = true) for figure in (lines_and_letters, depths)]
for (figure, smoothing) in [figures; with_edges; with_samples]
    name = isempty(smoothing) ? "$figure" : haskey(smoothing, :msaa) ? "msaa_$figure" : "gbaa_$figure"
    fig, change! = figure()
    description, picture = Description(; smoothing...), Desktop.Picture(DEVICE, 2 .* widths(viewport(fig.scene)[])...)
    drawing = Desktop.Figure(DEVICE, picture)
    for step in 0:1
        step == 1 && change!()
        bytes = with_arrays(describe!(description, fig), description.new_arrays)
        write(joinpath(FOLDER, "$name-$step.description"), bytes)
        Desktop.tell!(drawing, bytes, description.new_arrays; last = messages(bytes))
        Desktop.draw!(drawing, picture, 2)
        write(joinpath(FOLDER, "$name-$step.pixels"), Desktop.pixels(picture))
    end
end

# Give a drawing a whole description, as a browser reads it: the arrays follow the messages, each with its number and its length.
function tell_all!(drawing, bytes, state)
    arrays, at = Dict{UInt32, Vector{UInt8}}(), messages(bytes)
    while at < length(bytes)
        number, count = reinterpret(UInt32, bytes[(at + 1):(at + 8)])
        arrays[number] = bytes[(at + 9):(at + 8 + count)]
        at += 8 + count
    end
    Desktop.tell!(drawing, bytes, arrays; state, last = messages(bytes))
    return
end

# A line with other limits, a title that melts, a label that is written, and a band that appears.
function transition()
    first, second = Figure(size = (400, 300)), Figure(size = (400, 300))
    x = 0:0.1:10
    ax = Axis(first[1, 1]; title = "Free pendulum")
    lines!(ax, x, sin.(x))
    ax = Axis(second[1, 1]; title = "Damped oscillation", xlabel = "time (s)", titlesize = 24)
    lines!(ax, x, 2 .* sin.(x) .* exp.(-x ./ 5); color = :red, linewidth = 4)
    band!(ax, x, zero(x), exp.(-x); color = (:green, 0.3))
    return first, second
end

# Markers that pass above the straight way while their pixels flash, and a line whose points come from below.
function lifted(before, after, moment, i)
    straight = (1 - moment) * before.positions[i] + moment * after.positions[i]
    return (; positions = straight + Vec3f(0, after.height * sinpi(moment), 0))
end
flash(now, moment, i) = (light = max(1 - sum(abs2, now.within), 0) * sinpi(moment); Vec4f(now.color[1] + light, now.color[2] + light, now.color[3], now.color[4]))
rise(before, after, moment, i) = (; positions = after.positions[i] - Vec3f(0, (1 - moment) * (1 - before.presence[i]), 0), presence = 1.0f0)
function functions()
    first, second = Figure(size = (400, 300)), Figure(size = (400, 300))
    x = 0:0.5:10
    scatter!(Axis(first[1, 1]), x, sin.(x); markersize = 20, color = x)
    ax = Axis(second[1, 1]; limits = (0, 10, 0, 100))
    dots = scatter!(ax, x, x .^ 2; markersize = 20, color = x)
    line = lines!(ax, x, 10 .* x; linewidth = 4)
    return first, second, Shader(dots => Transition(elements = lifted, pixels = flash, parameters = (; height = 0.4)), line => Transition(elements = rise))
end

for (name, (first, second, shaders...)) in ("transition" => transition(), "functions" => functions())
    moments, picture = (0.2, 0.45, 0.8), Desktop.Picture(DEVICE, 2 .* widths(viewport(first.scene)[])...)
    drawing = Desktop.Figure(DEVICE, picture)
    for (state, fig, shader) in ((1, first, ()), (2, second, shaders))
        bytes = describe(fig, shader...)
        write(joinpath(FOLDER, "$name-$state.state"), bytes)
        tell_all!(drawing, bytes, state)
    end
    write(joinpath(FOLDER, "$name.json"), "{\"moments\": [$(join(moments, ", "))]}")
    for (step, moment) in enumerate(moments)
        Desktop.draw_between!(drawing, picture, 1, 2, moment, 2)
        write(joinpath(FOLDER, "$name-$(step - 1).pixels"), Desktop.pixels(picture))
    end
end

# Points that a shader moves in steps, from first values that another one computes. Another shader colors them by their height.
scatter_evenly(now, i) = (; positions = Point2f(((i - 1) % 400) / 400.0f0, ((i - 1) ÷ 400) / 250.0f0))
function move(now, i)
    x, y = now.positions[i]
    return (; positions = Point2f(mod(x + now.velocity[1] * (0.5f0 + y), 1), mod(y + now.velocity[2] * (0.5f0 + x), 1)))
end
color_by_height(now, i) = (; color = now.positions[i][2])
let picture = Desktop.Picture(DEVICE, 800, 600), times = (0, 1 / 60, 0.1, 0.3)
    fig = Figure(size = (400, 300))
    plot = scatter!(Axis(fig[1, 1]; limits = (0, 1, 0, 1)), zeros(Point2f, 100_000); color = zeros(Float32, 100_000), colorrange = (0, 1), markersize = 2)
    play!(fig, Animation(elements = (move, color_by_height), start = (scatter_evenly, color_by_height), parameters = (; velocity = Vec2f(0.01, 0.003))))
    description, drawing = Description(), Desktop.Figure(DEVICE, picture)
    bytes = with_arrays(describe!(description, fig), description.new_arrays)
    write(joinpath(FOLDER, "animation-0.description"), bytes)
    write(joinpath(FOLDER, "animation.json"), "{\"times\": [$(join(times, ", "))]}")
    Desktop.tell!(drawing, bytes, description.new_arrays; last = messages(bytes))
    for (step, time) in enumerate(times)
        Desktop.draw_now!(drawing, picture, time, 2)
        write(joinpath(FOLDER, "animation-$(step - 1).pixels"), Desktop.pixels(picture))
    end
end

# Pixels whose colors a function computes, in each kind of shader, while the time passes.
waves(now, i) = Vec4f(now.color[1], now.color[2] * (0.5f0 + 0.5f0 * sin(20 * now.place[1] + now.speed * now.time)), now.color[3], now.color[4])
let fig = depths()[1], times = (0, 0.5), picture = Desktop.Picture(DEVICE, 800, 600)
    speed = Observable(1.0)
    animation = Animation(pixels = waves, parameters = (; speed))
    play!(fig, animation)
    ## The browser reads the figure with another speed, and then sets this one itself.
    description = Description()
    write(joinpath(FOLDER, "pixels-0.description"), with_arrays(describe!(description, fig), description.new_arrays))
    plots = [plot.number for plot in values(description.plots) if plot.number > 0]
    write(joinpath(FOLDER, "pixels.json"), "{\"times\": [$(join(times, ", "))], \"plots\": [$(join(plots, ", "))], \"parameters\": [$(reinterpret(UInt32, 3.0f0))]}")
    speed[] = 3.0
    description, drawing = Description(), Desktop.Figure(DEVICE, picture)
    bytes = with_arrays(describe!(description, fig), description.new_arrays)
    Desktop.tell!(drawing, bytes, description.new_arrays; last = messages(bytes))
    for (step, time) in enumerate(times)
        Desktop.draw_now!(drawing, picture, time, 2)
        write(joinpath(FOLDER, "pixels-$(step - 1).pixels"), Desktop.pixels(picture))
    end
end
