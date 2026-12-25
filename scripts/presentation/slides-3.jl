# ## A marker is two triangles
slide!("A marker is two triangles")
# The marker `PICKED` of the plot, which is a circle of 10 pixels, and the pixels around it.
const SPOT_OF_MARKER = Point2f(place_of_example(RIGHT..., PICKED)...)
const FIRST_PIXEL = floor.(SPOT_OF_MARKER) .- 7
const PIXELS_AROUND = [FIRST_PIXEL + Point2f(i, j) for j in 0:14 for i in 0:14]
const ZOOM = 36
const MIDDLE = Point2f(400, 385)
at_zoom(p) = MIDDLE + (Point2f(p) - SPOT_OF_MARKER) * ZOOM
# The square of 15 x 15 pixels, magnified.
const CLOSE = (Tuple(at_zoom(FIRST_PIXEL)), (15ZOOM, 15ZOOM))
"""
The axis on the way to one marker, for `share` from 0 to 1: its place goes from `RIGHT` to `CLOSE`, its limits to the 15 x 15 pixels around the
marker, and all markers grow with the zoom.
"""
function closer!(f, share; ticks = false)
    zoom = ZOOM^share
    way = (zoom - 1) / (ZOOM - 1)
    place, size = RIGHT[1] .+ (CLOSE[1] .- RIGHT[1]) .* share, RIGHT[2] .+ (CLOSE[2] .- RIGHT[2]) .* share
    spot = SPOT_OF_MARKER + (MIDDLE - SPOT_OF_MARKER) * share
    ## One unit of the figure is this much in x and y.
    unit = (10, 1000) ./ RIGHT[2] ./ zoom
    low = (XS[PICKED], YS[PICKED]) .- (spot .- place) .* unit
    high = low .+ size .* unit
    ax = example!(f, place, size; limits = (low[1], high[1], low[2], high[2]), xticks = 0:2:10, yticks = 0:250:1000, (ticks ? (;) : BARE)...)
    points!(ax; size = 10zoom, color = [rgba(YELLOW, k == PICKED ? 1 : 1 - way) for k in 1:40])
    return ax
end
const BARE = (; xticksvisible = false, yticksvisible = false, xticklabelsvisible = false, yticklabelsvisible = false, bottomspinevisible = false, leftspinevisible = false)
# The distance from the middle of a pixel to the edge of the circle, and the share that `shapes.wgsl` gives the pixel.
inside(pixel) = 5 - norm(pixel .+ 0.5f0 - SPOT_OF_MARKER)
smooth_step(low, high, x) = (t = clamp((x - low) / (high - low), 0, 1); t^2 * (3 - 2t))
marker_share(pixel) = smooth_step(-0.7071, 0.7071, inside(pixel))
function pixels!(f; filled = 0, corners = 0, numbers = false, z = 0)
    at = at_zoom
    ## Over the marker, the gaps between the pixels must hide it.
    z > 0 && area!(f, [CLOSE[1], CLOSE[1] .+ (15ZOOM, 0), CLOSE[1] .+ (15ZOOM, 15ZOOM), CLOSE[1] .+ (0, 15ZOOM)], "behind the pixels"; color = GROUND, z = z - 1)
    dots!(f, [at(p .+ 0.5f0) for p in PIXELS_AROUND], "pixels"; color = [mix_colors("#17171d", YELLOW, filled * marker_share(p)) for p in PIXELS_AROUND], size = ZOOM - 1.5, marker = Rect, z)
    corner = [at(SPOT_OF_MARKER + Point2f(x, y)) for (x, y) in ((-6, -6), (6, -6), (-6, 6), (6, 6))]
    if corners > 0
        line!(f, corner[[1, 2, 3, 1]], "first triangle"; color = BLUE, alpha = corners, width = 3)
        line!(f, corner[[2, 4, 3, 2]], "second triangle"; color = PINK, alpha = corners, width = 3)
        dots!(f, corner, "corners"; size = 13, color = INK, alpha = corners)
    end
    numbers || return
    line!(f, [at(SPOT_OF_MARKER + 5 * Point2f(cos(a), sin(a))) for a in range(0, 2pi; length = 90)], "circle"; color = ORANGE, width = 2.5)
end
const TRIANGLES = "The graphics card draws triangles. A marker is a rectangle of two."
const LOOK = "Look closely at one marker."
step!(f -> (ring!(closer!(f, 0; ticks = true)); say!(f, LOOK)); seconds = 1.2, hold = 0.8)
step!(f -> (closer!(f, 0); say!(f, LOOK)); hold = 0)
sweep!((f, share) -> (closer!(f, share); say!(f, LOOK)), 10; seconds = 2.6, hold = 0.6)
# The pixels appear over the marker.
step!(f -> (closer!(f, 1); pixels!(f; filled = 1, z = 200); say!(f, LOOK)); hold = 0)
step!(f -> (pixels!(f; filled = 1); say!(f, LOOK)); seconds = 0, hold = 0, split = false)
step!(; hold = 1.6) do f
    pixels!(f; filled = 1)
    txt!(f, "one square is one pixel", (780, 600); size = 20, color = DIM)
    say!(f, LOOK)
end
step!(; seconds = 1, hold = 3) do f
    pixels!(f; corners = 1)
    txt!(f, "4 corners", (780, 480); size = 26)
    txt!(f, "2 triangles", (780, 440); size = 26)
    say!(f, TRIANGLES)
end
const SAMPLES = [p for p in PIXELS_AROUND if p[2] == FIRST_PIXEL[2] + 7 && p[1] - FIRST_PIXEL[1] in (7, 10, 11, 12, 13)]
function shares!(f, sentence; filled)
    pixels!(f; corners = 0.35, filled, numbers = true)
    at = at_zoom
    for (n, p) in enumerate(SAMPLES)
        y = 600 - 74 * (n - 1)
        d = inside(p)
        dots!(f, [(800, y)], "sample $n"; marker = Rect, size = 40, color = mix_colors("#17171d", YELLOW, filled * marker_share(p)), strokewidth = 1, strokecolor = rgba(LINE))
        code!(f, string(round(d; digits = 1), " px"), (930, y); size = 21, align = (:right, :center), name = "distance $n", change = :fade)
        filled > 0 && code!(f, string(round(Int, 100marker_share(p)), " %"), (1090, y); size = 21, align = (:right, :center), color = YELLOW, name = "share $n", change = :fade)
        dots!(f, [at(p .+ 0.5f0)], "at sample $n"; size = 7, color = INK)
    end
    txt!(f, "inside the circle", (930, 645); size = 17, color = DIM, align = (:right, :center))
    filled > 0 && txt!(f, "color", (1090, 645); size = 17, color = DIM, align = (:right, :center))
    say!(f, sentence)
end
step!(f -> shares!(f, "For each pixel, a small program computes how far it lies inside the circle."; filled = 0); seconds = 1, hold = 3)
step!(f -> shares!(f, "Pixels at the edge get a part of the color, which makes the edge smooth."; filled = 1); seconds = 1, hold = 3.4)
const FORTY = "One command draws the same 4 corners 40 times, with another position each time."
step!(f -> (pixels!(f; filled = 1); say!(f, FORTY)); seconds = 0.6, hold = 0.2)
step!(f -> (closer!(f, 1); pixels!(f; filled = 1, z = 200); say!(f, FORTY)); seconds = 0, hold = 0, split = false)
step!(f -> (closer!(f, 1); say!(f, FORTY)); hold = 0)
sweep!((f, share) -> (closer!(f, 1 - share); say!(f, FORTY)), 10; seconds = 2.2, hold = 0)
step!(; seconds = 0.7, hold = 3) do f
    closer!(f, 0; ticks = true)
    code!(f, "DRAW 4 40", (80, 560); size = 30, color = ORANGE)
    txt!(f, "4 corners, 40 markers", (80, 520); size = 18, color = DIM)
    say!(f, FORTY)
end

# ## A letter is a list of curves
slide!("A letter is a list of curves")
const LETTER = 'a'
# The pieces that WgpuMakie gives the viewer: the start, the control point and the end of each parabola, from 0 to 1 and with y downwards.
const CURVES = let atlas = Makie.get_texture_atlas()
    _, letter, font = Makie.get_marker_hash(atlas, LETTER, Makie.to_font(SANS))
    WgpuMakie.outline_pieces(WgpuMakie._atlas_outline(atlas, letter, font))
end
println(length(CURVES), " curves in the letter")
const LETTER_BOX = (Point2f(190, 170), 430f0)
on_letter(p) = LETTER_BOX[1] + Point2f(p[1], 1 - p[2]) * LETTER_BOX[2]
curve_point((a, c, b), t) = (1 - t)^2 * a + 2t * (1 - t) * c + t^2 * b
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
step!(f -> (letter!(f); say!(f, "A font describes each letter by its outline.")); seconds = 1.4, hold = 1.8)
step!(; seconds = 1, hold = 3.6) do f
    letter!(f; controls = true)
    for (n, (color, what)) in enumerate(((INK, "start and end of a curve"), (ORANGE, "the point that bends it")))
        dots!(f, [(760, 540 - 40 * (n - 1))], "key $n"; color, size = 10)
        txt!(f, what, (782, 540 - 40 * (n - 1)); size = 20)
    end
    txt!(f, "$(length(CURVES)) curves", (753, 430); size = 26)
    say!(f, "The outline is a list of curves, and three points describe each one.")
end
step!(; seconds = 1, hold = 3) do f
    letter_pixels!(f, 0)
    letter!(f; ways = true)
    for (n, (color, what)) in enumerate(((BLUE, "goes up"), (PINK, "goes down")))
        line!(f, [(748, 540 - 40 * (n - 1)), (772, 540 - 40 * (n - 1))], "key line $n"; color, width = 4)
        txt!(f, what, (782, 540 - 40 * (n - 1)); size = 20)
    end
    say!(f, "The area between the curves is the letter.")
end
step!(; seconds = 1, hold = 3.2) do f
    letter_pixels!(f, 1)
    letter!(f; ways = true, alpha = 0.8, width = 2)
    say!(f, "Each pixel computes how much of it the curves enclose.")
end
step!(; seconds = 1.2, hold = 3.2) do f
    letter_pixels!(f, 1)
    for (n, size) in enumerate((14, 28, 56, 112, 224))
        txt!(f, string(LETTER), ((700, 740, 800, 890, 1040)[n], 250); size, align = (:left, :baseline), name = "letter $n")
    end
    say!(f, "The curves stay sharp at every size.")
end

# ## A million points
slide!("A million points")
# A line with a million points, about 1000 pixels wide, so that 1024 points share each column of pixels. The graphics card looks at blocks of 256 points.
const BLOCK, IN_COLUMN = 256, 1024
Random.seed!(4)
const LONG = cumsum(randn(1_000_000)) .+ 14 .* randn(1_000_000)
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

# The whole line. It is drawn as WgpuMakie draws it, with four points for each column of pixels.
function whole!(f)
    thin = reduce(vcat, [kept(k:min(k + IN_COLUMN - 1, length(LONG)), LONG) for k in 1:IN_COLUMN:length(LONG)])
    low, high = extrema(LONG)
    (x, y), (w, h) = WHOLE
    line!(f, [Point2f(x + w * (k - 1) / (length(LONG) - 1), y + h * (LONG[k] - low) / (high - low)) for k in thin], "whole line"; color = BLUE, width = 1.2)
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
const ENLARGED = "Here are three pixels of its width, enlarged. Each holds 1,024 points."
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
function blocks!(f)
    for b in 1:BLOCKS
        places = on_line.(range_of(b))
        low, high = extrema(last, places)
        box!(f, (places[1][1] + 1, low - 6), (places[end][1] - places[1][1] - 2, high - low + 12), "block $b"; fill = nothing, border = "#77778a", r = 4)
    end
    dots!(f, on_line.(KEPT), "kept"; color = ORANGE, size = 11, z = 50)
end
step!(; seconds = 1, hold = 3.6) do f
    columns!(f); walk!(f; alpha = 0.35); blocks!(f)
    say!(f, "Of every 256 points, the graphics card keeps the first, last, lowest and highest.")
end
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
step!(f -> (side_by_side!(f, 480); say!(f, "On the left are all the points, on the right those that it keeps.")); seconds = 1.2, hold = 2)
step!(f -> (side_by_side!(f, 3); say!(f, "Three pixels wide, as on the screen, both look the same.")); seconds = 2.4, hold = 3)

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
const MIXES = "The graphics card holds the numbers of both, and mixes them for every picture."
step!(f -> (between!(f, 1); say!(f, MIXES)); seconds = 1, hold = 0.6)
step!(f -> (between!(f, 0); say!(f, MIXES)); seconds = 2, hold = 0.6)
step!(f -> (between!(f, 1); say!(f, MIXES)); seconds = 2, hold = 1.6)
# The two steps that follow add two figures each: the old parts leave, and the new ones appear.
const ALL_FIGURES = COUNT[] + 4
step!(; seconds = 1.4, hold = 3) do f
    txt!(f, "$ALL_FIGURES Makie figures", (W / 2, 390); size = 62, align = (:center, :center), change = :write, name = "count")
    say!(f, "They make up this presentation. The graphics card draws the moments between them.")
end
step!(; seconds = 1.4, hold = 2.5) do f
    code!(f, "scatter(x, y)", (W / 2, 655); size = 34, align = (:center, :center), name = "code")
    points!(example!(f, (350, 140), (580, 450)))
end
@assert COUNT[] == ALL_FIGURES
