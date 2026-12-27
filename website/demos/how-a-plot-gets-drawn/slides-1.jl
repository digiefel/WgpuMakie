# ## The example: 40 pairs of numbers, of which y grows by powers of ten.
Random.seed!(11)
const XS = sort(round.(collect(range(0.4, 9.6; length = 40)) .+ 0.1 .* randn(40); digits = 2))
const YS = round.(10 .^ (0.29 .* XS .+ 0.13 .* randn(40)); digits = 1)
const BACK = "#131318"
const LIMITS = (0, 10, 0, 1000)
points!(ax; color = YELLOW, size = 10, xs = XS, ys = YS) = named!(scatter!(ax, xs, ys; color = color isa AbstractVector ? color : fill(rgba(color), length(xs)), markersize = size, marker = Circle), "points")
function example!(f, place, size; name = "plot", options...)
    ax = axis!(f, place, size, name; limits = LIMITS, backgroundcolor = BACK, options...)
    return ax
end

# ## One line of code
slide!("One line of code")
step!(f -> nothing; seconds = 0.01, hold = 0.2)
step!(f -> code!(f, "scatter(x, y)", (W / 2, 390); size = 64, align = (:center, :center), name = "code"); seconds = 1.6, hold = 0.8)
step!(; seconds = 1.4, hold = 2.2) do f
    code!(f, "scatter(x, y)", (W / 2, 655); size = 34, align = (:center, :center), name = "code")
    points!(example!(f, (350, 140), (580, 450)))
    say!(f, "This line of Julia draws a scatter plot.")
end
const STATIONS = (("Makie", "computes the plot"), ("WgpuMakie", "sends draw commands"), ("Graphics card", "computes the pixels"))
function stations!(f, shown; lit = 0)
    for (k, (name, does)) in enumerate(STATIONS)
        k <= shown || continue
        x = 325 + 215 * (k - 1)
        box!(f, (x, 345), (170, 70), name; border = lit == k ? INK : LINE)
        txt!(f, name, (x + 85, 380); align = (:center, :center), size = 21, name = "station $k")
        txt!(f, does, (x + 85, 318); align = (:center, :center), size = 16, color = DIM)
        arrow!(f, (x - 38, 380), (x - 7, 380), "way $k")
    end
end
function row!(f, shown; code = true)
    code ? code!(f, "scatter(x, y)", (85, 380); size = 23, name = "code") : code!(f, "scatter(x, y)", (W / 2, 655); size = 34, align = (:center, :center), name = "code")
    stations!(f, shown)
    points!(example!(f, (995, 300), (205, 170); xticks = 0:5:10, yticks = 0:500:1000, xticklabelsize = 13, yticklabelsize = 13); size = 5)
    shown == 3 && arrow!(f, (927, 380), (952, 380), "way 4")
end
step!(f -> row!(f, 0; code = false); seconds = 1.2, hold = 0)
step!(; seconds = 1.2, hold = 0.4) do f
    row!(f, 0)
    say!(f, "What happens between this code and the finished plot?")
end
foreach(k -> step!(; seconds = 0.7, hold = k == 3 ? 2.2 : 0.6) do f
    row!(f, k)
    say!(f, "What happens between this code and the finished plot?")
end, 1:3)

# ## Points and attributes
slide!("Points and attributes")
const PAGE = 8   # rows of the table that are visible at once
row_y(row) = 556 - 48 * (row - 1)
numbers_of(pairs) = [string(values[k]) for k in pairs for values in (XS, YS)]
const COLUMNS = ((118, BLUE), (238, PINK))   # the right edges of x and y in the table
# The three dots below the table, which stand for the pairs that it has no room for.
const DOTS = [Point2f(178, y) for y in (184, 175, 166)]
"The first rows of the table of x and y, and three dots for the rest. `shade` says how bright they are."
function table!(f; shade = 1)
    code!(f, "x", (118, 598); color = BLUE, size = 24, align = (:right, :center), change = :fade)
    code!(f, "y", (238, 598); color = PINK, size = 24, align = (:right, :center), change = :fade)
    places = [Point2f(x, row_y(k)) for k in 1:PAGE for (x, _) in COLUMNS]
    colors = [rgba(color, shade) for k in 1:PAGE for (_, color) in COLUMNS]
    named!(text!(f.scene, places; text = numbers_of(1:PAGE), fontsize = 20, font = MONO, align = (:right, :center), color = colors), "table", :fade)
    dots!(f, DOTS, "table dots"; color = INK, alpha = shade, size = 4)
end
place_of_example(ax_place, ax_size, k; log = false, xs = XS, ys = YS) = (ax_place[1] + ax_size[1] * xs[k] / 10, ax_place[2] + ax_size[2] * ys[k] / 1000)
const RIGHT = ((420, 140), (780, 450))
const LETTER_WIDTH = 26 * 0.6   # of JuliaMono at size 26
line_of_code!(f; x = 80) = code!(f, "scatter(x, y)", (x, 665); size = 26, name = "code")
step!(; seconds = 1.4, hold = 1.6) do f
    line_of_code!(f); table!(f); example!(f, RIGHT...)
    say!(f, "x and y are two lists of 40 numbers.")
end
mix_colors(a, b, t) = (a = rgba(a); b = rgba(b); RGBAf(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1))
step!(; hold = 0.2) do f
    line_of_code!(f); table!(f); example!(f, RIGHT...)
    say!(f, "Each pair of numbers becomes a point.")
end
# The eight pairs in the table and the three dots below it turn into the 40 points on the way to the plot. The first eight points begin without a size
# between the two numbers of their pair, and the others are the three dots.
figure = figure_of() do f
    line_of_code!(f); table!(f; shade = 0.35); example!(f, RIGHT...)
    say!(f, "Each pair of numbers becomes a point.")
end
"One text for each letter of the first numbers in a column, whose right edge is at `x`. A letter stands exactly on its place, so it stays there until it leaves."
function letters!(values, x, color)
    numbers = string.(values[1:PAGE])
    places = [Point2f(x - 12 * (length(number) - n + 1), row_y(k) - 7.29) for (k, number) in enumerate(numbers) for n in eachindex(number)]
    return text!(figure.scene, places; text = [string(letter) for number in numbers for letter in number], color, fontsize = 20, font = MONO, align = (:left, :baseline))
end
x_letters, y_letters = letters!(XS, 118, BLUE), letters!(YS, 238, PINK)
points = scatter!(figure.scene, [[Point2f(178, row_y(k)) for k in 1:PAGE]; [DOTS[mod1(k, 3)] for k in (PAGE + 1):length(XS)]];
    markersize = [k <= PAGE ? 0 : 4 for k in eachindex(XS)], color = [k <= PAGE ? YELLOW : INK for k in eachindex(XS)], marker = Circle)
foreach(plot -> translate!(plot, 0, 0, 200), (x_letters, y_letters, points))   # in front of the axis

# The pairs leave one after the other, from the top of the table down to the three dots, and a longer way takes more time.
function fly(before, after, moment, i)
    pair = (i - 1) ÷ after.letters             # 0 for the first pair, 39 for the last
    start = 0.65f0 * sqrt(pair / 39.0f0)
    way = after.positions[i] - before.positions[i]
    share = clamp((moment - start) / (0.15f0 + 0.1f0 * hypot(way[1], way[2])), 0.0f0, 1.0f0)
    share = share * share * (3 - 2share)       # begin and end slowly
    return (; positions = before.positions[i] + share * way, markersize = before.markersize[i] + share * (after.markersize[i] - before.markersize[i]))
end
flight(letters) = Transition(elements = fly, parameters = (; letters))
goals = [Point2f(place_of_example(RIGHT..., k)) for k in eachindex(XS)]
# A letter of size 0 has lost its shape, so the letters end with size 1.
goals_of(letters) = repeat(goals[1:PAGE]; inner = length(letters.text[]) ÷ PAGE)
play!(figure, Shader(x_letters => flight(4), y_letters => flight(3), points => flight(1)); duration = 2.4, ease = "linear") do
    update!(x_letters, goals_of(x_letters); fontsize = 1)
    update!(y_letters, goals_of(y_letters); fontsize = 1)
    update!(points, goals; markersize = fill(10, 40), color = fill(YELLOW, 40))
end
# The same picture with the points as a plot of the axis.
step!(; seconds = 0, hold = 1.8, split = false) do f
    line_of_code!(f); table!(f; shade = 0.35); points!(example!(f, RIGHT...))
    say!(f, "Each pair of numbers becomes a point.")
end
const HEAT = [RGBAf(Makie.interpolated_getindex(Makie.to_colormap(["#5b6cff", "#c86bd8", "#ff9d5c", "#fff1c9"]), x / 10)) for x in XS]
function attributes!(f, step)
    table!(f)
    code!(f, "plot =", (80, 665); size = 26, leads = false)
    line_of_code!(f; x = 80 + 7 * LETTER_WIDTH)
    step >= 1 && code!(f, "plot.markersize = 24", (420, 665); size = 26, color = step == 1 ? INK : DIM)
    step >= 2 && code!(f, "plot.color = x", (780, 665); size = 26)
    points!(example!(f, RIGHT...); size = step >= 1 ? 24 : 10, color = step >= 2 ? HEAT : YELLOW)
    say!(f, "Size and color are attributes of the plot. A program can change them at any time.")
end
step!(f -> attributes!(f, 0); seconds = 1, hold = 0.8)
step!(f -> attributes!(f, 1); seconds = 1, hold = 1)
step!(f -> attributes!(f, 2); seconds = 1, hold = 2)

# ## A figure is made of primitives
slide!("A figure is made of primitives")
# A camera in front of the figure: with both angles 0, it shows the plane z = 0 as the figure is. It turns around the point `focus`.
struct Look
    yaw::Float64
    pitch::Float64
    focus::Point2f
    shift::Vec2f
    scale::Float64
end
const FAR = 2200.0
function matrices(look)
    a, b, c, d = cos(look.yaw), sin(look.yaw), cos(look.pitch), sin(look.pitch)
    turn = Mat4d(a, b * d, -b * c, 0, 0, c, d, 0, b, -a * d, a * c, 0, 0, 0, 0, 1)
    move(x, y, z) = Mat4d(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y, z, 1)
    view = move(0, 0, -FAR) * turn * move(-look.focus[1], -look.focus[2], 0)
    near, far = FAR / 4, 3FAR
    at = look.focus + look.shift
    projection = Mat4d(2look.scale * FAR / W, 0, 0, 0, 0, 2look.scale * FAR / H, 0, 0, 1 - 2at[1] / W, 1 - 2at[2] / H, (far + near) / (near - far), -1, 0, 0, 2far * near / (near - far), 0)
    return projection, view
end
function on_figure(look, p)
    projection, view = matrices(look)
    q = projection * view * Vec4d(p[1], p[2], p[3], 1)
    return Point2f((q[1] / q[4] + 1) / 2 * W, (q[2] / q[4] + 1) / 2 * H)
end
function space!(f, look, name)
    scene = LScene(f; bbox = BBox(0, W, 0, H), show_axis = false, scenekw = (; clear = false, camera = scene -> nothing))
    projection, view = matrices(look)
    Makie.set_proj_view!(Makie.camera(scene.scene), projection, view)
    return named!(scene, name)
end

# The primitives of a real axis, each in the units of the figure and with its height among the others.
const SPOT = ((400, 150), (480, 430))
const REAL_AXIS = with_theme(THEME) do
    f = Figure(; size = (W, H), figure_padding = 0)
    ax = example!(f, SPOT...)
    points!(ax)
    Makie.update_state_before_display!(f)
    f.content[1]
end
drawn_plots(plot) = WgpuMakie.drawn_by_viewer(plot) ? [plot] : reduce(vcat, drawn_plots.(plot.plots); init = Any[])
const AXIS_PLOTS = filter(p -> !isa(p, Makie.Text) ? p.visible[] : any(!isempty, p.attributes[:input_text][]), reduce(vcat, drawn_plots.(REAL_AXIS.blockscene.plots)))
layer_of(p::Mesh) = 0
layer_of(p::LineSegments) = p.transformation.model[][3, 4] < 0 ? 1 : 3
layer_of(p::Makie.Text) = 4
layer_of(p) = 0
const LAYERS = ("mesh" => "background", "linesegments" => "grid", "scatter" => "points", "linesegments" => "ticks and spines", "text" => "labels")
function apart!(f, share; names = false)
    look = Look(-0.74 * share, 0.28 * share, Point2f(640, 365), Vec2f(20, 26) * share, 1 - 0.32 * share)
    scene = space!(f, look, "apart")
    height(layer) = 200 * (layer - 2) * share
    raised(ps, layer) = [Point3f(p[1], p[2], height(layer)) for p in ps]
    (x, y), (w, h) = SPOT
    corners = Point2f[(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
    named!(mesh!(scene, raised(corners, 0), [GB.GLTriangleFace(1, 2, 3), GB.GLTriangleFace(1, 3, 4)]; color = rgba(share > 0 ? "#22222c" : BACK), shading = false), "background")
    for (n, p) in enumerate(AXIS_PLOTS)
        layer = layer_of(p)
        if p isa LineSegments
            points = p.attributes[:positions_transformed_f32c][]
            isempty(points) || named!(linesegments!(scene, raised(points, layer); color = rgba(layer == 1 ? (share > 0 ? "#4a4a58" : LINE) : (share > 0 ? INK : DIM)), linewidth = p.linewidth[]), "part $n")
        elseif p isa Makie.Text
            places = p.attributes[:positions_transformed_f32c][]
            named!(text!(scene, raised(places, layer); text = string.(p.attributes[:input_text][]), align = p.align[], fontsize = 16.0 + 12share, markerspace = :data, color = rgba(share > 0 ? INK : DIM), font = SANS), "part $n", :fade)
        end
    end
    at(k) = Point2f(x + w * XS[k] / 10, y + h * YS[k] / 1000)
    named!(scatter!(scene, raised(at.(1:40), 2); color = rgba(YELLOW), markersize = 10, marker = Circle), "points")
    names || return
    ## Where the line from each name ends: at a corner of the background and of the grid, at the highest point, at the upper end of the vertical spine and
    ## at the label 1000.
    highest = argmax(YS)
    label = only(place for p in AXIS_PLOTS if p isa Makie.Text for (place, text) in zip(p.attributes[:positions_transformed_f32c][], p.attributes[:input_text][]) if string(text) == "1000")
    ends = (Point2f(x + w, y + h), Point2f(x + w, y + h), at(highest), Point2f(x, y + h), Point2f(label[1] - 31, label[2] + 12))
    for (k, (kind, what)) in enumerate(LAYERS)
        place = on_figure(look, (ends[k]..., height(k - 1)))
        top = Point2f(place[1], isodd(k) ? 604 : 657)
        line!(f, [place + Vec2f(0, k == 3 ? 9 : 5), top], "to $k"; color = "#5a5a68", width = 1.2, change = :fade, z = 200)   # in front of the layers
        code!(f, kind, top + Vec2f(0, 34); size = 18, align = (:center, :center), color = GREEN, name = "kind $k", change = :fade)
        txt!(f, what, top + Vec2f(0, 13); size = 15, align = (:center, :center), color = DIM)
    end
end
const PARTS_SENTENCE = "A figure is made of different primitives: a mesh, line segments, points and text."
step!(; seconds = 1.2, hold = 0.3) do f
    points!(example!(f, SPOT...))
    say!(f, PARTS_SENTENCE)
end
# The same picture, now as primitives in space: one replaces the other at once.
step!(; seconds = 0, hold = 0, split = false) do f
    apart!(f, 0.0)
    say!(f, PARTS_SENTENCE)
end
sweep!(12; seconds = 3, hold = 0.1) do f, share
    apart!(f, share)
    say!(f, PARTS_SENTENCE)
end
step!(; hold = 3.2) do f
    apart!(f, 1.0; names = true)
    say!(f, PARTS_SENTENCE)
end

# Three recipes, and the primitives that Makie makes for each.
Random.seed!(5)
const GROUPS = repeat(1:3; inner = 70)
const MEASURED = randn(210) .* [0.5, 0.8, 0.6][GROUPS] .+ [1.6, 2.6, 2.1][GROUPS]
const RECIPES = (
    ("boxplot", ax -> boxplot!(ax, GROUPS, MEASURED; color = rgba(BLUE), whiskercolor = INK, mediancolor = GROUND, outliercolor = rgba(YELLOW), strokewidth = 1.5, strokecolor = INK, width = 0.6)),
    ("density", ax -> density!(ax, MEASURED; color = rgba(PINK, 0.45), strokewidth = 2.5, strokecolor = rgba(PINK))),
    ("stem", ax -> stem!(ax, 1:14, 2 .+ 1.4 .* sin.((1:14) ./ 2); color = rgba(YELLOW), stemcolor = DIM, trunkcolor = DIM, markersize = 11)),
)
function kinds_of(plot)
    names = String[]
    for p in drawn_plots(plot)
        haskey(p.attributes.outputs, :visible) && !p.visible[] && continue
        haskey(p.attributes.outputs, :linewidth) && !(p isa Makie.Text) && all(iszero, p.linewidth[]) && continue
        push!(names, string(WgpuMakie.kind_name(p)))
    end
    return unique(names)
end
function recipes!(f, step)
    for (n, (name, make!)) in enumerate(RECIPES)
        x = 85 + 385 * (n - 1)
        ax = axis!(f, (x, 285), (330, 270), "recipe $n"; backgroundcolor = BACK, xticksvisible = false, yticksvisible = false, xticklabelsvisible = false, yticklabelsvisible = false, xgridvisible = false, ygridvisible = false)
        plot = make!(ax)
        code!(f, name, (x + 165, 600); size = 24, align = (:center, :center), change = :write)
        step == 0 && continue
        kinds = kinds_of(plot)
        long = length.(kinds) .* 9.8 .+ 22
        left = x + 165 - (sum(long) + 8 * (length(kinds) - 1)) / 2
        for (kind, w) in zip(kinds, long)
            box!(f, (left, 190), (w, 34), "$name $kind"; r = 17, fill = "#1b2a22", border = nothing)
            code!(f, kind, (left + w / 2, 207.5); size = 16, align = (:center, :center), color = GREEN, name = "$name kind $kind", change = :fade)
            arrow!(f, (x + 165, 270), (left + w / 2, 230), "$name to $kind"; width = 1.5, size = 8)
            left += w + 8
        end
    end
end
step!(; seconds = 1.2, hold = 1.2) do f
    recipes!(f, 0)
    say!(f, "Makie has many functions for plots.")
end
step!(; seconds = 1, hold = 3) do f
    recipes!(f, 1)
    say!(f, "Each of them draws its plot with a few primitives.")
end
