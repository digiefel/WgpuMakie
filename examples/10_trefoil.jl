# The animation at the top of the README: the coordinates of a trefoil knot, as three curves over time, become samples, then a plot of z over x, then the
# knot itself. Its 24 strands become small knots, then the rings of a tunnel, and then the name WgpuMakie.
#
# The figure is an ordinary Makie figure, and `record` at the end of this file saves it as `trefoil.mp4`. Each movement is a `play!`: Julia changes the
# figure to its next version, and the graphics card computes all moments between the two. Functions written here in Julia say how the samples and the
# 144,000 markers of the strands get there. WebGPU.jl translates them into shaders, which have only numbers with 32 bits, such as `0.5f0`.
using WgpuMakie, WebGPU, Random
using WgpuMakie: Shader, Shaders, Transition, play!
using .Makie.LaTeXStrings: @L_str

const DARK = true       # false for a white background
const W, H = 760, 320
const STRANDS, STEPS = 24, 6000
const X_BOUND, Z_BOUND = 3.44f0, 1.9f0      # the limits of the x–z plot
const ASPECT = 1.0f0W / H

# ## When each part happens
#
# The animation is a list of moves:
#
#     move       1           2           3                  4                   5
#     curves ────────▶ samples ────────▶ x–z plot ────────▶ line ──────────▶ name ────────▶ curves
#                                                     the camera moves
#
# The last move ends where the first one begins, so the video repeats without a cut.
const FPS = 50
# The pause before each move and the length of the move, in seconds.
const MOVES = [(1.5, 0.9), (0.3, 2.0), (0.3, 0.8), (0.5, 11.9), (0.0, 2.0)]
const SECONDS = sum(sum, MOVES)

# From 0 to 1, where both the speed and its change begin and end at 0.
ease(u) = (u = clamp(u, 0, 1); u^3 * (10 - 15u + 6u^2))

# The camera passes these poses at these times, in seconds from the start of its move, and keeps a smooth speed between them.
const POSES = [
    (0.0, 2.4),    # the x–z plot
    (2.1, 4.5),    # the whole knot in space
    (2.5, 4.66),    # the first two strands leave
    (4.9, 6.25),    # 24 small knots
    (5.5, 7.2),
    (6.7, 8.95),    # the tunnel
    (8.9, 12.44),   # the last ring of the tunnel passes
    (10.1, 13.94),  # the name
    (11.9, 15.1),  # the colors have moved on
]
# A cubic curve through the poses that never goes back (Fritsch and Carlson).
function pose(share)
    seconds = share * MOVES[4][2]
    times, values = first.(POSES), last.(POSES)
    steps = diff(values) ./ diff(times)
    slope(i) = i in (1, length(times)) ? 0.0 : 2steps[i - 1] * steps[i] / (steps[i - 1] + steps[i])
    i = clamp(searchsortedlast(times, seconds), 1, length(times) - 1)
    width = times[i + 1] - times[i]
    u = clamp((seconds - times[i]) / width, 0, 1)
    return (1 + 2u) * (1 - u)^2 * values[i] + u * (1 - u)^2 * width * slope(i) + u^2 * (3 - 2u) * values[i + 1] + u^2 * (u - 1) * width * slope(i + 1)
end
# The camera's first and last pose.
const FIRST_POSE, LAST_POSE = Float32(POSES[1][2]), Float32(POSES[end][2])

# ## Colors

# Colors are in Oklab: a lightness, and two numbers for the hue and how strong it is. Mixed there, the colors between two others look evenly spaced.
function swatch(hex::String)
    n = parse(UInt32, hex; base = 16)
    return swatch((n >> 16) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255)
end
swatch(r, g, b) = swatch(Float32(r), Float32(g), Float32(b))
function swatch(r::Float32, g::Float32, b::Float32)
    linear(c) = c <= 0.04045f0 ? c / 12.92f0 : ((c + 0.055f0) / 1.055f0)^2.4f0
    r, g, b = linear(r), linear(g), linear(b)
    l = (0.4122214708f0r + 0.5363325363f0g + 0.0514459929f0b)^(1 / 3.0f0)
    m = (0.2119034982f0r + 0.6806995451f0g + 0.1073969566f0b)^(1 / 3.0f0)
    s = (0.0883024619f0r + 0.2817188376f0g + 0.6299787005f0b)^(1 / 3.0f0)
    return Vec3f(0.2104542553f0l + 0.793617785f0m - 0.0040720468f0s, 1.9779984951f0l - 2.428592205f0m + 0.4505937099f0s, 0.0259040371f0l + 0.7827717662f0m - 0.808675766f0s)
end
const WHITE = swatch("ffffff")
# The red, green and blue of a color, for the screen.
function shown((L, a, b))
    l, m, s = (L + 0.3963377774f0a + 0.2158037573f0b)^3, (L - 0.1055613458f0a - 0.0638541728f0b)^3, (L - 0.0894841775f0a - 1.291485548f0b)^3
    screen(c) = (c = clamp(c, 0.0f0, 1.0f0); c <= 0.0031308f0 ? 12.92f0c : 1.055f0 * c^(1 / 2.4f0) - 0.055f0)
    return Vec3f(
        screen(4.0767416621f0l - 3.3077115913f0m + 0.2309699292f0s), screen(-1.2684380046f0l + 2.6097574011f0m - 0.3413193965f0s),
        screen(-0.0041960863f0l - 0.7034186147f0m + 1.707614701f0s)
    )
end

mix(a, b, t) = (1 - t) * a + t * b
mix(a::Vec3f, b::Vec3f, t) = (t = Float32(t); (1 - t) * a + t * b)
# Mix two colors that can lie opposite each other, such as blue and orange. Halfway they would be grey, so the strength of the color is kept.
function blend(a::Vec3f, b::Vec3f, t)
    c = mix(a, b, t)
    strength(c) = sqrt(c[2]^2 + c[3]^2)
    more = min(mix(strength(a), strength(b), Float32(t)) / (strength(c) + 1.0f-4), 2.5f0)
    return Vec3f(c[1], more * c[2], more * c[3])
end
# The color at `t`, from 0 to 1, along a row of colors: mix the first color with the second, the result with the third, and so on.
dye(colors, t) = pass(colors[1], Base.tail(colors), clamp(t, 0, 1) * (length(colors) - 1))
pass(color, next, steps) = pass(mix(color, next[1], clamp(steps, 0, 1)), Base.tail(next), steps - 1)
pass(color, ::Tuple{}, steps) = color
# A row of colors: the first for the dark background, the second for the white one.
row(dark, light) = Tuple(swatch.(DARK ? dark : light))
# The colors of x, y and z.
const TRACES = row(("52d8ec", "ff9e59", "ac89ff"), ("007fa5", "d55611", "7140c7"))
# Those of the strands on the knot, of the tunnel and the name, and of the small knots.
const INK = row(("6c49ff", "4f8dff", "2adedc", "aff6ec"), ("3420af", "274fe2", "1484c7", "049983"))
const PRISM = row(
    ("12b7de", "5beed5", "4771ff", "9752f2", "ff4889", "ff8c43", "ffe89d"), ("068979", "038dbc", "2551cf", "692ec1", "bc236f", "ec4b24", "ed9610")
)
const BLUES = row(("6055ef", "368cff", "46e2ed", "b5ffe1"), ("3420a4", "2151ce", "007fbb", "0b9e91"))

# ## The knot and the strands

center(t) = (2sin(2t) + sin(t), cos(t) - 2cos(2t), -sin(3t))

const OPEN, KNOTS = 2.4f0, 1.84f0

function smooth(a, b, t)
    u = clamp((t - a) / (b - a), 0, 1)
    return u * u * (3 - 2u)
end
pulse(a, b, c, d, t) = smooth(a, b, t) * (1 - smooth(c, d, t))
turn(x, y, θ) = (cos(θ) * x - sin(θ) * y, sin(θ) * x + cos(θ) * y)

# A geometric monoline alphabet for the ribbon. The curves are centerlines,
# sampled by arc length so their density is independent of the pen speed.
function lettering(count)
    segments = Tuple{Point2d, Point2d}[]
    cuts = Dict{Int, Tuple{Bool, Bool}}()
    pos = 0.0
    function poly(points...)
        for i in 1:(length(points) - 1)
            a, b = points[i], points[i + 1]
            push!(segments, (Point2d(a[1] + pos, a[2]), Point2d(b[1] + pos, b[2])))
        end
        return
    end
    function arc(x, y, rx, ry, a, b)
        return poly([(x + rx * cospi(t), y + ry * sinpi(t)) for t in range(a, b, length = 100)]...)
    end
    # W
    poly((0, 1.0), (0.22, 0), (0.485, 0.87), (0.75, 0), (0.97, 1.0))
    for i in 1:4
        cuts[i] = (i > 1, i < 4)
    end
    pos += 1.38
    # g
    arc(0, 0.335, 0.302, 0.337, 0, 2)
    poly((0.3, 0.675), (0.3, -0.05))
    arc(0, -0.05, 0.3, 0.29, 0, -0.8)
    pos += 0.57
    # p
    poly((0, -0.34), (0, 0.67))
    arc(0.309, 0.335, 0.31, 0.338, 1, -1)
    pos += 0.83
    # u
    poly((0, 0.678), (0, 0.263))
    arc(0.27, 0.263, 0.27, 0.268, 1, 2)
    poly((0.54, 0.26), (0.54, 0.677))
    pos += 0.82
    # M
    poly((0, 0), (0, 0.995), (0.425, 0.295), (0.85, 0.995), (0.85, 0))
    for i in 1:4
        cuts[length(segments) - 4 + i] = (i > 1, i < 4)
    end
    pos += 1.375
    # a
    arc(0, 0.335, 0.295, 0.337, 0, 2)
    poly((0.295, 0), (0.295, 0.675))
    pos += 0.55
    # k
    poly((0, 1.04), (0, 0))
    poly((0, 0.205), (0.49, 0.68))
    poly((0.197, 0.39), (0.525, -0.015))
    pos += 0.72
    # i
    poly((0, 0), (0, 0.68))
    arc(0, 0.946, 0.038, 0.038, 0, 2)
    pos += 0.515
    # e
    arc(0, 0.335, 0.306, 0.337, -0.225, -2)
    poly((0.36, 0.335), (-0.299, 0.335))
    width = pos + 0.306
    lengths = cumsum([hypot((b - a)...) for (a, b) in segments])
    return map(1:count) do i
        dist = (i - 0.5) * lengths[end] / count
        j = searchsortedfirst(lengths, dist)
        a, b = segments[j]
        dx, dy = (b - a) / hypot((b - a)...)
        x, y = b - (lengths[j] - dist) * Point2d(dx, dy)
        c, d = get(cuts, j, (false, false))
        u = (dist - lengths[j]) / hypot((b - a)...) + 1
        # Flat cuts where two strokes meet at a peak or valley.
        v = (1 - u) * c + u * d
        k = 4.11 / width
        (k * (x - width / 2), k * (y - 0.35), v > 0 ? -dy * (1 - v) - v / dy : -dy, dx * (1 - v))
    end
end

# ## The way of the strands
#
# The functions from here to `unwind` run on the graphics card. Places go from -1 to 1 from the bottom to the top of the figure.

# Strand `m`, from 0 to 23, runs along the knot beside 23 others. Marker `i` of all strands is at the time `t` of the knot, and at the angle `h` around it.
function strand(i)
    j, m = divrem(i - Int32(1), Int32(STRANDS))
    return 2.0f0π * j / STEPS, 2.0f0π * m / STRANDS, m / (STRANDS - 1.0f0) - 0.5f0, m
end

# A point of the knot, moved aside by `width` times the distance of its strand, as the camera sees it. With tilt = π/2 and zero yaw and roll, it is exactly
# at (x, z), and its depth is -y.
function camera(t, h, yaw, tilt, roll, width)
    dx, dy, dz = 4cos(2t) + cos(t), 4sin(2t) - sin(t), -3cos(3t)
    flat = sqrt(dx^2 + dy^2)
    long = sqrt(flat^2 + dz^2)
    v, w = flat / long, dz / long
    u = h + 3t + 0.54f0 * sin(3t)
    r = width * (0.385f0 + 0.035f0 * sin(4h))
    x, y, z = center(t)
    x += r * (-dy / flat * cos(u) - dx / flat * w * sin(u))
    y += r * (dx / flat * cos(u) - dy / flat * w * sin(u))
    z += r * v * sin(u)
    x, y = turn(x, y, yaw)
    y, z = turn(y, z, -tilt)
    x, y = turn(x, y, roll)
    return x, y, z
end

# Slow the rotation as the strands separate, then resume the same orbit.
function artclock(s)
    # Round off both changes of angular velocity over a short interval.
    ramp(x) = x <= -0.18f0 ? 0.0f0 : x >= 0.18f0 ? x : (x + 0.18f0)^2 / 0.72f0
    u = (s - 4.58f0) * 0.63f0
    return s - ramp(u) + ramp(u - KNOTS)
end

# Each strand is a ring of the tunnel. Its *lane* says how near it is: the ring grows by the same factor with each step of the lane, and at `PASSED` all of it is
# outside of the frame. Then it comes from the far end once more, as one of the lines that fill the strokes of the name:
#
#     far end  ·  ○  ◯  ◯  passed ──▶ name, from the far end to its full size
const PASSED, LANES = 2.4f0, 5.1f0       # LANES is the way from the first strand to the last one
const ENTRY, FASTER = 7.52f0, 0.2f0     # from this moment on, the flight gets faster and faster
lane(q, r) = LANES * q - 0.4f0 + (r < ENTRY ? 1.92f0 * (smooth(6.24f0, 8.8f0, r) - 0.5f0) : 1.125f0 * (r - ENTRY) + FASTER * (r - ENTRY)^2)
# When a strand leaves the far end as a part of the name, which is after its ring has passed, and how long it takes to arrive.
returns(q) = 9.5f0 + 1.1f0 * (0.5f0 - q)
const ARRIVAL = 1.5f0

# How much of the way from the axis to the whole figure the strands have gone.
leaving(s) = smooth(OPEN, 4.46f0, artclock(s))

# The place, the depth, the color and the size of a marker when the camera has the pose `s`. `name` is its place in the name.
function shot(s, i, name)
    t, h, q, m = strand(i)
    r = artclock(s)
    width = smooth(OPEN, 4.52f0, r)
    fleet = pulse(4.62f0, 6.15f0, 7.18f0, 8.85f0, s)
    # Rise from the XZ plot. The camera keeps moving as the threads fan out.
    rise = smooth(OPEN, 5.5f0, r)
    swing = smooth(4.01f0, 7.19f0, r)
    yaw = -0.59f0rise + 1.93f0swing
    tilt = π / 2.0f0 - 1.1f0rise + 0.18f0 * sin(1.0f0π * swing)
    roll = 0.16f0 * sin(1.0f0π * rise) - 0.07f0swing
    fan = smooth(4.99f0, 6.9f0, r)
    flight = smooth(5.83f0, 7.4f0, r)
    # Match the labeled view as the camera rises and then the full viewport.
    zoom = Z_BOUND / (Z_BOUND + 2.26f0rise - 0.85f0rise^2)
    field = 1.64f0 / (1.64f0 + 2.52f0rise - 0.85f0rise^2)
    left = leaving(s)
    kx = ASPECT * mix(zoom * (1 - 0.15f0rise) / X_BOUND, field / 3.6f0, left)
    ky = mix(zoom / Z_BOUND, field / 1.64f0, left)
    X, Y, Z = camera(t, h, yaw, tilt, roll, width)
    x, y, z = kx * X, ky * Y, Z

    # Each strand sweeps into its own rotating copy of the trefoil.
    near = min(lane(q, r), PASSED)
    phase = 0.52f0 + 1.34f0 * smooth(5.58f0, 8.92f0, r) + 0.87f0 * (r - 6.88f0)
    radius = mix(0.236f0 + q * 0.154f0, 0.395f0 * exp(near), flight)
    θ = mix(phase + q * (2.49f0 + 0.93f0 * sin(1.86f0r)), phase + 0.82f0near + 0.44f0 * sin(2.51f0r + near), flight)
    px, py, pz = center(t)
    fx, fy = turn(px, py, θ)
    ox, oy = flight * 0.5f0 * sin(2.6f0r - 0.78f0near), flight * 0.23f0 * cos(2.1f0r - 0.76f0near)
    fx, fy, fz = 1.77f0radius * fx + ox, radius * fy + oy, mix(2q, 0.7f0near, flight)
    # After its ring has passed, the strand is a part of the name.
    arrived = clamp((r - returns(q)) / ARRIVAL, 0.0f0, 1.0f0)
    named = arrived > 0
    if named
        away = (1 - arrived)^3
        scale = exp(-4.5f0away)
        fx = scale * name[1] + away * 0.5f0 * sin(2.6f0r + 2.3f0)
        fy = scale * name[2] + away * 0.23f0 * cos(2.1f0r + 2.2f0)
        fz = mix(-2.0f0, q, arrived)
    end
    x, y, z = mix(x, fx, fan), mix(y, fy, fan), mix(z, fz, fan)

    # Each filament traces one small trefoil. Alternating strands take opposite sides of the spiral, with the largest loops nearest us.
    if fleet > 0
        spin = 2.57f0 * (s - 6.09f0) + 1.32f0h + 1.0f0π * (m % Int32(2))
        size = 0.059f0 + 0.02f0 * cos(spin)
        # Interpolate camera angles and radii so shrinking strands keep their three lobes while crossing the frame.
        split = s < 6.6f0
        # The strands leave one pair after the other.
        delay = 1 - 2abs(q)
        spread = split ? smooth(4.62f0 + 0.98f0delay, 5.2f0 + 0.98f0delay, s) : 1 - smooth(7.18f0 + 0.54f0 * (0.5f0 - q), 8.28f0 + 0.57f0 * (0.5f0 - q), s)
        rot = mix(split ? yaw : θ, 1.75f0 * (s - 6.15f0) + 2.15f0q, spread)
        pitch = mix(split ? tilt : 0.0f0, 0.65f0 * sin(spin), spread)
        ax, ay, az = camera(t, h, rot, pitch, split ? (1 - spread) * roll : 0.0f0, split ? 1 - spread : 0.0f0)
        sx = mix(split ? kx : 1.77f0radius, size, 1 - (1 - spread)^2)
        sy = mix(split ? ky : radius, size, 1 - (1 - spread)^2)
        x = mix(split ? 0.0f0 : ox, 4.03f0q + 0.12f0 * cos(spin), spread) + sx * ax
        y = mix(split ? 0.0f0 : oy, 0.59f0 * sin(spin), spread) + sy * ay
        z = mix(split ? az : 2q, cos(spin) + 0.12f0az, spread)
    end

    # The clock of the colors of the name.
    w = min(2.42f0 + 0.53f0 * (r - 10.56f0), 3.83f0)
    color = dye(PRISM, 0.51f0 + 0.41f0 * sin(t + 1.67f0r) + 0.08f0 * cos(5h))
    spiral = dye(PRISM, 0.5f0 + 0.38f0 * sin(near - 1.93f0r) + 0.12f0 * sin(3t + 0.5f0near))
    color = named ? dye(PRISM, 0.5f0 + 0.4f0 * sin(0.94f0name[1] - 3.8f0w) + 0.1f0 * cos(4h)) : blend(color, spiral, fan)
    color = blend(color, dye(BLUES, 0.56f0 + 0.26f0 * sin(1.7f0s + 2h) + 0.16f0 * cos(t + h)), fleet)
    shine = named ? exp(-12 * (name[1] - 7.6f0 * (w - 3.6f0))^2) : 0.0f0
    tint = 0.86f0 + (0.19f0 + 0.17f0 * (1 - fan)) * tanh(z) + 0.11f0 * sin(h + 3t - 2w) + 0.36f0shine + 0.14f0flight * (1 - arrived)
    # On the knot of the plot, before the strands part.
    start = dye(INK, 0.5f0 + 0.125f0px + 0.11f0pz + 0.055f0width * cos(3h))
    light = DARK ? 1 + width * (-0.06f0 + 0.26f0 * tanh(pz)) : 1 + width * (-0.11f0 + 0.22f0 * tanh(pz))
    lit(color, light) = DARK ? color * light : mix(WHITE, color, light)
    color = blend(lit(start, light), lit(color, tint), smooth(2.67f0, 4.9f0, r))

    size = mix(mix(4.27f0, 1.52f0, smooth(OPEN, 3.36f0, r)), 1.9f0 + 1.1f0 * pulse(4.74f0, 5.09f0, 10.2f0, 11.6f0, r), left)
    return Vec2f(x, y), z, color, size
end

# The place of a marker in the picture of the whole figure, where x goes from -1 to 1 too. The third number is its depth, from 0 for the nearest to 1.
in_picture(place, z) = Vec3f(place[1] * 1.0f0H / W, place[2], 0.5f0 - 0.4f0 * tanh(z / 3))

# From the plot through the tunnel to the name, where the markers are in `after`. First the strands lie in the axis, which has its middle at `middle`, and
# its `reach` from there. Then they spread to the whole figure.
function fly(before, after, moment, i)
    s = mix(FIRST_POSE, LAST_POSE, moment)
    name = after.positions[i]
    place, z, color, size = shot(s, i, Vec2f(name[1] * ASPECT, name[2]))
    there = in_picture(place, z)
    left = leaving(s)
    x = mix(after.middle[1] + after.reach[1] * there[1], there[1], left)
    y = mix(after.middle[2] + after.reach[2] * there[2], there[2], left)
    return (; positions = Vec3f(x, y, there[3]), color = Vec4f(shown(color)..., 0.72f0), markersize = Vec2f(size))
end

# The strokes of the name become the curves of the first figure, from left to right. At the end, the lines of the plot take their place.
const UNWIND = 0.35f0      # how much later the last letter starts
function unwind(before, after, moment, i)
    t = strand(i)[1]
    u = ease(moment * (1 + UNWIND) - UNWIND * t / 2.0f0π)
    from, to = before.color[i], after.color[i]
    color = blend(swatch(from[1], from[2], from[3]), swatch(to[1], to[2], to[3]), u)
    opacity = mix(0.72f0, 1.0f0, u) * (1 - smooth(0.85f0, 0.98f0, moment))
    return (; positions = mix(before.positions[i], after.positions[i], u), color = Vec4f(shown(color)..., opacity))
end

# ## The plots

# The names of the curves stand still in the corner while the axis changes.
function coordinate_labels!(fig)
    row = GridLayout(fig[1, 1]; halign = :right, valign = :top, tellwidth = false, tellheight = false)
    labels = [Label(row[1, k], (L"x(t)", L"y(t)", L"z(t)")[k]; color = RGBAf(shown(TRACES[k])..., 1), fontsize = 22, tellheight = true) for k in 1:3]
    colgap!(row, 18)
    return labels
end

# What the axis shows: the curves over time, or z over x.
function show_axis!(ax; signals)
    ax.xticks = signals ? (0:1.5:6, [L"0", L"1.5", L"3", L"4.5", L"6"]) : (-3:1.5:3, [L"-3", L"-1.5", L"0", L"1.5", L"3"])
    ax.yticks = signals ? (-3:1:3, [L"-3", L"-2", L"-1", L"0", L"1", L"2", L"3"]) : (-1.5:0.5:1.5, [L"-1.5", L"-1", L"-0.5", L"0", L"0.5", L"1", L"1.5"])
    ax.limits = signals ? (π - π * X_BOUND / 3, π + π * X_BOUND / 3, -2Z_BOUND, 2Z_BOUND) : (-X_BOUND, X_BOUND, -Z_BOUND, Z_BOUND)
    ax.xlabel = signals ? L"t" : L"x"
    ax.ylabel = signals ? L"\mathrm{value}" : L"z"
    return
end

# Samples of the three curves, with a place for each plot. A few are larger and brighter, so that the eye can follow them.
function samples(n = 84)
    rng = Xoshiro(563)
    palette = shown.(TRACES)
    out = map(1:(24 * 3 * n)) do i
        j, m = divrem(i - 1, 24)
        k = j % 3 + 1
        t = 2π * rand(rng)
        x, y, z = center(t)
        h = 2π * m / 24 + 3t + 0.54sin(3t)
        dx, dy, dz = 4cos(2t) + cos(t), 4sin(2t) - sin(t), -3cos(3t)
        l = hypot(dx, dy)
        v, w = l / hypot(l, dz), dz / hypot(l, dz)
        normal = (-dy / l * cos(h) - dx / l * w * sin(h), dx / l * cos(h) - dy / l * w * sin(h), v * sin(h))
        radius = 0.45randn(rng)
        offsets = ntuple(a -> radius * normal[a] + 0.105randn(rng), 3)
        signal = (x, y, z)[k]
        wave = Point2f(t, signal)
        start = Point2f(t, signal + 0.78tanh(1.65offsets[k]))
        phase = Point2f(x, z)
        finish = phase + Point2f(0.55tanh(1.42offsets[1]), 0.55tanh(1.42offsets[3]))
        key = rand(rng) > 0.937
        size = key ? 5.9 : 2.0 + 1.6rand(rng)
        color = RGBAf(palette[k]..., key ? 1 : 0.55 + 0.28rand(rng))
        (; wave, start, finish, phase, size, color, k)
    end
    return sort!(out; by = p -> (p.k, p.size))
end

# ## The figure

ink = DARK ? "#adb8c7" : "#434f61"
fig = Figure(size = (W, H), backgroundcolor = DARK ? "#0d1117" : "#ffffff", figure_padding = (8, 20, 5, 12), fontsize = 21, textcolor = ink)
ax = Axis(
    fig[1, 1]; backgroundcolor = :transparent,
    xlabelsize = 23, ylabelsize = 23, xlabelpadding = 3, ylabelpadding = 3,
    xticklabelsize = 21, yticklabelsize = 21, xticklabelalign = (:center, :center), xticklabelpad = 16, yticklabelpad = 5,
    xticklabelspace = 19.0, yticklabelspace = 44.0,
    xgridcolor = (ink, 0.16), ygridcolor = (ink, 0.16), xgridwidth = 0.85, ygridwidth = 0.85,
    leftspinecolor = (ink, 0.6), bottomspinecolor = (ink, 0.6), topspinevisible = false, rightspinevisible = false,
    xtickcolor = ink, ytickcolor = ink, xticksize = 4, yticksize = 4, spinewidth = 0.9
)
show_axis!(ax; signals = true)
labels = coordinate_labels!(fig)

# Show or hide the axis and the names of the curves, but not the plots in the axis.
show_frame!(is_visible) = foreach(block -> block.blockscene.visible = is_visible, (ax, labels...))

cloud = samples()
dots = scatter!(ax, [p.wave for p in cloud]; color = [p.color for p in cloud], markersize = fill(1.6f0, length(cloud)))
fine = range(0, 2π, length = 1001)
curve_lines = [lines!(ax, [Point2f(t, center(t)[k]) for t in fine]; linewidth = 3.1, color = RGBAf(shown(TRACES[k])..., 1)) for k in 1:3]
xz = [Point2f(center(t)[1], center(t)[3]) for t in fine]
plane_line = lines!(ax, xz; linewidth = 3.6, color = [RGBAf(shown(dye(INK, 0.5 + 0.125x + 0.11z))..., 1) for (x, z) in xz], visible = false)

# The strands and the caption are drawn over the axis, in units of the figure.
over = Scene(fig.scene; camera = campixel!)
caption = text!(over, 94, H - 24; text = "", align = (:left, :center), color = DARK ? "#e6edf3" : "#1f2328", fontsize = 21, font = Makie.MathTeXEngine.texfont())

# ## The first moves
#
# `play!` turns the figure into its next version on the graphics card, and `record` shows that in the video.

# The place of sample `i` at a moment from 0 to 1, in an axis that goes from -1 to 1. The samples move on arcs, and those on the right start a little later.
function on_arcs(before, after, moment, i)
    a, b = before.positions[i], after.positions[i]
    f = moment - 0.22f0 * sinpi(moment) * a[1]
    group = floor((Float32(i) - 1.0f0) / after.count)
    phase = 0.6666667f0 * group + 0.38f0 * f
    travel = after.arc * sinpi(f)
    dx = travel * (0.27f0 * cospi(phase) + 0.085f0 * a[2])
    dy = travel * (0.31f0 * sinpi(phase) - 0.25f0 * a[1] + 0.12f0 * sinpi(b[1]))
    p = (1 - f) * a + f * b
    return (; positions = p + Vec3f(dx * (1 - p[1]^2), dy * (1 - p[2]^2), 0))
end

# Play the change to the next plot in the time of move `n`.
function next_plot!(change!, n; arc = 0.0f0)
    moving = Transition(elements = on_arcs, parameters = (; arc, count = Float32(length(cloud) ÷ 3)))
    shader = Shader(Makie.Text => Shaders.Fade, dots => moving)
    return play!(change!, fig, shader; duration = MOVES[n][2], ease)
end

# The caption changes while the plots move on.
next_caption!(text, shader, duration) = play!(() -> caption.text = text, fig, Shader(caption => shader); duration)

function gather_on_curves!()
    show_axis!(ax; signals = true)
    Makie.update!(dots, [p.wave for p in cloud]; markersize = fill(1.6f0, length(cloud)))
    foreach(plot -> plot.visible = true, (curve_lines..., labels...))
    return
end
function spread_samples!()
    Makie.update!(dots, [p.start for p in cloud]; markersize = [Float32(p.size) for p in cloud])
    foreach(line -> line.visible = false, curve_lines)
    return
end
function plot_z_over_x!()
    show_axis!(ax; signals = false)
    dots[1] = [p.finish for p in cloud]
    foreach(label -> label.visible = false, labels)
    return
end
function gather_on_line!()
    Makie.update!(dots, [p.phase for p in cloud]; markersize = fill(1.6f0, length(cloud)))
    plane_line.visible = true
    return
end

# ## The strands

# What the figure shows of the strands before and after each move. On the way, the functions above give the places and the colors.
in_figure((x, y)) = Point2f((x + 1) * W / 2, (y + 1) * H / 2)
viewport, limits = Rect2f(ax.scene.viewport[]), Rect2f(ax.finallimits[])
in_axis(p) = Point2f(viewport.origin + viewport.widths .* (p - limits.origin) ./ limits.widths)
in_space((x, y), z) = Point3f(x, y, z)

markers = Int32(1):Int32(STRANDS * STEPS)
letters = lettering(STEPS)
name_places = map(markers) do i
    j, m = divrem(i - 1, STRANDS)
    x, y, bx, by = letters[j + 1]
    Vec2f(x, y) + 0.075f0 * (m / 23.0f0 - 0.5f0) * Vec2f(bx, by)
end
rgba(color, opacity) = RGBAf(shown(color)..., opacity)
# The strands at the first and at the last pose of the camera.
at_start, at_end = ([shot(s, i, name_places[i]) for i in markers] for s in (FIRST_POSE, LAST_POSE))
on_knot = [in_space(viewport.origin + viewport.widths .* (Vec2f(x / ASPECT, y) .+ 1) ./ 2, z) for ((x, y), z) in at_start]
in_name = [in_space(in_figure((x / ASPECT, y)), z) for ((x, y), z) in at_end]
# 8 of the 24 strands go to each curve.
curve_of(i) = (i - 1) % STRANDS ÷ 8 + 1
on_curves = [in_space(in_axis(Point2f(strand(i)[1], center(strand(i)[1])[curve_of(i)])), curve_of(i)) for i in markers]

threads = scatter!(over, on_knot; color = [rgba(color, 0.72) for (_, _, color) in at_start], markersize = at_start[1][4], visible = false)

function form_name!()
    Makie.update!(threads, in_name; color = [rgba(color, 0.72) for (_, _, color) in at_end], markersize = at_end[1][4])
    return
end
function join_curves!()
    Makie.update!(threads, on_curves; color = [rgba(TRACES[curve_of(i)], 0) for i in markers], markersize = 4)
    return
end

# The camera moves from the plot through the tunnel to the name. At the start, the axis fades.
function fly!()
    foreach(plot -> plot.visible = false, (dots, plane_line))
    threads.visible = true
    middle = Vec2f((2viewport.origin + viewport.widths) ./ Vec2f(W, H)) .- 1
    way = Transition(elements = fly, parameters = (; middle, reach = Vec2f(viewport.widths ./ Vec2f(W, H))))
    duration = MOVES[4][2]
    play!(form_name!, fig, Shader(threads => way); duration, ease = share -> (pose(share) - FIRST_POSE) / (LAST_POSE - FIRST_POSE))
    play!(() -> show_frame!(false), fig, Shaders.Fade; duration = 2.1, ease = share -> leaving(Float32(pose(share * 2.1 / duration))))
    return
end
# The strands become the curves, and pass over into the lines of the first plot.
function unwind!()
    duration = MOVES[5][2]
    foreach(plot -> plot.alpha = 0, (curve_lines..., dots))
    dots.visible = true
    gather_on_curves!()
    play!(join_curves!, fig, Shader(threads => Transition(elements = unwind)); duration)
    play!(() -> show_frame!(true), fig, Shaders.Fade; duration, ease = share -> smooth(0.45, 1, share))
    play!(() -> foreach(plot -> plot.alpha = 1, (curve_lines..., dots)), fig; duration, ease = share -> smooth(0.85, 0.98, share))
    return
end

# ## The video

# The number of the first frame after this many seconds.
frame_at(seconds) = round(Int, FPS * seconds)
# When each move starts.
starts = [sum(sum, MOVES[1:(n - 1)]; init = 0.0) + MOVES[n][1] for n in eachindex(MOVES)]

record(fig, "trefoil.mp4", 0:(frame_at(SECONDS) - 1); framerate = FPS, px_per_unit = 2) do frame
    frame == frame_at(0.2) && next_caption!("Plot millions of points in Julia,", Shaders.Write, 0.9)
    frame == frame_at(2.6) && next_caption!("and animate each plot into the next.", Shaders.Melt, 0.9)
    frame == frame_at(6.4) && next_caption!("", Shaders.Melt, 0.8)
    frame == frame_at(starts[1]) && next_plot!(spread_samples!, 1)
    frame == frame_at(starts[2]) && next_plot!(plot_z_over_x!, 2; arc = 1.0f0)
    frame == frame_at(starts[3]) && next_plot!(gather_on_line!, 3)
    frame == frame_at(starts[4]) && fly!()
    frame == frame_at(starts[5]) && unwind!()
end
