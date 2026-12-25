# The four pictures of "How this works" on the main page. They take their numbers from the slides of the presentation, which read them from a real figure. Texts are
# large enough for a phone.
const NARROW, HIGH = 640, 460
# Save a figure as a picture, or a part of it: the columns and the rows, in units of the figure from the upper left corner.
function save_picture(draw, name; size = (NARROW, HIGH), part = (1:size[1], 1:size[2]))
    figure = with_theme(THEME) do
        f = Figure(; size, figure_padding = 0)
        draw(f)
        f
    end
    pixels(range) = (2first(range) - 1):2last(range)
    Makie.FileIO.save(joinpath(mkpath(joinpath(dirname(FOLDER), "how-this-works")), "$name.png"), Makie.colorbuffer(figure; px_per_unit = 2)[pixels(part[2]), pixels(part[1])])
    return
end

# The axis of the presentation, taken apart, in the middle of a larger figure.
save_picture("1-pieces"; size = (W, H), part = (216:1049, 51:650)) do f
    look = Look(-0.74, 0.28, Point2f(640, 365), Vec2f(20, 26), 0.68)
    scene = space!(f, look, "apart")
    height(layer) = 200 * (layer - 2)
    raised(ps, layer) = [Point3f(p[1], p[2], height(layer)) for p in ps]
    (x, y), (w, h) = SPOT
    mesh!(scene, raised(Point2f[(x, y), (x + w, y), (x + w, y + h), (x, y + h)], 0), [GB.GLTriangleFace(1, 2, 3), GB.GLTriangleFace(1, 3, 4)]; color = rgba("#262633"), shading = false)
    for p in AXIS_PLOTS
        layer, places = layer_of(p), p.attributes[:positions_transformed_f32c][]
        isempty(places) && continue
        p isa LineSegments && linesegments!(scene, raised(places, layer); color = rgba(layer == 1 ? "#5c5c6c" : INK), linewidth = 2)
        p isa Makie.Text && text!(scene, raised(places, layer); text = string.(p.attributes[:input_text][]), align = p.align[], fontsize = 38, markerspace = :data, color = rgba(INK), font = SANS)
    end
    scatter!(scene, raised([Point2f(x + w * XS[k] / 10, y + h * YS[k] / 1000) for k in 1:40], 2); color = rgba(YELLOW), markersize = 12, marker = Circle)
    ## Each name has a line to something in its layer: a corner, the highest point, the upper end of the spine, and the label "1000".
    targets = ((x + w, y + h), (x, y + h), (x + w * XS[argmax(YS)] / 10, y + h * maximum(YS) / 1000 + 12), (x, y + h), (x - 28, y + h + 24))
    for (k, (kind, _)) in enumerate(LAYERS)
        at = on_figure(look, (targets[k]..., height(k - 1))) + Vec2f(0, 7)
        top = Point2f(at[1], (605, 605, 645, 645, 605)[k])
        line!(f, [at, top - Vec2f(0, 18)], "to $k"; color = "#6a6a78", width = 1.5, z = 200)   # in front of the layers
        code!(f, kind, top; size = 32, align = (:center, :center), color = GREEN)
    end
end

save_picture("2-message") do f
    box!(f, (12, 60), (348, 340), "message")
    fields = [("op", SHAPES["op"]), ("kind", SHAPES["kind"]), ((k, SHAPES["attributes"][k]) for k in ("position", "size", "color"))...]
    for (n, (name, value)) in enumerate(fields)
        lit = name == "position"
        code!(f, name, (36, 402 - 57 * n); size = 25, color = lit ? ORANGE : DIM)
        code!(f, show_value(value), (182, 402 - 57 * n); size = 25, color = lit ? ORANGE : INK)
    end
    box!(f, (420, 60), (208, 340), "numbers")
    values = reinterpret(Float32, POSITIONS)
    for k in 1:6, (column, x, color) in ((1, 510, BLUE), (0, 602, PINK))
        code!(f, show_number(values[2k - column]), (x, 402 - 47 * k); size = 25, color, align = (:right, :center))
    end
    code!(f, "…", (510, 82); size = 25, color = DIM, align = (:right, :center))
    arrow!(f, (330, 231), (414, 231), "way"; color = ORANGE, width = 2.5, size = 14)
end

save_picture("3-commands") do f
    drawn = [(n, a) for (n, (name, a)) in enumerate(COMMANDS) if startswith(name, "DRAW")]
    box!(f, (12, 16), (344, 428), "list")
    for (k, (n, a)) in enumerate(drawn)
        color = n == 13 ? ORANGE : INK
        code!(f, length(a) > 4 || COMMANDS[n][1] == "DRAW_INDEXED" ? "DRAW $(a[4])" : "DRAW $(a[3]) $(a[4])", (30, 450 - 40 * k); size = 23, color)
        txt!(f, replace(PARTS[n], " of the grid" => " of grid"), (182, 450 - 40 * k); size = 23, color = n == 13 ? ORANGE : DIM)
    end
    points!(example!(f, (424, 130), (186, 230); xticks = 0:5:10, yticks = 0:500:1000, xticklabelsize = 20, yticklabelsize = 20); size = 8)
end

# The pixels that WgpuMakie draws for one marker alone, read from the finished figure, and how much of the marker's color each has.
const DRAWN = with_theme(THEME) do
    f = Figure(; size = (W, H), figure_padding = 0)
    points!(example!(f, RIGHT...); xs = XS[[PICKED]], ys = YS[[PICKED]])
    Makie.colorbuffer(f; px_per_unit = 1)
end
@assert Base.size(DRAWN) == (H, W)
drawn(pixel) = RGBAf(DRAWN[H - round(Int, pixel[2]), round(Int, pixel[1]) + 1])
drawn_share(pixel) = clamp((red(drawn(pixel)) - red(rgba(BACK))) / (red(rgba(YELLOW)) - red(rgba(BACK))), 0, 1)

save_picture("4-pixels") do f
    at(p) = Point2f(222, 230) + (p - SPOT_OF_MARKER) * 28
    dots!(f, [at(p .+ 0.5f0) for p in PIXELS_AROUND], "pixels"; color = [drawn(p) for p in PIXELS_AROUND], size = 26.5, marker = Rect)
    corner = [at(SPOT_OF_MARKER + Point2f(x, y)) for (x, y) in ((-6, -6), (6, -6), (-6, 6), (6, 6))]
    line!(f, corner[[1, 2, 3, 1]], "first"; color = BLUE, width = 3)
    line!(f, corner[[2, 4, 3, 2]], "second"; color = PINK, width = 3)
    for (n, p) in enumerate(SAMPLES)
        y = 390 - 80 * (n - 1)
        dots!(f, [(480, y)], "sample $n"; marker = Rect, size = 46, color = drawn(p), strokewidth = 1, strokecolor = rgba(LINE))
        code!(f, string(round(Int, 100drawn_share(p)), " %"), (616, y); size = 27, align = (:right, :center))
        dots!(f, [at(p .+ 0.5f0)], "at $n"; size = 8, color = GROUND, strokewidth = 1.5, strokecolor = INK)
    end
end
