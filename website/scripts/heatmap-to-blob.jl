# From the heatmap to a scatter plot, whose markers become a blob: the second part of the section.
# julia --project=website/scripts website/scripts/heatmap-to-blob.jl
#
#     moment     5             5.2                6                7
#     plot       heatmap       markers cover it   scatter plot     blob
#
# This is one figure with an animation. The page sets its parameters while the reader scrolls: see `measurements-to-blob.js`.
include("measurements.jl")
using WgpuMakie: Add, Each

# ## The blob

# The functions of the example, without its figure. Here its markers begin as a scatter plot. That plot has two still pictures, a heatmap and clouds,
# and `scattered` goes from the places of one to those of the other.
const BLOB = readuntil(joinpath(dirname(dirname(@__DIR__)), "examples", "12_blob.jl"), "# ## The figure")
still(now, i) = (ends = now.places[i]; Point3f(ends[1] + now.scattered * (ends[3] - ends[1]), ends[2] + now.scattered * (ends[4] - ends[2]), 0))

# The reader chooses how many markers there are. The others are far away and don't act on the rest. Neighbors in the scatter plot follow each other in
# the arrays, so the ones that show must be spread evenly over any few markers in a row: multiples of the golden ratio, without their whole part, are.
# A marker that comes back begins at the place of another.
const AWAY = Point3f(1.0f6, 0, 0)
shows(now, i) = Float32((i % UInt32 * 0x9e3779b1) >> 8) / 2.0f0^24 < now.count / length(now.positions)
is_away(place) = place[1] > 1.0f5
function begins(now, i)
    now.pull > 0.5f0 && return still(now, i)
    return now.positions[clamp(unsafe_trunc(Int32, random(i, now.clock[1], 7ONE) * length(now.positions)), ONE, length(now.positions) % Int32)]
end

# The page can ask for shorter steps, and for more of them each second: `step` is the length of a step in sixtieths of a second. The numbers of the
# example are for a step of 1. What a step leaves of something is a power of `step`, and a random movement grows with its square root.
left(now, share) = max(1.0f0 - share, 1.0f-9)^now.step
part_of(now, share) = 1.0f0 - left(now, share)
const CHANGES = (
    "now.places[i] - place" => "still(now, i) - place",
    "velocity += now.thickness * min(5 * density, 1.0f0) *" => "velocity += part_of(now, now.thickness * min(5 * density, 1.0f0)) *",
    "velocity -= now.pressure *" => "velocity -= now.step * now.pressure *",
    "velocity -= now.gravity *" => "velocity -= now.step * now.gravity *",
    "velocity += now.strength *" => "velocity += now.step * now.strength *",
    "velocity += now.current *" => "velocity += now.step * now.current *",
    "velocity += 0.3f0 * exp(-sum(abs2, place - now.pointer) / 0.05f0) *" => "velocity += part_of(now, 0.3f0 * exp(-sum(abs2, place - now.pointer) / 0.05f0)) *",
    "velocity *= 0.96f0" => "velocity *= left(now, 0.04f0)",
    "velocity *= now.alive * (1 - now.pull)" => "velocity *= left(now, 1 - now.alive * (1 - now.pull))",
    "place += velocity + (0.004f0" => "place += now.step * velocity + sqrt(now.step) * (0.004f0",
    "place += now.pull *" => "place += part_of(now, now.pull) *",
    "at_rest = length(now.positions) *" => "at_rest = now.count *",
    "is_inside = all(ONE .<= cell .<= SIDE)" => "is_inside = !is_away(place) && all(ONE .<= cell .<= SIDE)",
    "place, velocity, time = now.positions[i], now.velocity[i], now.clock[1] / 60\n" => """place, velocity, time = now.positions[i], now.velocity[i], now.clock[1] / 60
    shows(now, i) || return (; positions = AWAY, velocity = Vec3f(0))
    if is_away(place)
        place = begins(now, i)
        is_away(place) && return (; positions = AWAY, velocity = Vec3f(0))
    end
""")
foreach(((old, _),) -> (@assert count(old, BLOB) == 1 old), CHANGES)
include_string(@__MODULE__, replace(BLOB, CHANGES...), "blob")

# The clock has a second entry: how far the blob glows, from 0 to 1. It begins when the markers are free, takes three seconds, and goes back when they return.
count_on(now, i) = (; clock = i == ONE ? now.clock[i] + now.step : clamp(now.clock[i] + now.step * (now.alive > 0.5f0 ? 1.0f0 / 180 : -1.0f0 / 30), 0.0f0, 1.0f0))

# A marker begins with its color from the scatter plot. From there it goes to a color that shows the light on it, and what moves fast glows. The surface is
# where the density changes most, and the light comes from the upper left of the camera, whose directions are `right` and `up`.
function shine(now, i)
    values = now.values[i]
    own = values[2]
    slope = look(now, now.positions[i])[2]
    steep = length_of(slope)
    surface = clamp(6 * steep - 0.2f0, 0.0f0, 1.0f0)
    right, up = now.right, now.up
    back = Vec3f(right[2] * up[3] - right[3] * up[2], right[3] * up[1] - right[1] * up[3], right[1] * up[2] - right[2] * up[1])
    light_from = -0.5f0 * right + 0.6f0 * up + 0.62f0 * back
    facing = max(-sum(slope .* light_from) / (steep + 0.001f0), 0.0f0)
    light = clamp(0.12f0 + surface * (0.05f0 + 0.75f0 * facing^2) + 10 * length_of(now.velocity[i]), 0.0f0, 1.0f0)
    glows = now.clock[2]^2 * (3 - 2 * now.clock[2])
    color = now.color[i] + part_of(now, 0.12f0 * now.alive) * (own + glows * (2 * light - 1 - own) - now.color[i])
    color += part_of(now, now.pull) * (values[1] + now.scattered * (own - values[1]) - color)
    return (; color)
end

# ## The markers of the scatter plot

# Each hill and each hollow of the function has a cloud of markers. A marker also has a place in the heatmap, most often near its cloud.
nearness(cloud, x, y) = ((a, b, h, w) = cloud; abs(h) * exp(-((x - a)^2 + (y - b)^2) / (5 * w * w)) + 0.002f0)
nearness(x, y) = sum(cloud -> nearness(cloud, x, y), HILLS)
# A cloud with the share of all markers that comes before it, and that up to its end. These shares make the places in the heatmap even.
const CLOUDS = let xs = range(-2, 2, 401), ys = range(-1, 1, 201)
    ends = cumsum([sum(nearness(cloud, x, y) / nearness(x, y) for x in xs, y in ys) / length(xs) / length(ys) for cloud in HILLS])
    ntuple(k -> Vec{6, Float32}(HILLS[k]..., k == 1 ? 0 : ends[k - 1], k == 8 ? 2 : ends[k]), Val(8))
end
# The markers of a cloud follow each other in rings and sectors, because the graphics card draws neighbors faster when they come one after the other.
const RINGS, SECTORS = Int32(24), Int32(32)
function place_marker(now, i)
    share = (i - 0.5f0) / length(now.positions)
    a, b, h, w, first, last = sum(cloud -> (cloud[5] <= share < cloud[6]) * cloud, CLOUDS)
    cell = clamp(unsafe_trunc(Int32, (share - first) / (min(last, 1.0f0) - first) * RINGS * SECTORS), Int32(0), RINGS * SECTORS - ONE)
    ring, sector = cell ÷ SECTORS, cell % SECTORS
    x = y = 0.0f0
    for try_ in ONE:Int32(20)
        ## A place outside of the plot is drawn again, anywhere in the cloud.
        across, around = random(i, 1.0f0, 2try_), random(i, 1.0f0, 2try_ + ONE)
        try_ == 1 && ((across, around) = ((ring + across) / RINGS, (sector + around) / SECTORS))
        far = 0.5f0 * w * sqrt(-2 * log(max(1 - across, 1.0f-6)))
        x, y = a + far * cospi(2 * around), b + far * sinpi(2 * around)
        abs(x) <= 2 && abs(y) <= 1 && break
    end
    u = v = 0.0f0
    for try_ in ONE:Int32(60)
        u, v = 4 * random(i, 2.0f0, 3try_) - 2, 2 * random(i, 2.0f0, 3try_ + ONE) - 1
        random(i, 2.0f0, 3try_ + 2ONE) * nearness(u, v) < nearness((a, b, h, w), u, v) && break
    end
    near = exp(-((x - a)^2 + (y - b)^2) / (0.78f0 * w * w))
    value = height(u, v)
    second = (h > 0 ? 0.1f0 : -0.45f0) + 0.7f0 * h * near * (h > 0 ? 1.0f0 : 0.4f0) + 0.1f0 * random(i, 3.0f0, ONE)
    return (; positions = Point3f(u, v, 0), places = Vec4f(u, v, x, y), values = Vec2f(value, second), color = value, velocity = Vec3f(0))
end
empty_grid(now, x, y, z) = (; grid = Vec4f(0))

# ## The figure

function blob_figure(screen, many)
    figure = Figure(; size = screen.size, figure_padding = 0, fontsize = screen.fontsize)
    scene = space!(figure, screen, camera(screen, 5))
    xs, ys = range(-2, 2, 160), range(-1, 1, 80)
    below = heatmap!(scene, xs, ys, [Float32(height(x, y)) for x in xs, y in ys]; colormap = COLORMAP, colorrange = (-1, 1), interpolate = true)
    translate!(below, 0, 0, -0.01)
    plot = scatter!(scene, fill(Point3f(0), many); color = zeros(Float32, many), colormap = COLORMAP, colorrange = (-1, 1), markersize = 1, marker = Rect)
    axis = Axis(figure; bbox = box(screen.top...), limits = (-2, 2, 0, 10), xlabel = "Value", ylabel = "Time (s)")
    blob = Animation(;
        elements = (count_on, empty_cells, Each(:positions, join_cell), smooth_x, smooth_y, smooth_z, move, shine), start = (place_marker, empty_cells, empty_grid),
        state = (; places = fill(Vec4f(0), many), values = fill(Vec2f(0), many), velocity = zeros(Vec3f, many), clock = [0.0f0, 0.0f0],
            found = fill(ntuple(_ -> Int32(0), 4), SIDE, SIDE, SIDE), grid = zeros(Vec4f, SIDE, SIDE, SIDE)),
        parameters = (; pointer = Vec3f(9), push = Vec3f(0), alive = 0.0, step = 1.0, pull = 1.0, scattered = 0.0, right = Vec3f(1, 0, 0), up = Vec3f(0, 1, 0), count = 0.4 * many,
            thickness = 0.35, pressure = 0.016, gravity = 0.0005, strength = 0.002, current = 0.0001))
    return figure, (plot => blob, below => fades(), axis => fades())
end

# A phone or a tablet gets fewer markers. `narrow` is for a narrow window on a computer.
# For a computer without a graphics card, `MARKERS` asks for fewer.
for (name, screen, many) in (("desktop", SCREENS.desktop, 1_000_000), ("tablet", SCREENS.desktop, 300_000), ("phone", SCREENS.phone, 300_000), ("narrow", SCREENS.phone, 1_000_000))
    figure, ways = blob_figure(screen, min(many, parse(Int, get(ENV, "MARKERS", string(many)))))
    save_page("measurements-to-blob/heatmap-to-blob-$name", figure, ways...)
end
