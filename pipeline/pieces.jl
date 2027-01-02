# Draw what the steps for large plots do, with a few pieces instead of many: figures/pipeline/pieces.png has one row for each step.
#
#     scatter!                  all markers       those that are left out   those that are drawn
#     scatter!, see-through     the same
#     lines!, see-through       the same
#     lines!                    all points        those that are left out   those that are drawn
#     meshscatter!              many triangles                              one rectangle for each sphere
#     scatter!, FastPixel()     the markers       the number of the marker  one rectangle that colors all pixels
#                                                 that each pixel shows
using WgpuMakie.Makie: Random
const WIDE, HIGH = 180, 115
const FINE = 4   # the samples of a pixel along each side, in the piles
const ROWS = 6

# The piles: a piece is the samples that it covers and its color.
const VIRIDIS = cgrad(:viridis)
const PLACES = [Point2f((x - 0.5) / FINE, (y - 0.5) / FINE) for x in 1:(WIDE * FINE), y in 1:(HIGH * FINE)]
disc(center, radius) = [(p[1] - center[1])^2 + (p[2] - center[2])^2 < radius^2 for p in PLACES]
function stick(a, b, width)
    along = b - a
    return map(PLACES) do p
        t = clamp(sum((p - a) .* along) / sum(abs2, along), 0, 1)
        sum(abs2, p - a - t * along) < width^2 / 4
    end
end
function pile(random, count, radius, spread)
    center(size, middle, far) = clamp(middle + far * randn(random), radius + 6, size - radius - 6)
    centers = [Point2f(center(WIDE, 90, spread[1]), center(HIGH, 57, spread[2])) for _ in 1:count]
    return [(disc(p, radius), RGBf(VIRIDIS[(i - 1) / (count - 1)])) for (i, p) in enumerate(centers)]
end
# What is drawn and what is left out, when each pixel takes pieces from the newest on until they let less than `1 - enough` of the light through.
function newest_first(pieces, opacity, enough)
    drawn, left = (fill(RGBf(0, 0, 0), size(PLACES)) for _ in 1:2)
    covered, hidden = zeros(Float32, size(PLACES)), zeros(Float32, size(PLACES))
    for (covers, color) in reverse(pieces), i in findall(covers)
        color_of, share_of = covered[i] >= enough ? (left, hidden) : (drawn, covered)
        share = (1 - share_of[i]) * opacity
        color_of[i] += share * color
        share_of[i] += share
    end
    ## A pixel that has enough pieces is full, and every other one also shows the white behind them.
    return map((c, a) -> a >= enough ? c / a : c + (1 - a) * RGBf(1, 1, 1), drawn, covered), map((c, a) -> c + (1 - a) * RGBf(1, 1, 1), left, hidden)
end
function outlined(image, pieces)
    any_piece = reduce((a, b) -> a .| b, first.(pieces))
    border = any_piece .& .!(circshift(any_piece, (3, 0)) .& circshift(any_piece, (-3, 0)) .& circshift(any_piece, (0, 3)) .& circshift(any_piece, (0, -3)))
    return ifelse.(border, RGBf(0.72, 0.74, 0.78), image)
end
function three_piles(pieces, opacity, enough)
    drawn, left = newest_first(pieces, opacity, enough)
    return newest_first(pieces, opacity, 2)[1], outlined(left, pieces), drawn
end

# The pile of opaque markers in which most are hidden whole.
function opaque_pile()
    split_hidden(pieces) = begin
        above = falses(size(PLACES))
        is_hidden = map(reverse(pieces)) do (covers, _)
            hidden = !any(covers .& .!above)
            above .|= covers
            hidden
        end
        reverse(is_hidden)
    end
    piles = [pile(Random.Xoshiro(seed), 22, 19, (30, 16)) for seed in 1:40]
    hidden, best = findmax(pieces -> count(split_hidden(pieces)), piles)
    println("$hidden of 22 opaque markers are hidden")
    pieces = piles[best]
    is_hidden = split_hidden(pieces)
    shown(those) = newest_first(those, 1, 2)[1]
    return shown(pieces), outlined(shown(pieces[is_hidden]), pieces), shown(pieces[.!is_hidden])
end
# A curve of many segments, 7 of them in each piece, which cover no sample twice.
function curve_pile()
    flower(t) = Point2f(90 + 72 * cos(7pi * t) * cos(pi * t), 57 + 46 * cos(7pi * t) * sin(pi * t))
    points = flower.(range(0, 1, 420))
    parts = [reduce((a, b) -> a .| b, (stick(points[j], points[j + 1], 13) for j in i:min(i + 6, 419))) for i in 1:7:419]
    return [(i < length(parts) ? part .& .!parts[i + 1] : part, RGBf(VIRIDIS[(i - 1) / (length(parts) - 1)])) for (i, part) in enumerate(parts)]
end

# thinning.wgsl: points close to one straight line become its two ends.
function thinned(points, tolerance)
    kept = [1]
    while last(kept) < length(points)
        from = last(kept)
        is_straight(to) = all(from:to) do k
            along, here = points[to] - points[from], points[k] - points[from]
            abs(here[1] * along[2] - here[2] * along[1]) <= tolerance * norm(along)
        end
        to = from + 1
        while to < length(points) && is_straight(to + 1)
            to += 1
        end
        push!(kept, to)
    end
    return kept
end
function zigzag()
    random, corners = Random.Xoshiro(4), Point2f[(12, 27), (48, 91), (72, 45), (108, 75), (132, 23), (168, 93)]
    points = [a + t * (b - a) + (t == 0 ? Point2f(0) : Point2f(2.6rand(random) - 1.3, 2.6rand(random) - 1.3)) for (a, b) in zip(corners, corners[2:end]) for t in 0:1/8:7/8]
    return push!(points, corners[end])
end

# A sphere of triangles, as the camera sees it, and the light on a place of it.
const LIGHT = normalize(Vec3f(-0.5, 0.6, 0.62))
lit(normal) = (0.3f0 + 0.75f0 * max(0f0, normal ⋅ LIGHT)) * RGBf(0.13, 0.62, 0.6)
function sphere_triangles()
    turn = [1 0 0; 0 cos(0.45) -sin(0.45); 0 sin(0.45) cos(0.45)]
    corner(i, j) = Vec3f(turn * [sin(pi * i / 8) * cos(pi * j / 8), cos(pi * i / 8), sin(pi * i / 8) * sin(pi * j / 8)])
    all = [(corner(i, j), corner(k...), corner(l...)) for i in 0:7 for j in 0:15 for (k, l) in (((i + 1, j), (i + 1, j + 1)), ((i + 1, j + 1), (i, j + 1)))]
    return filter(corners -> sum(corners)[3] > 0, all)
end

scene = Scene(size = (3WIDE, ROWS * HIGH), backgroundcolor = :white)
campixel!(scene)
# The lower left corner of a picture.
corner(row, column) = Point2f((column - 1) * WIDE, (ROWS - row) * HIGH)
function put_piles(row, pictures)
    for (column, picture) in enumerate(pictures)
        x, y = corner(row, column)
        image!(scene, (x, x + WIDE), (y, y + HIGH), picture)
    end
end
put_piles(1, opaque_pile())
put_piles(2, three_piles(pile(Random.Xoshiro(5), 45, 19, (24, 13)), 0.5, 0.95))
put_piles(3, three_piles(curve_pile(), 0.5, 0.93))

points = zigzag()
kept = thinned(points, 2.4)
println("$(length(kept)) of $(length(points)) points are kept")
const DARK, GRAY, EDGE = RGBf(0.12, 0.13, 0.18), RGBf(0.78, 0.8, 0.83), RGBf(0.04, 0.34, 0.79)
for (column, line, dots) in ((1, points, points), (2, nothing, points[setdiff(eachindex(points), kept)]), (3, points[kept], points[kept]))
    at_row = Ref(corner(4, column))
    line === nothing ? lines!(scene, points .+ at_row; color = GRAY, linewidth = 1) : lines!(scene, line .+ at_row; color = RGBf(0.91, 0.36, 0.1), linewidth = 2.2)
    scatter!(scene, dots .+ at_row; color = DARK, markersize = 6)
end

const BALLS = [(Point2f(48, 49), 30), (Point2f(104, 69), 26), (Point2f(146, 41), 22)]
for (center, radius) in BALLS
    middle = center + corner(5, 1)
    triangles = [[middle + radius * Point2f(p[1], p[2]) for p in corners] for corners in sphere_triangles()]
    poly!(scene, triangles; color = [lit(normalize(sum(corners))) for corners in sphere_triangles()], strokewidth = 0.5, strokecolor = :white)
    middle, side = center + corner(5, 3), 3
    squares = [Point2f(x, y) for x in (-radius + side / 2):side:radius for y in (-radius + side / 2):side:radius if hypot(x, y) < radius]
    normals = [Vec3f(p[1], p[2], sqrt(max(0, radius^2 - sum(abs2, p)))) / radius for p in squares]
    scatter!(scene, Ref(middle) .+ squares; marker = Rect, markersize = side, color = lit.(normals))
    lines!(scene, Rect2f(middle .- radius .- 1, Vec2f(2radius + 2)); color = EDGE, linewidth = 1)
end

const SIDE = 18   # one pixel, enlarged
const MARKERS = [(Vec2f(1, 2), RGBf(0.13, 0.57, 0.55)), (Vec2f(3, 1), RGBf(0.23, 0.32, 0.55)), (Vec2f(7, 1), RGBf(0.37, 0.79, 0.38))]
shown_marker = Dict(Vec2f(place + Vec2f(x, y)) => number for (number, (place, _)) in enumerate(MARKERS) for x in 0:2 for y in 0:2)
square(row, column, place, size) = Rect2f(corner(row, column) + Point2f(0, 3) + SIDE * place, Vec2f(SIDE * size))
for (place, number) in shown_marker
    poly!(scene, square(6, 3, place, 1); color = MARKERS[number][2])
end
for column in 1:3
    at_row = corner(6, column)
    grid = [[at_row + Point2f(SIDE * k, 0) => at_row + Point2f(SIDE * k, HIGH) for k in 0:10]; [at_row + Point2f(0, 3 + SIDE * k) => at_row + Point2f(WIDE, 3 + SIDE * k) for k in 0:6]]
    linesegments!(scene, grid; color = RGBf(0.8, 0.82, 0.85), linewidth = 0.7)
end
for (number, (place, color)) in enumerate(MARKERS)
    ## `strokecolor` would also show the edge of the first marker on top of the second one.
    poly!(scene, square(6, 1, place, 3); color = :white)
    poly!(scene, square(6, 1, place .+ 0.06, 2.88); color)
    middle = number == 1 ? Vec2f(1, 2) : Vec2f(1.5)
    text!(scene, corner(6, 1) + Point2f(0, 3) + SIDE * (place + middle); text = "$number", color = :white, fontsize = 26, font = :bold, align = (:center, :center))
end
for (place, number) in shown_marker
    text!(scene, corner(6, 2) + Point2f(0, 3) + SIDE * (place .+ 0.5); text = "$number", color = MARKERS[number][2], fontsize = 14, font = :bold, align = (:center, :center))
end
lines!(scene, Rect2f(corner(6, 3) .+ 1, Vec2f(WIDE - 2, HIGH - 2)); color = EDGE, linewidth = 2)
save(joinpath(OUT, "pieces.png"), scene; px_per_unit = 2)

# The pictures of the plots at the top of the page, in one row.
const ICON_WIDE, ICON_HIGH = 50, 34
icons = Scene(size = (13ICON_WIDE, ICON_HIGH), backgroundcolor = :white)
campixel!(icons)
const ZIGZAG, SPIKE = [(-2, 9), (18, 24), (32, 11), (52, 27)], [(9, 4), (42, 12), (22, 31)]
pictures = [
    "heatmap" => s -> heatmap!(s, [13, 21, 29, 37], [9, 17, 25], [1 5; 4 3; 2 6.0]),
    "mesh" => s -> mesh!(s, Point2f.(SPIKE), TRIANGLE; color = BLUE, shading = NoShading),
    "voxels" => s -> begin
        cubes = voxels!(s, (-9.5, 9.5), (-9.5, 9.5), (-9.5, 9.5), rand(Makie.Random.Xoshiro(1), Float32, 3, 3, 3))
        Makie.rotate!(cubes, Makie.qrotation(Vec3f(1, 0, 0), -1.0) * Makie.qrotation(Vec3f(0, 0, 1), 0.6))
        translate!(cubes, 25, 17, 0)
    end,
    "meshscatter" => s -> meshscatter!(s, Point2f[(17, 14), (33, 20)]; markersize = 9, color = TEAL),
    "volume" => s -> volume!(s, (8, 42), (0, 34), (-12, 12), CLOUD; algorithm = :absorption, absorption = 2f0, colormap = [(PINK, 0), (PINK, 0.8)]),
    "seemesh" => s -> mesh!(s, Point2f.(SPIKE), TRIANGLE; color = (BLUE, 0.5), shading = NoShading),
    "sum" => s -> begin
        mesh!(s, Point2f[(6, 5), (35, 8), (17, 31)], TRIANGLE; color = (GREEN, 0.5), shading = NoShading, transparency = true)
        mesh!(s, Point2f[(17, 27), (44, 24), (32, 4)], TRIANGLE; color = (ORANGE, 0.5), shading = NoShading, transparency = true)
    end,
    "fast" => s -> scatter!(s, Point2f[(9, 9), (17, 17), (23, 8), (31, 25), (40, 19), (37, 7), (12, 27)]; marker = FastPixel(), markersize = 5, color = TEAL),
    "lines" => s -> lines!(s, Point2f.(ZIGZAG); color = ORANGE, linewidth = 4),
    "scatter" => s -> scatter!(s, Point2f(25, 17); color = GREEN, markersize = 24),
    "seescatter" => s -> scatter!(s, Point2f[(19, 18), (31, 16)]; color = (GREEN, 0.5), markersize = 21),
    "seelines" => s -> lines!(s, Point2f.(ZIGZAG); color = (VIOLET, 0.5), linewidth = 7),
    "text" => s -> text!(s, Point2f(25, 17); text = "a", fontsize = 36, align = (:center, :center), color = :black),
]
first.(pictures) == first.(plots(3)) || error("The pictures at the top of the page have another order than the plots.")
for (i, (_, draw)) in enumerate(pictures)
    ## Each has a scene of its own, which cuts off what lies outside.
    part = Scene(icons; viewport = Makie.Rect2i((i - 1) * ICON_WIDE, 0, ICON_WIDE, ICON_HIGH), clear = false)
    campixel!(part)
    draw(part)
end
save(joinpath(OUT, "icons.png"), icons; px_per_unit = 2)
