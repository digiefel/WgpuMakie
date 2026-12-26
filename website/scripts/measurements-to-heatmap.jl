# From measurements to a heatmap, the first part of the section that ends in the blob.
# julia --project=website/scripts website/scripts/measurements-to-heatmap.jl
#
#     moment    0              1             2            3                4               5
#     plot      measurements   histogram     density      density over     surface         heatmap
#                                                         time
#     way         points fall     a curve is   the curves    the surface      the camera rises, and
#                                 drawn        move apart    grows over them  the surface gets flat
include("measurements.jl")
import WgpuMakie.Makie.GeometryBasics as GB

const CURVES, ALONG, WIDE, DEEP = 56, 220, 160, 80

# ## The shaders

# `now` is the moment in the section. A transition goes from `after.from` to `after.to`.
section_moment(after, moment) = after.from + (after.to - after.from) * moment
ease(t, from, to) = (s = clamp((t - from) / (to - from), 0.0f0, 1.0f0); 0.5f0 * (s + s * s * (3 - 2 * s)))
function in_picture(before, after, moment, point)
    place = ((1 - moment) * before.camera + moment * after.camera) * Point4f(point[1], point[2], point[3], 1)
    return Point3f(place[1] / place[4], place[2] / place[4], place[3] / place[4])
end

# A place too far away to be drawn, which ends a line.
const MISSING = Point3f(1.0f35)

# A number from 0 to 1 that looks random.
function chance(i)
    bits = i % UInt32 * 0x9e3779b1
    bits = xor(bits, bits >> 15) * 0x85ebca77
    bits = xor(bits, bits >> 13) * 0xc2b2ae3d
    return Float32(xor(bits, bits >> 16) >> 8) / 2.0f0^24
end

# Each point waits for a moment, and then falls into its column.
function fall(before, after, moment, i)
    share = clamp((moment - 0.28f0 * chance(i)) / 0.7f0, 0.0f0, 1.0f0)
    share = share * share * (3 - 2 * share)
    return (; positions = before.positions[i] + share * (after.positions[i] - before.positions[i]))
end

# A curve is drawn from its left end: all points that it hasn't reached yet are at its tip.
function draw_curve(before, after, moment, i)
    i > 220 && return (; positions = MISSING, presence = 1.0f0)
    tip = 1 + 219 * ease(moment, 0.05f0, 1.0f0)
    last = clamp(unsafe_trunc(Int32, tip), Int32(1), Int32(219))
    i <= last && return (; positions = after.positions[i], presence = 1.0f0)
    a, b = after.positions[last], after.positions[last + Int32(1)]
    return (; positions = a + (tip - last) * (b - a), presence = 1.0f0)
end

# The curves come out of the first one and move back, each to its own place. On the way they show the function where they are.
curve_place(goal, spread) = -1 + 2 * goal * ease(spread, 0.05f0 + 0.25f0 * (1 - goal), 0.75f0 + 0.25f0 * goal)
curve_goal(i) = Float32((i - 1) ÷ 221) / 55
function move_apart(before, after, moment, i)
    (i - 1) % 221 == 220 && return (; positions = MISSING)
    x, y = after.data_positions[i][1], curve_place(curve_goal(i), section_moment(after, moment) - 2)
    return (; positions = in_picture(before, after, moment, Vec3f(x, y, height(x, y) + 0.004f0)))
end

# The surface grows from the front to the back. Its edge is at `now.edge`, which goes evenly from one figure to the next.
#
# Each corner of the surface has its distance from the edge in its opacity: more than a half is in front of the edge. The renderer mixes these numbers
# as it does all colors, and `cut` turns the result into a sharp edge.
#
#     opacity    0.9    0.7    0.5    0.3    0.1
#     drawn      ██████████████ ┊
cut(now, moment, i) = Vec4f(now.color[1], now.color[2], now.color[3], now.color[4] > 0.499f0 ? 1.0f0 : 0.0f0)
grown(t) = ease(t, 3.02f0, 3.95f0)
# A curve leaves when the edge of the surface reaches it.
function leave(before, after, moment, i)
    (i - 1) % 221 == 220 && return (; positions = MISSING)
    curve_goal(i) <= (1 - moment) * grown(after.from) + moment * grown(after.to) && return (; positions = MISSING)
    return (; positions = in_picture(before, after, moment, before.data_positions[i]))
end

# ## The data

# The points fall into columns that are as wide as a point, so that the columns get the height of the curve.
const SIDE = sqrt(sum(height(-2 + i / 100, -1) / 100 for i in 0:399) / 2000)
# They lie a little behind the curve, which is at y = -1, so that it covers them.
const RAW, STACKED = let raw = Point3f[], stacked = Point3f[], k = 0
    number() = (k += 1; chance(k + 7000))
    for x in (-2 + SIDE / 2):SIDE:2
        starts = sort!([0.02 + 1.35 * number() for _ in 1:round(Int, height(x, -1) / SIDE)])
        for (j, z) in enumerate(starts)
            push!(raw, Point3f(x + (number() - 0.5) * SIDE, -0.98, max(z, (j - 0.5) * SIDE / 2)))
            push!(stacked, Point3f(x, -0.98, (j - 0.5) * SIDE))
        end
    end
    raw, stacked
end

# The curves at the moment `t`, one after the other in one plot. A place that is no number ends each of them.
function curves(t)
    points, colors, spread = Point3f[], RGBAf[], Float32(t - 2)
    for j in 1:CURVES
        goal = Float32((j - 1) / (CURVES - 1))
        y, seen = curve_place(goal, spread), j == 1 || t > 2
        for i in 1:ALONG
            x = Float32(-2 + 4 * (i - 1) / (ALONG - 1))
            z = height(x, y)
            push!(points, seen ? short(Point3f(x, y, z + 0.004f0)) : Point3f(NaN))
            warm = clamp(z, -1, 1) * part(spread, 0.2, 1)
            push!(colors, curve_color(warm, j == 1 ? 1 : 215 / 255))
        end
        push!(points, Point3f(NaN)); push!(colors, curve_color(0, 1))
    end
    return points, colors
end
curve_color(warm, alpha) = warm > 0 ? RGBAf(mix(200, 255, warm) / 255, mix(120, 165, warm) / 255, mix(200, 90, warm) / 255, alpha) :
    RGBAf(mix(200, 105, -warm) / 255, mix(120, 70, -warm) / 255, mix(200, 225, -warm) / 255, alpha)

const SHEET = let
    points = [Point3f(-2 + 4i / (WIDE - 1), -1 + 2j / (DEEP - 1), height(-2 + 4i / (WIDE - 1), -1 + 2j / (DEEP - 1))) for i in 0:(WIDE - 1), j in 0:(DEEP - 1)]
    slope(p) = (d = 1e-3; normalize(Vec3f((p[3] - height(p[1] + d, p[2])) / d, (p[3] - height(p[1], p[2] + d)) / d, 1)))
    faces = [f for j in 0:(DEEP - 2) for i in 1:(WIDE - 1) for f in (GB.GLTriangleFace(j * WIDE + i, j * WIDE + i + 1, (j + 1) * WIDE + i), GB.GLTriangleFace(j * WIDE + i + 1, (j + 1) * WIDE + i + 1, (j + 1) * WIDE + i))]
    GB.Mesh(short.(vec(points)), faces; normal = short.(vec(slope.(points)), 256))
end

const SHEET_COLORS = [Makie.interpolated_getindex(Makie.to_colormap(COLORMAP), p[3], (-1, 1)) for p in GB.coordinates(SHEET)]

# ## The figures

function figure_at(screen, t, from)
    (; size, fontsize) = screen
    figure = Figure(; size, figure_padding = 0, fontsize)
    flat = part(t, 4.2, 4.9)

    ## This axis comes before the plots, so that its grid lies behind them.
    ways = Pair[]
    function axis!(place; options...)
        axis = Axis(figure; bbox = box(place...), options...)
        push!(ways, axis => Shaders.Fade)
        return axis
    end
    1 <= t <= 2 && axis!(screen.front; limits = (-2, 2, 0, 1.2 / 0.0274), xlabel = "Value", ylabel = "Count", yticks = 0:10:40)

    scene = space!(figure, screen, camera(screen, t); ambient = mix(0.55, 1, flat), light = 0.55 * (1 - flat))

    ## Every figure has all plots, and hides those that don't belong to it. So each plot keeps its name.
    dot = max(SIDE * size[2] / camera(screen, 0)[3] * 0.8, 1.6)
    points = scatter!(scene, t == 0 ? RAW : STACKED; color = RGBAf(INK, 235 / 255), markersize = dot, marker = Circle, visible = t < 2)
    places, colors = curves(clamp(t, 2, 3))
    t >= 4 && fill!(places, Point3f(NaN))
    one, many = size[1] > 800 ? (6, 3) : (4.5, 2)
    lines = lines!(scene, places; color = colors, linewidth = mix(one, many, part(t, 2, 2.8)), visible = 1 < t <= 4)
    level = max(1 - part(t, 4.3, 5), 1e-3)
    edge = t < 4 ? grown(Float32(t)) : 9
    sheet = mesh!(scene, SHEET; color = [RGBAf(color, edge == 9 ? 1 : clamp(0.5 + 0.4 * (edge - (p[2] + 1) / 2), 0, 1)) for (p, color) in zip(GB.coordinates(SHEET), SHEET_COLORS)], specular = Vec3f(0.15 * (1 - flat)), visible = t >= 3,
        clip_planes = [Plane3f(Vec3f(0, -1, 0), t == 3 ? 9 : -9)])
    scale!(sheet, 1, 1, level)

    t == 5 && axis!(screen.top; limits = (-2, 2, 0, 10), xlabel = "Value", ylabel = "Time (s)")

    parameters = (; from, to = t)
    move(elements) = Transition(; elements, parameters)
    0 < t <= 1 && push!(ways, points => move(fall))
    1 < t < 2 && push!(ways, lines => move(draw_curve))
    2 < t <= 3 && push!(ways, lines => move(move_apart))
    3 < t <= 4 && push!(ways, lines => move(leave))
    3 < t <= 4 && push!(ways, sheet => Transition(; pixels = cut))
    return figure, ways
end

const MOMENTS = [0, 1, 1.8, 2, 2.5, 3, 3.33, 3.66, 3.95, 4, 4.25, 4.5, 4.75, 5]
for (name, screen) in pairs(SCREENS), (k, t) in enumerate(MOMENTS)
    figure, ways = figure_at(screen, t, Float64(k == 1 ? 0 : MOMENTS[k - 1]))
    save_page("measurements-to-blob/measurements-$t-$name", figure, ways...)
end
