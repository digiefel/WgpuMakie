# The animation at the top of the README: the coordinates of a trefoil knot, as three curves over time, become samples, then a plot of z over x, then the
# knot itself. Its 24 strands become small knots, then the rings of a tunnel, and then the name WgpuMakie.
#
# The figure is an ordinary Makie figure, and `record` at the end of this file saves it as `trefoil.mp4`. `play!` moves the samples and the
# captions with shaders, one of them written in Julia, each in its own time. Julia computes the 144,000 markers of the strands again for each frame, so start it
# with `--threads=auto`.
using WgpuMakie, WebGPU, Random
using WgpuMakie: Shader, Shaders, Transition, play!
using .Makie.LaTeXStrings: @L_str

const DARK = true       # false for a white background
const W, H = 760, 320
const STRANDS, STEPS = 24, 6000
const XBOUND, ZBOUND = 3.44, 1.9      # the limits of the x–z plot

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

# ## Colors

# Colors are in Oklab: a lightness, and two numbers for the hue and how strong it is. Mixed there, the colors between two others look evenly spaced.
function swatch(hex)
    n = parse(UInt32, hex; base = 16)
    return swatch((n >> 16) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255)
end
function swatch(r, g, b)
    linear(c) = c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)^2.4
    r, g, b = linear(r), linear(g), linear(b)
    l = cbrt(0.4122214708r + 0.5363325363g + 0.0514459929b)
    m = cbrt(0.2119034982r + 0.6806995451g + 0.1073969566b)
    s = cbrt(0.0883024619r + 0.2817188376g + 0.6299787005b)
    return Vec3f(0.2104542553l + 0.793617785m - 0.0040720468s, 1.9779984951l - 2.428592205m + 0.4505937099s, 0.0259040371l + 0.7827717662m - 0.808675766s)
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
    strength(c) = hypot(c[2], c[3])
    more = min(mix(strength(a), strength(b), Float32(t)) / (strength(c) + 1.0f-4), 2.5f0)
    return Vec3f(c[1], more * c[2], more * c[3])
end
# The color at `t`, from 0 to 1, along a row of colors.
function dye(colors, t)
    v = clamp(t, 0, 1) * (length(colors) - 1)
    i = min(floor(Int, v) + 1, length(colors) - 1)
    return mix(colors[i], colors[i + 1], v - i + 1)
end
# The colors of x, y and z.
const TRACES = swatch.(DARK ? ("52d8ec", "ff9e59", "ac89ff") : ("007fa5", "d55611", "7140c7"))

# ## The knot and the strands

center(t) = (2sin(2t) + sin(t), cos(t) - 2cos(2t), -sin(3t))

const OPEN, KNOTS = 2.4, 1.84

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
# The strands run around the knot, and each of their points has a place in the name too.
function particles()
    letters = lettering(STEPS)
    return map(1:(STRANDS * STEPS)) do i
        j, m = divrem(i - 1, STRANDS)
        h = 2π * m / STRANDS
        t = 2π * j / STEPS
        u = h + 3t + 0.54sin(3t)
        r = 0.385 + 0.035sin(4h)
        X, Y, Z = center(t)
        dx, dy, dz = 4cos(2t) + cos(t), 4sin(2t) - sin(t), -3cos(3t)
        l = hypot(dx, dy)
        v, w = l / hypot(l, dz), dz / hypot(l, dz)
        nx, ny, nz = -dy / l * cos(u) - dx / l * w * sin(u), dx / l * cos(u) - dy / l * w * sin(u), v * sin(u)
        dx, dy, dz = r * nx, r * ny, r * nz
        # The same cross section runs through the plotting strokes and letters.
        ax, ay, bx, by = letters[j + 1]
        q = m / (STRANDS - 1) - 0.5
        (; t, h, q, m, X, Y, Z, dx, dy, dz, lx = ax, ly = ay, bx, by, wide = 0.075q)
    end
end

# Orthographic camera. With tilt = π/2 and zero yaw and roll, the screen
# coordinates are exactly (X,Z) and the depth is -Y.
function camera(p, yaw, tilt, roll, width)
    X, Y, Z = p.X + width * p.dx, p.Y + width * p.dy, p.Z + width * p.dz
    tilt == π / 2 && yaw == 0 && roll == 0 && return (X, Z, -Y)
    x, y = turn(X, Y, yaw)
    y, z = turn(y, Z, -tilt)
    x, y = turn(x, y, roll)
    return x, y, z
end

# Slow the rotation as the strands separate, then resume the same orbit.
function artclock(s)
    # Round off both changes of angular velocity over a short interval.
    ramp(x) = x <= -0.18 ? 0.0 : x >= 0.18 ? x : (x + 0.18)^2 / 0.72
    u = (s - 4.58) * 0.63
    return s - ramp(u) + ramp(u - KNOTS)
end
# ## The tunnel
#
# Each strand is a ring of the tunnel. Its *lane* says how near it is: the ring grows by the same factor with each step of the lane, and at `PASSED` all of it is
# outside of the frame. Then it comes from the far end once more, as one of the lines that fill the strokes of the name:
#
#     far end  ·  ○  ◯  ◯  passed ──▶ name, from the far end to its full size
const PASSED, LANES = 2.4, 5.1       # LANES is the way from the first strand to the last one
const ENTRY, FASTER = 7.52, 0.2     # from this moment on, the flight gets faster and faster
lane(q, r) = LANES * q - 0.4 + (r < ENTRY ? 1.92 * (smooth(6.24, 8.8, r) - 0.5) : 1.125 * (r - ENTRY) + FASTER * (r - ENTRY)^2)
# When a strand leaves the far end as a part of the name, which is after its ring has passed, and how long it takes to arrive.
returns(q) = 9.5 + 1.1 * (0.5 - q)
const ARRIVAL = 1.5

function lens(s)
    r = artclock(s)
    width = smooth(OPEN, 4.52, r)
    fleet = pulse(4.62, 6.15, 7.18, 8.85, s)
    blues = swatch.(DARK ? ("6055ef", "368cff", "46e2ed", "b5ffe1") : ("3420a4", "2151ce", "007fbb", "0b9e91"))
    prism = swatch.(
        DARK ? ("12b7de", "5beed5", "4771ff", "9752f2", "ff4889", "ff8c43", "ffe89d") :
            ("068979", "038dbc", "2551cf", "692ec1", "bc236f", "ec4b24", "ed9610")
    )
    ink = swatch.(DARK ? ("6c49ff", "4f8dff", "2adedc", "aff6ec") : ("3420af", "274fe2", "1484c7", "049983"))
    # Rise from the XZ plot. The camera keeps moving as the threads fan out.
    rise = smooth(OPEN, 5.5, r)
    swing = smooth(4.01, 7.19, r)
    yaw = -0.59rise + 1.93swing
    tilt = π / 2 - 1.1rise + 0.18sin(π * swing)
    roll = 0.16sin(π * rise) - 0.07swing
    fan = smooth(4.99, 6.9, r)
    flight = smooth(5.83, 7.4, r)
    phase = 0.52 + 1.34smooth(5.58, 8.92, r) + 0.87 * (r - 6.88)
    # The clock of the colors of the name.
    w = min(2.42 + 0.53 * (r - 10.56), 3.83)
    # Match the labeled view as the camera rises and then the full viewport.
    zoom = ZBOUND / (ZBOUND + 2.26rise - 0.85rise^2)
    full = smooth(OPEN, 4.46, r)
    field = 1.64 / (1.64 + 2.52rise - 0.85rise^2)
    kx = (W / H) * mix(zoom * (1 - 0.15rise) / XBOUND, field / 3.6, full)
    ky = mix(zoom / ZBOUND, field / 1.64, full)
    return function shot(p)
        t, h, q = p.t, p.h, p.q
        a = t / π - 1
        X, Y, Z = camera(p, yaw, tilt, roll, width)
        # Present exactly the same projected samples on the graph and in 3D.
        x, y, z = kx * X, ky * Y, Z
        # Each strand sweeps into its own rotating copy of the trefoil.
        angle = phase + q * (2.49 + 0.93sin(1.86r))
        near = min(lane(q, r), PASSED)
        radius = mix(0.236 + q * 0.154, 0.395exp(near), flight)
        θ = mix(angle, phase + 0.82near + 0.44sin(2.51r + near), flight)
        fx, fy = turn(p.X, p.Y, θ)
        fx = 1.77radius * fx + flight * 0.5sin(2.6r - 0.78near)
        fy = radius * fy + flight * 0.23cos(2.1r - 0.76near)
        # After its ring has passed, the strand is a part of the name.
        arrived = clamp((r - returns(q)) / ARRIVAL, 0, 1)
        named = arrived > 0
        if named
            away = (1 - arrived)^3
            scale = exp(-4.5away)
            fx = scale * (p.lx + p.wide * p.bx) + away * 0.5sin(2.6r + 2.3)
            fy = scale * (p.ly + p.wide * p.by) + away * 0.23cos(2.1r + 2.2)
        end
        fz = named ? mix(-2.0, q, arrived) : mix(2q, 0.7near, flight)
        x, y, z = mix(x, fx, fan), mix(y, fy, fan), mix(z, fz, fan)
        # Each filament traces one small trefoil. Alternating strands take
        # opposite sides of the spiral, with the largest loops nearest us.
        if fleet > 0
            spin = 2.57 * (s - 6.09) + 1.32h + π * isodd(p.m)
            size = 0.059 + 0.02cos(spin)
            # Interpolate camera angles and radii so shrinking strands keep
            # their three lobes while crossing the frame.
            split = s < 6.6
            # The strands leave one pair after the other.
            delay = 1 - 2abs(q)
            spread = split ? smooth(4.62 + 0.98delay, 5.2 + 0.98delay, s) : 1 - smooth(7.18 + 0.54 * (0.5 - q), 8.28 + 0.57 * (0.5 - q), s)
            rot = mix(split ? yaw : θ, 1.75 * (s - 6.15) + 2.15q, spread)
            pitch = mix(split ? tilt : 0.0, 0.65sin(spin), spread)
            ax, ay, az = camera(p, rot, pitch, split ? (1 - spread) * roll : 0.0, split ? 1 - spread : 0.0)
            sx = mix(split ? kx : 1.77radius, size, 1 - (1 - spread)^2)
            sy = mix(split ? ky : radius, size, 1 - (1 - spread)^2)
            ox = split ? 0.0 : flight * 0.5sin(2.6r - 0.78near)
            oy = split ? 0.0 : flight * 0.23cos(2.1r - 0.76near)
            x = mix(ox, 4.03q + 0.12cos(spin), spread) + sx * ax
            y = mix(oy, 0.59sin(spin), spread) + sy * ay
            z = mix(split ? az : 2q, cos(spin) + 0.12az, spread)
        end
        base = dye(ink, 0.5 + 0.125p.X + 0.11p.Z + 0.055width * cos(3h))
        color = dye(prism, 0.51 + 0.41sin(t + 1.67r) + 0.08cos(5h))
        spiral = dye(prism, 0.5 + 0.38sin(near - 1.93r) + 0.12sin(3t + 0.5near))
        color = blend(color, spiral, fan)
        named && (color = dye(prism, 0.5 + 0.4sin(0.94p.lx - 3.8w) + 0.1cos(4h)))
        miniature = dye(blues, 0.56 + 0.26sin(1.7s + 2h) + 0.16cos(t + h))
        color = blend(color, miniature, fleet)
        shine = named * exp(-12 * (p.lx - 7.6 * (w - 3.6))^2)
        tint = 0.86 + (0.19 + 0.17 * (1 - fan)) * tanh(z) + 0.11sin(h + 3t - 2w) + 0.36shine + 0.14flight * (1 - arrived)
        col = DARK ? color * Float32(tint) : mix(WHITE, color, Float32(tint))
        base = DARK ? base * Float32(1 + width * (-0.06 + 0.26tanh(Z))) : mix(WHITE, base, Float32(1 + width * (-0.11 + 0.22tanh(Z))))
        col = blend(base, col, smooth(2.67, 4.9, r))
        return Point2f(x, y), Float32(z), RGBAf(shown(col)..., 0.72)
    end
end

# The strokes of the name become the curves of the first figure, from left to right. Of the 24 strands that fill a stroke, 8 go to each curve. `place` gives the
# point of the picture for a point of the first figure.
const UNWIND = 0.35      # how much later the last letter starts
function unwind(share, place)
    name = lens(POSES[end][2])
    palette = TRACES
    return function shot(p)
        point, depth, color = name(p)
        k = p.m ÷ 8 + 1
        u = ease(share * (1 + UNWIND) - UNWIND * p.t / 2π)
        goal = place(Point2f(p.t, center(p.t)[k]))
        own = swatch(color.r, color.g, color.b)
        return Point2f(mix(point[1], goal[1], u), mix(point[2], goal[2], u)), Float32(mix(depth, k, u)), RGBAf(shown(blend(own, palette[k], u))..., mix(0.72, 1, u))
    end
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
    ax.limits = signals ? (π - π * XBOUND / 3, π + π * XBOUND / 3, -2ZBOUND, 2ZBOUND) : (-XBOUND, XBOUND, -ZBOUND, ZBOUND)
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

# Give the axis a share of its opacity.
parts = [(getproperty(ax, name) for name in (:xgridcolor, :ygridcolor, :leftspinecolor, :bottomspinecolor, :xtickcolor, :ytickcolor, :xticklabelcolor, :yticklabelcolor, :xlabelcolor, :ylabelcolor))..., (label.color for label in labels)...]
part_colors = [Makie.to_color(part[]) for part in parts]
fade_axis!(share) = foreach((part, color) -> part[] = RGBAf(color.r, color.g, color.b, share * color.alpha), parts, part_colors)

cloud = samples()
dots = scatter!(ax, [p.wave for p in cloud]; color = [p.color for p in cloud], markersize = fill(1.6f0, length(cloud)))
fine = range(0, 2π, length = 1001)
curve_lines = [lines!(ax, [Point2f(t, center(t)[k]) for t in fine]; linewidth = 3.1, color = RGBAf(shown(TRACES[k])..., 1)) for k in 1:3]
ribbon = swatch.(DARK ? ("6c49ff", "4f8dff", "2adedc", "aff6ec") : ("3420af", "274fe2", "1484c7", "049983"))
xz = [Point2f(center(t)[1], center(t)[3]) for t in fine]
plane_line = lines!(ax, xz; linewidth = 3.6, color = [RGBAf(shown(dye(ribbon, 0.5 + 0.125x + 0.11z))..., 1) for (x, z) in xz], visible = false)

# The strands and the caption are drawn over the axis, in units of the figure.
over = Scene(fig.scene; camera = campixel!)
strands = particles()
threads = scatter!(over, fill(Point2f(0), length(strands)); color = fill(RGBAf(0, 0, 0, 1), length(strands)), markersize = 1.9, visible = false)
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

# Places go from -1 to 1 from the bottom to the top of the figure. These functions give the pixel, and the place of a point of the curves.
viewport = Rect2f(ax.scene.viewport[])
limits = Rect2f(ax.finallimits[])
in_axis((x, y)) = Point2f(viewport.origin + viewport.widths .* (Vec2f(x * H / W, y) .+ 1) ./ 2)
in_figure((x, y)) = Point2f((x * H / W + 1) * W / 2, (y + 1) * H / 2)
on_curves(p) = Point2f((2 .* (viewport.origin + viewport.widths .* (p - limits.origin) ./ limits.widths) - Vec2f(W, H)) ./ H)

# `shot` gives the place, the depth and the color of each marker, and those in front are drawn last.
function show_strands!(shot, to_pixel, size)
    markers = Vector{Tuple{Point2f, Float32, RGBAf}}(undef, length(strands))
    Threads.@threads for i in eachindex(strands)
        markers[i] = shot(strands[i])
    end
    order = sortperm(markers; by = marker -> marker[2])
    Makie.update!(threads, [to_pixel(markers[i][1]) for i in order]; color = [markers[i][3] for i in order], markersize = size)
    return
end

# The camera moves from the plot through the tunnel to the name, for `share` from 0 to 1.
function fly!(share)
    s = pose(share)
    t = artclock(s)
    ## While the camera leaves the plot, the axis fades and the strands spread from it to the whole figure.
    left = smooth(OPEN, 4.46, t)
    fade_axis!(1 - left)
    size = mix(mix(4.27, 1.52, smooth(OPEN, 3.36, t)), 1.9 + 1.1pulse(4.74, 5.09, 10.2, 11.6, t), left)
    return show_strands!(lens(s), p -> mix(in_axis(p), in_figure(p), Float32(left)), size)
end

# The strands of the name become the curves, and pass over into the lines of the first plot.
function unwind!(share)
    show_strands!(unwind(share, on_curves), in_figure, mix(1.9, 4.0, smooth(0.3, 0.9, share)))
    fade_axis!(smooth(0.45, 1, share))
    new = smooth(0.85, 0.98, share)
    foreach(plot -> plot.alpha = new, (curve_lines..., dots))
    threads.alpha = 1 - new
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
    if frame == frame_at(starts[4])
        foreach(plot -> plot.visible = false, (dots, plane_line))
        threads.visible = true
    elseif frame == frame_at(starts[5])
        dots.visible = true
        gather_on_curves!()
    end
    share(n) = (frame - frame_at(starts[n])) / (FPS * MOVES[n][2])
    0 <= share(4) < 1 && fly!(share(4))
    share(5) >= 0 && unwind!(share(5))
end
