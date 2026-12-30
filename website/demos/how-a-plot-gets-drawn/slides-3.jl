include(joinpath(dirname(dirname(@__DIR__)), "scripts", "random-walk.jl"))

# ## The letter and the pixels that the next slides enlarge
const LETTER = 'a'
# The pieces that WgpuMakie gives the viewer: the start, the control point and the end of each parabola, from 0 to 1 and with y downwards.
const CURVES = let atlas = Makie.get_texture_atlas()
    _, letter, font = Makie.get_marker_hash(atlas, LETTER, Makie.to_font(SANS))
    WgpuMakie.outline_pieces(WgpuMakie._atlas_outline(atlas, letter, font))
end
println(length(CURVES), " curves in the letter")
curve_point((a, c, b), t) = (1 - t)^2 * a + 2t * (1 - t) * c + t^2 * b

# A section of a line, a letter and a marker, each in a square of 15 x 15 pixels. The marker is `PICKED` of the plot, with the pixels around it.
const SIDE = 15
const SPOT_OF_MARKER = Point2f(place_of_example(RIGHT..., PICKED)...)
const FIRST_PIXEL = floor.(SPOT_OF_MARKER) .- 7
const LINE_ENDS, LINE_WIDTH = (Point2f(4.3, 4.7), Point2f(10.7, 10.1)), 4
const LETTER_PLACE, LETTER_SIZE = Point2f(2.6, 2.7), 18
const MARKER_PLACE, MARKER_SIZE = SPOT_OF_MARKER - FIRST_PIXEL, 10
"Draw one of the three with `zoom` units of the figure for each pixel. `low` is the lower left corner of its square."
function shape!(scene, name, low, zoom; color = rgba(YELLOW))
    at(p) = low + zoom * p
    name == "line" && return lines!(scene, [at.(LINE_ENDS)...]; color, linewidth = LINE_WIDTH * zoom)
    name == "letter" && return text!(scene, at(LETTER_PLACE); text = string(LETTER), fontsize = LETTER_SIZE * zoom, font = SANS, align = (:left, :baseline), color)
    return scatter!(scene, at(MARKER_PLACE); color, markersize = MARKER_SIZE * zoom, marker = Circle)
end
# The colors of the pixels that WgpuMakie draws for each, column by column from the lower left.
const DRAWN = Dict(map(("line", "letter", "marker")) do name
    figure = with_theme(() -> Figure(; size = (SIDE, SIDE), figure_padding = 0, backgroundcolor = BACK), THEME)
    shape!(figure.scene, name, Point2f(0), 1)
    colors = Makie.colorbuffer(figure; px_per_unit = 1)
    @assert Base.size(colors) == (SIDE, SIDE)
    name => [RGBAf(colors[SIDE - j, i + 1]) for j in 0:(SIDE - 1) for i in 0:(SIDE - 1)]
end)
const PIXELS = [Point2f(i, j) for j in 0:(SIDE - 1) for i in 0:(SIDE - 1)]
# The corners of the two triangles of each: they reach one pixel beyond the shape.
const CORNERS = let (a, b) = LINE_ENDS, along = normalize(b - a), across = Vec2f(-along[2], along[1]), reach = LINE_WIDTH / 2 + 1
    letter = shape!(Scene(; size = (SIDE, SIDE)), "letter", Point2f(0), 1)
    quad = LETTER_PLACE + Point2f(only(letter.marker_offset[])[Vec(1, 2)]) + only(letter.quad_offset[])
    ends = [quad + Vec2f(p[1], 1 - p[2]) .* only(letter.quad_scale[]) for piece in CURVES for p in curve_point.(Ref(piece), 0:0.1:1)]
    low, high = reduce((p, q) -> min.(p, q), ends) .- 1, reduce((p, q) -> max.(p, q), ends) .+ 1
    out = MARKER_SIZE / 2 + 1
    Dict(
        "line" => [a - reach * (along + across), b + reach * (along - across), a - reach * (along - across), b + reach * (along + across)],
        "letter" => [Point2f(x, y) for y in (low[2], high[2]) for x in (low[1], high[1])],
        "marker" => [MARKER_PLACE + Point2f(x, y) for y in (-out, out) for x in (-out, out)],
    )
end
"The square of pixels of one of the three. `filled` says how much of their colors they have, from 0 to 1."
function pixels!(f, name, low, zoom; filled = 1, z = 0)
    dots!(f, [low + zoom * (p .+ 0.5f0) for p in PIXELS], "$name pixels"; color = [mix_colors(BACK, color, filled) for color in DRAWN[name]], size = zoom - 1.5, marker = Rect, z)
end
function triangles!(f, name, low, zoom; alpha = 1)
    corners = [low + zoom * p for p in CORNERS[name]]
    line!(f, corners[[1, 2, 3, 1]], "$name first triangle"; color = BLUE, alpha, width = 3)
    line!(f, corners[[2, 4, 3, 2]], "$name second triangle"; color = PINK, alpha, width = 3)
    dots!(f, corners, "$name corners"; size = 11, color = INK, alpha)
end

# ## From triangles to pixels
slide!("From triangles to pixels")
const THREE = (("line", "a section of a line", Point2f(80, 230)), ("letter", "a letter", Point2f(475, 230)), ("marker", "a marker", Point2f(870, 230)))
const SMALL = 22
function three!(f, sentence; triangles = 0, filled = 0)
    for (name, what, low) in THREE
        pixels!(f, name, low, SMALL; filled)
        filled == 0 && named!(shape!(f.scene, name, low, SMALL; color = rgba(YELLOW, triangles > 0 ? 0.35 : 1)), "$name shape")
        triangles > 0 && triangles!(f, name, low, SMALL; alpha = triangles)
        txt!(f, what, (low[1] + SIDE * SMALL / 2, 195); size = 20, color = DIM, align = (:center, :center))
    end
    say!(f, sentence)
end
const TRIANGLES = "WgpuMakie draws this section of a line, this letter and this marker through two triangles each."
const COLORS = "A shader then computes the color of every pixel that the triangles cover."
step!(f -> three!(f, TRIANGLES); seconds = 1.2, hold = 1)
step!(f -> three!(f, TRIANGLES; triangles = 1); seconds = 1, hold = 3)
step!(f -> three!(f, COLORS; triangles = 1, filled = 1); seconds = 1.2, hold = 3)
picture!()

# One marker, with its square of pixels at the left.
const ZOOM = 36
const CLOSE = ((130, 115), (SIDE * ZOOM, SIDE * ZOOM))
at_zoom(p) = Point2f(CLOSE[1]) + ZOOM * Point2f(p)
# How far a place lies inside of the marker, in pixels. It is negative outside.
inside_by(p) = MARKER_SIZE / 2 - norm(p - MARKER_PLACE)
const CENTER = Point2f(0.5)
# The pixels that are also shown larger, at the right.
const SAMPLES = [Point2f(i, 3) for i in (6, 9, 5, 10, 11)]
color_of(pixel) = DRAWN["marker"][SIDE * Int(pixel[2]) + Int(pixel[1]) + 1]
share_of(pixel) = (red(color_of(pixel)) - red(rgba(BACK))) / (red(rgba(YELLOW)) - red(rgba(BACK)))
# The colors come from the finished picture, so this fails if the shaders begin to smooth the edge in another way.
for p in SAMPLES
    @assert isapprox(share_of(p), clamp(0.5 + inside_by(p + CENTER), 0, 1); atol = 0.05)
end
function places!(f, sentence; filled)
    pixels!(f, "marker", Point2f(CLOSE[1]), ZOOM; filled)
    triangles!(f, "marker", Point2f(CLOSE[1]), ZOOM; alpha = 0.35)
    circle = [MARKER_PLACE + MARKER_SIZE / 2 * Point2f(cos(a), sin(a)) for a in range(0, 2pi; length = 721)]
    line!(f, at_zoom.(circle[1:8:end]), "circle"; color = ORANGE, width = 2.5)
    ink(p) = inside_by(p) > 0 ? (filled > 0 ? rgba(GROUND) : rgba(INK)) : rgba(DIM, 0.45)
    centers = PIXELS .+ CENTER
    dots!(f, at_zoom.(centers), "places"; color = ink.(centers), size = 5)
    for (n, p) in enumerate(SAMPLES)
        low, large = Point2f(720, 560 - 100 * (n - 1)), 76
        dots!(f, [low .+ large / 2], "sample $n"; marker = Rect, size = large, color = mix_colors(BACK, color_of(p), filled), strokewidth = 1, strokecolor = rgba(LINE))
        edge = [low + large * (q - p) for q in circle if all(0 .<= q - p .<= 1)]
        isempty(edge) || line!(f, edge, "edge in sample $n"; color = ORANGE, width = 2.5)
        dots!(f, [low + large * CENTER], "center of sample $n"; color = ink.([p + CENTER]), size = 9)
        far = inside_by(p + CENTER)
        code!(f, "$(round(abs(far); digits = 1)) px $(far > 0 ? "inside" : "outside")", (1010, low[2] + large / 2); size = 22, align = (:right, :center), name = "inside $n", change = :fade)
        filled > 0 && code!(f, "$(round(Int, 100 * share_of(p))) %", (1130, low[2] + large / 2); size = 24, align = (:right, :center), color = YELLOW, name = "share $n", change = :fade)
    end
    txt!(f, "center", (1010, 662); size = 17, color = DIM, align = (:right, :center))
    filled > 0 && txt!(f, "color", (1130, 662); size = 17, color = DIM, align = (:right, :center))
    say!(f, sentence)
end
step!(f -> places!(f, "For this marker, the shader computes how far the center of each pixel lies from the edge."; filled = 0); seconds = 1.4, hold = 3)
step!(f -> places!(f, "Each pixel gets the share of the color that the marker covers. This makes the edge smooth."; filled = 1); seconds = 1, hold = 3.4)

"""
The axis on the way to one marker, for `share` from 0 to 1: its place goes from `RIGHT` to `CLOSE`, its limits to the 15 x 15 pixels around the
marker, and all markers grow with the zoom.
"""
function closer!(f, share; ticks = false)
    zoom = ZOOM^share
    way = (zoom - 1) / (ZOOM - 1)
    place, size = RIGHT[1] .+ (CLOSE[1] .- RIGHT[1]) .* share, RIGHT[2] .+ (CLOSE[2] .- RIGHT[2]) .* share
    spot = SPOT_OF_MARKER + (at_zoom(MARKER_PLACE) - SPOT_OF_MARKER) * share
    ## One unit of the figure is this much in x and y.
    unit = (10, 1000) ./ RIGHT[2] ./ zoom
    low = (XS[PICKED], YS[PICKED]) .- (spot .- place) .* unit
    high = low .+ size .* unit
    ax = example!(f, place, size; limits = (low[1], high[1], low[2], high[2]), xticks = 0:2:10, yticks = 0:250:1000, (ticks ? (;) : BARE)...)
    points!(ax; size = MARKER_SIZE * zoom, color = [rgba(YELLOW, k == PICKED ? 1 : 1 - way) for k in 1:40])
    return ax
end
const BARE = (; xticksvisible = false, yticksvisible = false, xticklabelsvisible = false, yticklabelsvisible = false, bottomspinevisible = false, leftspinevisible = false)
const FORTY = "One command draws all 40 markers: the same two triangles at 40 positions."
close_pixels!(f; z = 0) = pixels!(f, "marker", Point2f(CLOSE[1]), ZOOM; z)
step!(f -> (close_pixels!(f); say!(f, FORTY)); seconds = 0.6, hold = 0.2)
# The marker itself takes the place of its pixels. The gaps between them must hide it at first.
step!(; seconds = 0, hold = 0, split = false) do f
    closer!(f, 1)
    (x, y), (w, h) = CLOSE
    area!(f, [(x, y), (x + w, y), (x + w, y + h), (x, y + h)], "behind the pixels"; color = GROUND, z = 199)
    close_pixels!(f; z = 200)
    say!(f, FORTY)
end
step!(f -> (closer!(f, 1); say!(f, FORTY)); hold = 0)
sweep!((f, share) -> (closer!(f, 1 - share); say!(f, FORTY)), 10; seconds = 2.2, hold = 0)
step!(; seconds = 0.7, hold = 3) do f
    closer!(f, 0; ticks = true)
    code!(f, "DRAW 4 40", (80, 560); size = 30, color = ORANGE)
    txt!(f, "4 corners, 40 markers", (80, 520); size = 18, color = DIM)
    say!(f, FORTY)
end

# ## How a letter is drawn
slide!("How a letter is drawn")
const LETTER_BOX = (Point2f(190, 170), 430f0)
on_letter(p) = LETTER_BOX[1] + Point2f(p[1], 1 - p[2]) * LETTER_BOX[2]
rises((a, _, b)) = b[2] < a[2]
function letter!(f; ways = false, controls = false, alpha = 1, width = 3)
    for (n, piece) in enumerate(CURVES)
        color = !ways ? INK : piece[1][2] == piece[3][2] ? DIM : rises(piece) ? BLUE : PINK
        line!(f, [on_letter(curve_point(piece, t)) for t in range(0, 1; length = 9)], "curve $n"; color, alpha, width)
    end
    controls || return
    segments!(f, [on_letter(p) for (a, c, b) in CURVES for p in (a, c, c, b)], "handles"; color = "#6b6b7a", width = 1.2)
    dots!(f, [on_letter(c) for (_, c, _) in CURVES], "controls"; color = ORANGE, size = 8)
    dots!(f, [on_letter(a) for (a, _, _) in CURVES], "ends"; color = INK, size = 9)
end
# `covered_share` of `curves.wgsl`: the share of a rectangle that the outline encloses.
function covered_share(low, size)
    area(x) = (c = clamp(x, 0, 1); 0.5c * c + max(x - 1, 0))
    function x_at(a, c, b, y)
        k, h = a[2] - 2c[2] + b[2], c[2] - a[2]
        root = sqrt(max(h * h - k * (a[2] - y), 0))
        q = h + (b[2] > a[2] ? root : -root)
        t = q == 0 ? 0.0 : clamp((y - a[2]) / q, 0, 1)
        return (1 - t) * ((1 - t) * a[1] + t * c[1]) + t * ((1 - t) * c[1] + t * b[1])
    end
    sum = 0.0
    for piece in CURVES
        a, c, b = map(p -> Vec2d(p - low) / size, piece)
        start, stop = clamp(a[2], 0, 1), clamp(b[2], 0, 1)
        start == stop && continue
        left, right = 1 - x_at(a, c, b, start), 1 - x_at(a, c, b, stop)
        d = right - left
        sum += (stop - start) * (abs(d) < 1e-3 ? clamp(0.5 * (left + right), 0, 1) : (area(right) - area(left)) / d)
    end
    return min(abs(sum), 1)
end
using WgpuMakie.Makie.GeometryBasics: Vec2d
const LETTER_PIXELS = 12
const LETTER_GRID = [Vec2f(i, j) / LETTER_PIXELS for j in 0:(LETTER_PIXELS - 1) for i in 0:(LETTER_PIXELS - 1)]
const LETTER_SHARES = [covered_share(low, 1 / LETTER_PIXELS) for low in LETTER_GRID]
letter_pixels!(f, share) = dots!(f, [on_letter(low .+ 0.5f0 / LETTER_PIXELS) for low in LETTER_GRID], "letter pixels"; color = [mix_colors("#17171d", INK, share * s) for s in LETTER_SHARES], marker = Rect, size = LETTER_BOX[2] / LETTER_PIXELS - 2)
step!(f -> (letter!(f); say!(f, "This font stores the outline of each letter.")); seconds = 1.4, hold = 1.8)
step!(; seconds = 1, hold = 3.6) do f
    letter!(f; controls = true)
    for (n, (color, what)) in enumerate(((INK, "start and end of a curve"), (ORANGE, "the point that bends it")))
        dots!(f, [(760, 540 - 40 * (n - 1))], "key $n"; color, size = 10)
        txt!(f, what, (782, 540 - 40 * (n - 1)); size = 20)
    end
    txt!(f, "$(length(CURVES)) curves", (753, 430); size = 26)
    say!(f, "The outline consists of curves, and three points define each curve.")
end
step!(; seconds = 1, hold = 3) do f
    letter_pixels!(f, 0)
    letter!(f; ways = true)
    for (n, (color, what)) in enumerate(((BLUE, "the outline goes up"), (PINK, "the outline goes down")))
        line!(f, [(748, 540 - 40 * (n - 1)), (772, 540 - 40 * (n - 1))], "key line $n"; color, width = 4)
        txt!(f, what, (782, 540 - 40 * (n - 1)); size = 20)
    end
    say!(f, "The outline encloses the area that has to be filled.")
end
step!(; seconds = 1, hold = 3.2) do f
    letter_pixels!(f, 1)
    letter!(f; ways = true, alpha = 0.8, width = 2)
    say!(f, "For each pixel, a shader computes how much of it lies inside the outline.")
end
step!(; seconds = 1.2, hold = 3.2) do f
    letter_pixels!(f, 1)
    for (n, size) in enumerate((14, 28, 56, 112, 224))
        txt!(f, string(LETTER), ((700, 740, 800, 890, 1040)[n], 250); size, align = (:left, :baseline), name = "letter $n")
    end
    say!(f, "So the letter is sharp at every size.")
end

# ## A million points
slide!("A million points")
# A line with a million points, about 1000 pixels wide, so that 1024 points share each column of pixels. The graphics card then looks at blocks of 256
# points, because they are narrower than half a pixel: see `thinning.wgsl`.
const BLOCK, IN_COLUMN, MILLION = 256, 1024, 1_000_000
noisy_walk(k) = height_after(k) + 14 * chance(k, Int32(0))
const LONG = noisy_walk.(Int32(0):Int32(MILLION - 1))
"The four of `points` that `thinning.wgsl` keeps for a block: the first, the last, the lowest and the highest."
kept(points, heights) = sort!(unique!([first(points), last(points), points[argmin(heights[points])], points[argmax(heights[points])]]))
# Three columns of the line, which the slide enlarges.
const COLUMN = 600
const WALK = LONG[(IN_COLUMN * COLUMN + 1):(IN_COLUMN * (COLUMN + 3))]
const BLOCKS = length(WALK) ÷ BLOCK
range_of(block) = (1 + BLOCK * (block - 1)):(BLOCK * block)
const KEPT = reduce(vcat, [kept(range_of(b), WALK) for b in 1:BLOCKS])

"Where point `k` of `heights` is in a rectangle from its lower left corner."
function in_box(k, heights, (x, y), (w, h))
    low, high = extrema(heights)
    return Point2f(x + w * (k - 1) / (length(heights) - 1), y + h * (heights[k] - low) / (high - low))
end
const WHOLE = ((150, 190), (length(LONG) / IN_COLUMN, 380))
const CLOSE = ((120, 190), (1040, 350))
on_line(k) = in_box(k, WALK, CLOSE...)
"A line between two heads that says how wide something is."
function width!(f, left, right, y, text, name)
    middle, room = (left + right) / 2, 9 * length(text) / 2 + 12
    for (from, to, side) in ((middle - room, left, "left"), (middle + room, right, "right"))
        arrow!(f, (from, y), (to, y), "$name $side"; width = 1.5, size = 9)
    end
    txt!(f, text, (middle, y); size = 18, color = INK, align = (:center, :center), name = "$name text")
end
walk!(f; color = BLUE, alpha = 1) = line!(f, on_line.(eachindex(WALK)), "walk"; color, alpha, width = 1.2)

# The whole line. Its points would be a file of 8 MB, so the graphics card of the reader computes them, with `noisy_walk`. WgpuMakie then chooses those to draw.
million_points(now, i) = (k = unsafe_trunc(Int32, i) - Int32(1); (; positions = now.corner + now.scale .* Vec2f(k, noisy_walk(k) - now.low)))
stand_still(now, i) = (; rounds = now.rounds[i])
function whole!(f)
    low, high = extrema(LONG)
    (x, y), (w, h) = WHOLE
    line = line!(f, fill(Point2f(x, y), MILLION), "whole line"; color = BLUE, width = 1.2)
    WgpuMakie.play!(f, Shader(line => WgpuMakie.Animation(; elements = stand_still, start = million_points, state = (; rounds = [0.0f0]),
        parameters = (; corner = Vec2f(x, y), scale = Vec2f(w / (MILLION - 1), h / (high - low)), low))))
    width!(f, x, x + w, 135, "about 1,000 pixels", "whole width")
    ## The three columns, as narrow as they are here, with the box that grows with them.
    left = x + COLUMN
    ys = [y + h * (v - low) / (high - low) for v in WALK]
    line!(f, [Point2f(left + 3 * (k - 1) / (length(WALK) - 1), ys[k]) for k in eachindex(WALK)], "walk"; color = BLUE, width = 1.2)
    return (left, minimum(ys)), (3, maximum(ys) - minimum(ys))
end
frame!(f, (x, y), (w, h)) = line!(f, [(x, y), (x + w, y), (x + w, y + h), (x, y + h), (x, y), (x + w, y)], "enlarged part"; color = ORANGE, width = 1.5, z = 60)
step!(; seconds = 1.2, hold = 2.4) do f
    whole!(f)
    say!(f, "This line has a million points.")
end
const ENLARGED = "This part of the line is three pixels wide on the screen. Each pixel has 1,024 points."
step!(; seconds = 0.6, hold = 0.8) do f
    (x, y), (w, h) = whole!(f)
    frame!(f, (x - 4, y - 8), (w + 8, h + 16))
    say!(f, ENLARGED)
end
function columns!(f)
    (x, _), (w, _) = CLOSE
    for k in 0:2
        left, right = x + w * k / 3, x + w * (k + 1) / 3
        area!(f, [(left, 165), (right, 165), (right, 565), (left, 565)], "column $k"; color = isodd(k) ? "#0b0b0e" : "#17171d")
        width!(f, left, right, 592, "1 pixel", "pixel $k")
        txt!(f, "1,024 points", ((left + right) / 2, 140); size = 18, color = DIM, align = (:center, :center), name = "count $k")
    end
end
step!(; seconds = 1.8, hold = 3.4) do f
    columns!(f); walk!(f)
    frame!(f, (120, 165), (1040, 400))
    say!(f, ENLARGED)
end
function blocks!(f; dots)
    for b in 1:BLOCKS
        places = on_line.(range_of(b))
        low, high = extrema(last, places)
        box!(f, (places[1][1] + 1, low - 6), (places[end][1] - places[1][1] - 2, high - low + 12), "block $b"; fill = nothing, border = "#77778a", r = 4)
    end
    dots && dots!(f, on_line.(KEPT), "kept"; color = ORANGE, size = 11, z = 50)
end
step!(; seconds = 1, hold = 2.2) do f
    columns!(f); walk!(f; alpha = 0.35); blocks!(f; dots = false)
    say!(f, "The graphics card divides the line into sections that are narrower than a pixel.")
end
step!(; seconds = 1, hold = 3) do f
    columns!(f); walk!(f; alpha = 0.35); blocks!(f; dots = true)
    say!(f, "Of each section, it keeps the first, last, lowest and highest point.")
end
picture!()
step!(; seconds = 1, hold = 3) do f
    columns!(f)
    line!(f, on_line.(KEPT), "thinned"; color = ORANGE, width = 2)
    dots!(f, on_line.(KEPT), "kept"; color = ORANGE, size = 11, z = 50)
    say!(f, "It draws a line through these $(length(KEPT)) points, instead of all 3,072.")
end
# Both lines, `width` units wide: the full one at the left, the thinned one at the right.
function side_by_side!(f, width)
    for (name, ks, x, color, what) in (("walk", eachindex(WALK), 370, BLUE, "3,072 points"), ("thinned", KEPT, 910, ORANGE, "$(length(KEPT)) points"))
        line!(f, [Point2f(x + (on_line(k)[1] - 640) * width / 1040, on_line(k)[2]) for k in ks], name; color, width = 1.2)
        txt!(f, what, (x, 610); size = 20, align = (:center, :center), color)
    end
end
step!(f -> (side_by_side!(f, 480); say!(f, "The left line goes through all points, the right one only through those that were kept.")); seconds = 1.2, hold = 2)
step!(f -> (side_by_side!(f, 3); say!(f, "At their real width of three pixels, both look the same.")); seconds = 2.4, hold = 3)

# ## Between two figures
slide!("Between two figures")
const TWO = ((140, 170), (1000, 430))
in_two(x, y, log) = Point2f(TWO[1][1] + TWO[2][1] * x / 10, TWO[1][2] + TWO[2][2] * (log ? log10(y) / 3 : y / 1000))
const HOLLOW = (; strokewidth = 1.5)
function between!(f, t; ways = true, formula = true)
    dots!(f, [in_two(XS[k], YS[k], false) for k in 1:40], "ghosts a"; color = "#00000000", size = 15, strokewidth = 1.5, strokecolor = rgba(BLUE, 0.8))
    dots!(f, [in_two(XS[k], YS[k], true) for k in 1:40], "ghosts b"; color = "#00000000", size = 15, strokewidth = 1.5, strokecolor = rgba(PINK, 0.8))
    ways && segments!(f, [p for k in 1:40 for p in (in_two(XS[k], YS[k], false), in_two(XS[k], YS[k], true))], "ways"; color = "#3a3a46", width = 1.2)
    a, b = [in_two(XS[k], YS[k], false) for k in 1:40], [in_two(XS[k], YS[k], true) for k in 1:40]
    dots!(f, a .+ (b .- a) .* Float32(t), "points between"; color = YELLOW, size = 11)
    formula || return
    code!(f, "a + (b - a) * t", (140, 655); size = 26)
    line!(f, [(560, 655), (900, 655)], "track"; color = LINE, width = 4)
    dots!(f, [(560 + 340t, 655)], "t"; color = INK, size = 18)
    code!(f, "t = 0", (545, 655); size = 18, color = DIM, align = (:right, :center))
    code!(f, "1", (916, 655); size = 18, color = DIM)
end
step!(f -> (dots!(f, [in_two(XS[k], YS[k], false) for k in 1:40], "points between"; color = YELLOW, size = 11); say!(f, "Here is a figure,")); seconds = 1.2, hold = 1.2)
step!(f -> (dots!(f, [in_two(XS[k], YS[k], true) for k in 1:40], "points between"; color = YELLOW, size = 11); say!(f, "and here is another one.")); seconds = 1.4, hold = 1.2)
const MIXES = "The graphics card has the positions of both, and computes a position between them for every frame."
step!(f -> (between!(f, 1); say!(f, MIXES)); seconds = 1, hold = 0.6)
step!(f -> (between!(f, 0); say!(f, MIXES)); seconds = 2, hold = 0.6)
step!(f -> (between!(f, 1); say!(f, MIXES)); seconds = 2, hold = 1.6)
# The two steps that follow add two figures each: the old parts leave, and the new ones appear.
const ALL_FIGURES = COUNT[] + 4
step!(; seconds = 1.4, hold = 3) do f
    txt!(f, "$ALL_FIGURES Makie figures", (W / 2, 390); size = 62, align = (:center, :center), change = :write, name = "count")
    say!(f, "This presentation consists of these figures. The graphics card computes the frames between them.")
end
step!(; seconds = 1.4, hold = 2.5) do f
    code!(f, "scatter(x, y)", (W / 2, 655); size = 34, align = (:center, :center), name = "code")
    points!(example!(f, (350, 140), (580, 450)))
end
@assert COUNT[] == ALL_FIGURES
