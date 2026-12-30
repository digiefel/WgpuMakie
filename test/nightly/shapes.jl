# Large lines and markers. How long a frame takes depends on where the points lie: a line that runs from left to right needs few of its points, one that runs all
# over the plot needs all of them. So each kind of plot is drawn with points of several shapes.
using Random

scaled(v) = ((low, high) = extrema(v); (v .- low) ./ (high - low))
walk(random, n) = scaled(cumsum(randn(random, Float32, n)))
# The place in a sweep of the voltage: up and down again, `count` times.
sweep(n, count) = mod.(range(0.0, count; length = n), 1)

# Each function gives the x and y of `n` points, from 0 to 1.
const SHAPES = (
    "a noisy wave" => (random, n) -> (x = range(0.0f0, 1.0f0; length = n); (x, 0.5f0 .+ 0.3f0 .* sin.(20 .* x) .+ 0.03f0 .* randn(random, Float32, n))),
    "a noisy wave from bottom to top" => (random, n) -> (y = range(0.0f0, 1.0f0; length = n); (0.5f0 .+ 0.3f0 .* sin.(20 .* y) .+ 0.03f0 .* randn(random, Float32, n), y)),
    "a random walk in x and y" => (random, n) -> (walk(random, n), walk(random, n)),
    "a random walk with gaps" => (random, n) -> (x = walk(random, n); y = walk(random, n); y[10:10:end] .= NaN32; (x, y)),
    "1,000 turns of an ellipse" => (random, n) -> (t = range(0.0, 2000pi; length = n); (Float32.(0.5 .+ 0.45 .* cos.(t)), Float32.(0.5 .+ 0.45 .* sin.(1.0007 .* t)))),
    "100 sweeps of a hysteresis" => function (random, n)
        phase = sweep(n, 100)
        voltage = 4 .* abs.(phase .- 0.5) .- 1
        current = tanh.(5 .* (voltage .- 0.3 .* sign.(phase .- 0.5))) .+ 0.02 .* randn(random, n)
        return Float32.(0.5 .+ 0.45 .* voltage), Float32.(0.5 .+ 0.4 .* current)
    end,
    "nearly all points in one place" => (random, n) -> (0.5f0 .+ 0.01f0 .* randn(random, Float32, n), 0.5f0 .+ 0.01f0 .* randn(random, Float32, n)),
    "points anywhere" => (random, n) -> (rand(random, Float32, n), rand(random, Float32, n)),
)
function points(shape, n, seed, dimensions)
    random = Xoshiro(seed)
    x, y = Dict(SHAPES)[shape](random, n)
    return dimensions == 2 ? Point2f.(x, y) : Point3f.(x, y, walk(random, n))
end

"""
A plot of `count` times `n` points: `plot!` is a function of Makie, and `look` its settings. In each step, the axis pans, a 3D scene turns, and with `new_points`
the plot gets other points.
"""
function large(plot!, shape, (count, n); dimensions = 2, zoomed = false, new_points = false, look...)
    settings = join(("$name = $(name == :color ? "another for each point" : value)" for (name, value) in pairs(look)), ", ")
    size = "$(count == 1 ? "" : "$count x ")$(n ÷ 1_000_000) million points"
    name = join(filter(!isempty, ["$(nameof(plot!)) in $(dimensions)D", shape, size, settings, zoomed ? "zoomed in" : "", new_points ? "new points in each frame" : ""]), ", ")
    return name => function ()
        figure = Figure(size = (1512, 860))
        axis = dimensions == 2 ? Axis(figure[1, 1]; limits = (0, 1, 0, 1)) : LScene(figure[1, 1])
        plots = map(1:count) do i
            color = haskey(look, :color) ? range(0.0f0, 1.0f0; length = n) : Makie.wong_colors()[mod1(i, 7)]
            plot!(axis, points(shape, n, i, dimensions); look..., color)
        end
        others = new_points ? [points(shape, n, seed, dimensions) for seed in 2:3] : []
        function step!(i)
            new_points && return Makie.update!(only(plots); arg1 = others[1 + i % 2])
            dimensions == 3 && return rotate_cam!(axis.scene, Vec3d(0, 0.003, 0))
            zoomed ? limits!(axis, 0.3 + 0.00005i, 0.31 + 0.00005i, 0.5, 0.51) : limits!(axis, 0.0005i, 0.95 + 0.0005i, 0.0005i, 0.95 + 0.0005i)
        end
        return figure, step!
    end
end

const ONE, TEN = (1, 10_000_000), (10, 1_000_000)
# A line between points anywhere covers the plot thousands of times, which takes a second with a million points already.
const LINES = filter(!=("points anywhere"), first.(SHAPES))
const LARGE_LINES = [
    [large(lines!, shape, size) for shape in LINES for size in (ONE, TEN)]
    [large(lines!, shape, (1, 3_000_000)) for shape in LINES]
    [large(lines!, shape, ONE; zoomed = true) for shape in LINES if shape != "nearly all points in one place"]
    [large(lines!, shape, ONE; new_points = true) for shape in ("a noisy wave", "a random walk in x and y")]
]
const OTHER_LINES = [
    [large(lines!, shape, size; look...) for look in ((; color = :each), (; alpha = 0.5), (; linestyle = :dash)) for shape in LINES[[1, 3, 6]] for size in (ONE, TEN)]
    [large(lines!, shape, size; dimensions = 3) for shape in LINES[[1, 3, 5]] for size in (ONE, TEN)]
    [large(linesegments!, shape, size) for shape in LINES[[1, 3]] for size in (ONE, TEN)]
]
const MARKED = first.(SHAPES)[[1, 3, 7, 8]]
const LARGE_MARKERS = [large(scatter!, shape, size; look...) for look in ((;), (; alpha = 0.5), (; color = :each)) for shape in MARKED for size in (ONE, TEN)]
const LARGE_MARKERS_IN_SPACE = [
    large(scatter!, shape, size; dimensions = 3, look...) for look in ((;), (; alpha = 0.5), (; alpha = 0.5, transparency = true), (; color = :each)) for shape in MARKED[2:4] for size in (ONE, TEN)
]
