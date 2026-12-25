# The second section: a random walk of ten million points as one line, from the whole walk to 36 of its points.
# julia --project=website/scripts website/scripts/line.jl
#
# The points would be a file of 80 MB. So the graphics card of the reader computes them once, with the function `walk`.
include("page.jl")

# ## The walk

# A number from -1 to 1 for each pair of whole numbers.
function chance(a::Int32, b::Int32)
    h = reinterpret(UInt32, a) * 0x9e3779b1 + reinterpret(UInt32, b) * 0x85ebca77 + 0x00000007
    h = (h ⊻ (h >> 15)) * 0x2c1b3c6d
    h = (h ⊻ (h >> 12)) * 0x297a2d39
    h = h ⊻ (h >> 15)
    return Float32(h >> 8) / 8.388608f6 - 1
end
# The value after `k` steps. A sum over all steps before would take a graphics card ten million rounds. This is Paul Lévy's construction, which gives each point by
# itself: the walk begins as a straight line, and in each of 24 levels the middle of each piece moves up or down by chance.
#
#     level 24    ─────────        level 23    ／＼___       …      level 1     all points
#
function height_after(k::Int32)
    sum = 0.0f0
    for level in Int32(1):Int32(24)
        long = Int32(1) << level
        share = Float32(k & (long - Int32(1))) / Float32(long)
        sum += 0.5f0 * sqrt(Float32(long)) * (1 - abs(2share - 1)) * chance(k >> level, level)
    end
    return sum
end
# The page zooms in on this step. The points count from there, where a `Float32` is most precise.
middle_of(many::Int32) = many ÷ Int32(25) * Int32(14)
function walk(now, i)
    k = unsafe_trunc(Int32, i) - Int32(1)
    return (; positions = Point2f(k - middle_of(now.many), height_after(k)))
end
# An animation needs a function for each round. This one has nothing to do.
count_on(now, i) = (; rounds = now.rounds[i] + 1)

# ## The figure

# The page moves the camera and draws the axis: see `line.js`. The scene reaches beyond the figure, for a window of another shape.
const BEYOND = 600
function line_figure((width, height), many)
    figure = Figure(; size = (width, height), figure_padding = 0)
    data = LScene(figure; bbox = box(-BEYOND, -BEYOND, width + 2BEYOND, height + 2BEYOND), show_axis = false, scenekw = (; camera = cam2d!, clear = false))
    plot = scatterlines!(data, fill(Point2f(0), many); color = colorant"#8ea4ff", linewidth = 1.8, markercolor = INK, markersize = 8)
    return figure, plot
end

# A phone has less memory, so its line has two million points. `POINTS=200000` makes a shorter line, for tests on a computer without a graphics card.
for (name, size, many) in (("desktop", (1440, 810), 10_000_000), ("phone", (390, 700), 2_000_000))
    figure, plot = line_figure(size, min(many, parse(Int, get(ENV, "POINTS", string(many)))))
    save_page("random-walk/line-$name", figure, plot => Animation(; elements = count_on, start = walk, state = (; rounds = [0.0f0]), parameters = (; many = Int32(length(plot[1][])))))
end
