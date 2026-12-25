# Write a few figures for `check.mjs`, which draws them in a web page: the description of each figure, what changed after a
# step, and the pictures that the desktop host draws, as bytes with red, green, blue and alpha for each pixel. For a
# transition, write the descriptions of its two figures and pictures of moments between them.
#
#     julia --project=. test/web/pictures.jl <folder>
using WgpuMakie, Random
using WgpuMakie: Description, with_arrays, describe!, Desktop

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
    meshscatter!(LScene(fig[1, 2]; show_axis = false), [Point3f(i, j, 0) for i in 1:3 for j in 1:3]; color = 1:9, markersize = 0.4)
    values = [Float32(exp(-3(x^2 + y^2 + z^2))) for x in r, y in r, z in r]
    volume!(LScene(fig[2, 1]; show_axis = false), -1 .. 1, -1 .. 1, -1 .. 1, values; algorithm = :absorption, absorption = 4.0f0)
    voxels!(LScene(fig[2, 2]; show_axis = false), -1 .. 1, -1 .. 1, -1 .. 1, [v > 0.3 ? v : NaN32 for v in values]; gap = 0.1)
    return fig, () -> (heights[] = -heights[])
end

# So many markers that the hidden ones are left out, and a line that is drawn with fewer points.
function large_plots()
    random = Xoshiro(1)
    fig = Figure(size = (400, 300))
    ax = Axis(fig[1, 1])
    lines!(ax, range(-3, 3; length = 100_000), randn(random, 100_000); linewidth = 2)
    ## Markers beside each other have nearly the same color, so their edges look the same with any graphics driver.
    points = randn(random, Point2f, 260_000) ./ 2
    scatter!(ax, points; color = first.(points), markersize = 4)
    return fig, () -> limits!(ax, -1, 2, -2, 1)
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

for figure in (lines_and_letters, pictures_and_points, depths, large_plots, fast_pixels, large_fast_pixels)
    fig, change! = figure()
    description, picture = Description(), Desktop.Picture(DEVICE, 2 .* widths(viewport(fig.scene)[])...)
    drawing = Desktop.Figure(DEVICE, picture)
    for step in 0:1
        step == 1 && change!()
        bytes = with_arrays(describe!(description, fig), description.new_arrays)
        write(joinpath(FOLDER, "$figure-$step.description"), bytes)
        Desktop.tell!(drawing, bytes, description.new_arrays; last = messages(bytes))
        Desktop.draw!(drawing, picture, 2)
        write(joinpath(FOLDER, "$figure-$step.pixels"), Desktop.pixels(picture))
    end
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

let (first, second) = transition(), moments = (0.2, 0.45, 0.8), picture = Desktop.Picture(DEVICE, 2 .* widths(viewport(first.scene)[])...)
    drawing = Desktop.Figure(DEVICE, picture)
    for (state, fig) in enumerate((first, second))
        description = Description(; transitions = true)
        bytes = with_arrays(describe!(description, fig), description.new_arrays)
        write(joinpath(FOLDER, "transition-$state.state"), bytes)
        Desktop.tell!(drawing, bytes, description.new_arrays; state, last = messages(bytes))
    end
    write(joinpath(FOLDER, "transition.json"), "{\"moments\": [$(join(moments, ", "))]}")
    for (step, moment) in enumerate(moments)
        Desktop.draw_between!(drawing, picture, 1, 2, moment, 2)
        write(joinpath(FOLDER, "transition-$(step - 1).pixels"), Desktop.pixels(picture))
    end
end

# Points that a shader moves in steps, from first values that another one computes. Another shader colors them by their height.
let picture = Desktop.Picture(DEVICE, 800, 600), times = (0, 1 / 60, 0.1, 0.3)
    fig = Figure(size = (400, 300))
    plot = scatter!(Axis(fig[1, 1]; limits = (0, 1, 0, 1)), zeros(Point2f, 100_000); color = zeros(Float32, 100_000), colorrange = (0, 1), markersize = 2)
    text(position, body) = """
    @group(0) @binding(0) var<uniform> parameters: array<vec4<u32>, 1>;
    @group(0) @binding(1) var<storage, read> positions: array<vec2<f32>>;
    @group(0) @binding(2) var<storage, read_write> next: array<$position>;
    @compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3<u32>) {
      let i = id.x + 65536u * id.y;
      if (i < parameters[0].z) { next[i] = $body; }
    }"""
    velocity = "bitcast<vec2<f32>>(parameters[0].xy)"
    scatter = WgpuMakie.Shader(replace(text("vec2<f32>", "vec2<f32>(f32(i % 400u) / 400.0, f32(i / 400u) / 250.0)"), r".*var<storage, read> .*\n" => "", "binding(2)" => "binding(1)"), [], [:positions])
    move = WgpuMakie.Shader(text("vec2<f32>", "fract(positions[i] + $velocity * (0.5 + positions[i].yx))"), [:positions], [:positions])
    paint = WgpuMakie.Shader(text("f32", "positions[i].y"), [:positions], [:color])
    WgpuMakie.animate!(plot, move, paint; start = (scatter, paint), parameters = (; velocity = Vec2f(0.01, 0.003)))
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
