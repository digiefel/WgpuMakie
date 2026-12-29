# ## Only what changed
# The values that Makie computes for a scatter plot, with their names in its code, and the numbers of one point. The third column has the scene's values.
slide!("Only what changed")
const NODES = (
    x = ("x, y", (70, 520), 210), positions = ("positions", (380, 520), 210), transformed = ("positions_transformed", (690, 520), 260),
    markersize = ("markersize", (70, 400), 210), quad_scale = ("quad_scale", (690, 400), 260),
    color = ("color", (70, 280), 210), scaled_color = ("scaled_color", (690, 280), 260),
)
const EDGES = ((:x, :positions), (:positions, :transformed), (:markersize, :quad_scale), (:color, :scaled_color))
function graph!(f; lit = (), values)
    for (key, (name, (x, y), w)) in pairs(NODES)
        on = key in lit
        box!(f, (x, y), (w, 78), "node $key"; border = on ? ORANGE : LINE, width = on ? 2.5 : 1.5, fill = on ? "#2a1e15" : CODE)
        code!(f, name, (x + 16, y + 54); size = 16, color = on ? ORANGE : DIM, change = :fade)
        code!(f, values[key], (x + 16, y + 26); size = 17, name = "value of $key", change = :fade)
    end
    for (a, b) in EDGES
        (_, (x, y), w), (_, (to, high), _) = NODES[a], NODES[b]
        on = a in lit && b in lit
        arrow!(f, (x + w + 5, y + 39), (to - 5, high + 39), "edge $a $b"; color = on ? ORANGE : "#5a5a68", width = on ? 3 : 2)
    end
end
pair_text(a, b) = "[$(a), $(b)]"
function graph_step!(f, sentence; code, lit = (), markersize = 10, color = "yellow", log = false)
    c = Makie.to_color(color == "yellow" ? YELLOW : color)
    ax = example!(f, (1010, 280), (220, 318); name = "small plot", (log ? (; yscale = log10, limits = (0, 10, 1, 1000), yticks = [1, 10, 100, 1000]) : (;))..., xticks = [0, 5, 10])
    plot = points!(ax; color = c, size = markersize)
    Makie.update_state_before_display!(f)
    y = plot.attributes[:positions_transformed_f32c][][33][2]
    number(x) = string(round(x; digits = 2))
    graph!(f; lit, values = (x = pair_text(XS[33], YS[33]), positions = pair_text(XS[33], YS[33]), transformed = pair_text(XS[33], number(y)),
        markersize = string(markersize), quad_scale = pair_text(markersize, markersize), color,
        scaled_color = "($(number(c.r)), $(number(c.g)), $(number(c.b)))"))
    code!(f, code, (70, 655); size = 26, name = "code $code")
    say!(f, sentence)
end
const FIRST_GRAPH = "Makie computes values from the arguments, and remembers which value depends on which."
step!(f -> graph_step!(f, FIRST_GRAPH; code = "plot = scatter(x, y)"); seconds = 1.4, hold = 3.4)
const AGAIN = "When a value changes, Makie computes again only the values that depend on it."
step!(f -> graph_step!(f, AGAIN; code = "plot.markersize = 20", lit = (:markersize, :quad_scale), markersize = 20); seconds = 1, hold = 2.6)
step!(f -> graph_step!(f, AGAIN; code = "plot.color = :red", lit = (:color, :scaled_color), markersize = 20, color = "red"); seconds = 1, hold = 2.2)
step!(f -> graph_step!(f, "With a logarithmic axis, the points get new positions."; code = "axis.yscale = log10", lit = (:transformed,), markersize = 20, color = "red", log = true); seconds = 1.4, hold = 3)

# ## From a number to a pixel
slide!("From a number to a pixel")
const BIG = ((560, 140), (640, 480))
const PICKED = 26
const LOG = (; yscale = log10, yticks = [1, 10, 100, 1000])
const LINEAR_LIMITS, WIDE, NEAR = LIMITS, (0, 10, 1, 1000), (4, 8, 10, 500)
three(x) = string(round(Float64(x); digits = 3))
"The real camera and point of an axis: what Makie computes for the point `PICKED`."
function computed(ax, plot)
    p = plot.attributes[:positions_transformed_f32c][][PICKED]
    m = ax.scene.camera.projectionview[]
    q = m * Vec4d(p[1], p[2], 0, 1)
    return p, m, Point2f(q[1], q[2])
end
# The ring belongs to the axis, so it stays around its point when the axis changes.
ring!(ax) = named!(scatter!(ax, XS[[PICKED]], YS[[PICKED]]; color = :transparent, markersize = 26, strokewidth = 2, strokecolor = rgba(ORANGE), marker = Circle), "ring")
function chain!(f, step, limits; log = true, screen = false)
    ax = example!(f, BIG...; (log ? LOG : (;))..., limits)
    plot = points!(ax; size = 11, color = [rgba(YELLOW, k == PICKED ? 1 : 0.35) for k in 1:40])
    Makie.update_state_before_display!(f)
    p, m, q = computed(ax, plot)
    (x0, y0), (w, h) = BIG
    at = Point2f(x0 + w * (q[1] + 1) / 2, y0 + h * (q[2] + 1) / 2)
    ring!(ax)
    lines = Any[("the numbers", pair_text(XS[PICKED], YS[PICKED]), INK)]
    log && push!(lines, ("log10 of y", pair_text(XS[PICKED], three(p[2])), INK))
    step >= 2 && push!(lines, ("in the axis, from -1 to 1", pair_text(three(q[1]), three(q[2])), INK))
    step >= 3 && push!(lines, ("in pixels", pair_text(round(Int, at[1]), round(Int, H - at[2])), ORANGE))
    for (n, (what, value, color)) in enumerate(lines)
        y = 590 - 122 * (n - 1)
        txt!(f, what, (80, y); size = 17, color = DIM)
        code!(f, value, (80, y - 32); size = 25, color, name = "chain $what", change = :fade)
        n > 1 && arrow!(f, (92, y + 54), (92, y + 20), "chain way $n"; size = 9)
    end
    if step == 2
        for (text, place, align) in (("-1", (x0 + 8, y0 + 14), (:left, :center)), ("1", (x0 + w - 8, y0 + 14), (:right, :center)), ("1", (x0 + 8, y0 + h - 14), (:left, :center)))
            code!(f, text, place; size = 18, color = ORANGE, align, name = "corner $(place[1]) $(place[2])", change = :fade)
        end
    end
    return m
end
step!(f -> (chain!(f, 1, LINEAR_LIMITS; log = false); say!(f, "Take one point of the plot.")); seconds = 1.3, hold = 1.8)
step!(f -> (chain!(f, 1, WIDE); say!(f, "This axis has a logarithmic scale, so Makie takes the logarithm of each y.")); seconds = 2, hold = 2.4)
step!(f -> (chain!(f, 2, WIDE); say!(f, "The camera maps the limits of the axis to -1 and 1, both for x and for y.")); seconds = 1, hold = 3)
step!(f -> (chain!(f, 3, WIDE); say!(f, "The graphics card maps this range to the pixels of the axis.")); seconds = 1, hold = 2.6)
function camera!(f, limits, sentence)
    ax = example!(f, BIG...; LOG..., limits)
    points!(ax; size = 11)
    Makie.update_state_before_display!(f)
    m = ax.scene.camera.projectionview[]
    txt!(f, "the camera of the axis", (80, 520); size = 17, color = DIM)
    for r in 1:4, c in 1:4
        used = (r, c) in ((1, 1), (2, 2), (1, 4), (2, 4))
        code!(f, string(round(m[r, c]; digits = 2) + 0.0), (150 + 100 * (c - 1), 470 - 52 * (r - 1)); size = 21, align = (:right, :center), color = used ? ORANGE : DIM, name = "camera $r $c", change = :fade)
    end
    line!(f, [(82, 495), (72, 495), (72, 288), (82, 288)], "camera left"; color = DIM)
    line!(f, [(466, 495), (476, 495), (476, 288), (466, 288)], "camera right"; color = DIM)
    say!(f, sentence)
end
step!(f -> camera!(f, WIDE, "Makie stores the camera as a matrix of 16 numbers."); seconds = 1.2, hold = 2)
step!(f -> camera!(f, NEAR, "A zoom changes these numbers. The positions of the points in memory stay the same."); seconds = 2.2, hold = 3)

# ## What Julia sends
slide!("What Julia sends")
messages_of(bytes) = MsgPack.unpack(collect(bytes)[5:end])["messages"]
# What `describe!` gives for the example at first, and after a new size of the markers.
const SENT = with_theme(THEME) do
    f = Figure(; size = (W, H), figure_padding = 0)
    plot = points!(example!(f, RIGHT...))
    d = Description()
    ask() = (empty!(d.new_arrays); bytes = copy(collect(describe!(d, f.scene; figure = f))); (; bytes, arrays = Dict(Int(k) => bytes_of(v) for (k, v) in d.new_arrays)))
    first = ask()
    plot.markersize = 24
    (; first, second = ask())
end
total(sent) = length(sent.bytes) + sum(length, values(sent.arrays); init = 0)
const SHAPES = only(m for m in messages_of(SENT.first.bytes) if m["op"] == "put_plot" && m["kind"] == "shapes" && !haskey(m["attributes"], "outline"))
const SHAPES_AFTER = only(m for m in messages_of(SENT.second.bytes) if m["op"] == "put_plot")
const POSITIONS = SENT.first.arrays[Int(SHAPES["attributes"]["position"]["array"])]
println("sent: ", total(SENT.first), " bytes, then ", total(SENT.second), "; ", length(messages_of(SENT.first.bytes)), " messages; positions ", length(POSITIONS))
show_number(x::Real) = isinteger(x) ? string(Int(x)) : string(round(x; digits = 2))
show_value(v) = v isa Dict ? "array $(Int(v["array"]))" : v isa AbstractVector ? "[" * join(show_number.(v), ", ") * "]" : v isa Real && !(v isa Bool) ? show_number(v) : string(v)
function message!(f, message; at = (80, 610), lit = "")
    x, y = at
    box!(f, (x, y - 318), (500, 340), "message")
    fields = [("op", message["op"]), ("kind", message["kind"]), ("opaque", message["opaque"])]
    append!(fields, [(k, message["attributes"][k]) for k in ("position", "size", "color", "strokewidth", "space")])
    for (n, (name, value)) in enumerate(fields)
        code!(f, name, (x + 24, y - 38 * n + 18); size = 19, color = name == lit ? ORANGE : DIM, name = "field $name", change = :fade)
        many = value isa Dict && !haskey(value, "array")
        code!(f, many ? "" : show_value(value), (x + 190, y - 38 * n + 18); size = 19, color = name == lit ? ORANGE : INK, name = "field value $name", change = :fade)
    end
end
function numbers!(f; at = (700, 610))
    x, y = at
    box!(f, (x, y - 318), (500, 340), "numbers")
    code!(f, "array $(Int(SHAPES["attributes"]["position"]["array"]))", (x + 24, y - 20); size = 19, color = DIM, change = :fade)
    values = reinterpret(Float32, POSITIONS)
    code!(f, [show_number(values[2k - 1]) for k in 1:6], [(x + 130, y - 20 - 42 * k) for k in 1:6]; size = 19, color = BLUE, align = (:right, :center), change = :fade)
    code!(f, [show_number(values[2k]) for k in 1:6], [(x + 250, y - 20 - 42 * k) for k in 1:6]; size = 19, color = PINK, align = (:right, :center), change = :fade)
    code!(f, "…", (x + 130, y - 306); size = 19, color = DIM, align = (:right, :center), change = :fade)
    txt!(f, "40 points, $(length(POSITIONS)) bytes", (x + 24, y - 345); size = 17, color = DIM)
end
step!(; seconds = 1.2, hold = 3) do f
    message!(f, SHAPES)
    txt!(f, "one message", (104, 265); size = 17, color = DIM)
    say!(f, "WgpuMakie describes each primitive in a message.")
end
step!(; seconds = 1.2, hold = 3.4) do f
    message!(f, SHAPES; lit = "position")
    numbers!(f)
    arrow!(f, (420, 477), (692, 477), "to the array"; color = ORANGE)
    say!(f, "Long lists of numbers, such as the positions, follow as raw bytes.")
end
function sizes!(f, both)
    counts = (total(SENT.first), total(SENT.second))
    for (n, (code, count)) in enumerate(zip(("scatter(x, y)", "plot.markersize = 24"), counts))
        n == 1 || both || continue
        y = 520 - 190 * (n - 1)
        code!(f, code, (80, y); size = 26, name = "sent $n")
        ## The bars have the lengths of the two numbers.
        long = 860 * count / counts[1]
        area!(f, [(80, y - 78), (80 + long, y - 78), (80 + long, y - 40), (80, y - 40)], "bar $n"; color = n == 1 ? BLUE : ORANGE)
        txt!(f, string(cld(count, 1000) == 1 ? count : replace(string(count), r"(?<=\d)(?=(\d{3})+$)" => ",")) * " bytes", (80 + long + 18, y - 59); size = 22)
    end
end
step!(f -> (sizes!(f, false); say!(f, "At first, WgpuMakie sends the whole figure with its axis.")); seconds = 1.2, hold = 2.2)
step!(f -> (sizes!(f, true); say!(f, "After a change, only the primitives that changed are sent again.")); seconds = 1, hold = 3)

# ## Commands for the graphics card
slide!("Commands for the graphics card")
include(joinpath(pkgdir(WgpuMakie), "src", "viewer", "ViewerCore.jl"))
# The commands of the core for the example, when nothing has changed since the picture before.
const COMMANDS = with_theme(THEME) do
    f = Figure(; size = (W, H), figure_padding = 0)
    points!(example!(f, RIGHT...))
    core, d = ViewerCore.Viewer(), Description()
    ViewerCore.read!(core, copy(describe!(d, f)))
    ViewerCore.draw!(core, W, H, 1.0f0)
    words = copy(ViewerCore.draw!(core, W, H, 1.0f0).words)
    list, i = Any[], 1
    while i <= length(words)
        n = Int(words[i + 1])
        push!(list, (string(ViewerCore.Operation(words[i])), Int.(words[(i + 2):(i + 1 + n)])))
        i += 2 + n
    end
    list
end
println(length(COMMANDS), " commands")
# What each command draws, in the order of the list: the arguments of DRAW are a pipeline, a group, the corners of a piece, the number of pieces, and the first piece.
# The last DRAW puts the finished picture on the screen and smooths the edges in it.
const PARTS = ["", "", "background", "3 lines of the grid", "3 lines of the grid", "4 letters", "8 letters", "", "40 markers", "", "3 ticks", "3 ticks", "1 line", "1 line", "", "smooth edges"]
@assert [name for (name, _) in COMMANDS[eachindex(PARTS)]] == ["RENDER"; "VIEWPORT"; "DRAW_INDEXED"; fill("DRAW", 4); "VIEWPORT"; "DRAW"; "VIEWPORT"; fill("DRAW", 4); "RENDER"; "DRAW"]
@assert [a[4] for (name, a) in COMMANDS if name == "DRAW"] == [3, 3, 4, 8, 40, 3, 3, 1, 1, 1]
const PICTURE = ((640, 180), (560, 400))
function commands!(f, done)
    box!(f, (70, 105), (460, 560), "list")
    for (n, (name, arguments)) in enumerate(COMMANDS)
        y = 640 - 510 / (length(COMMANDS) - 1) * (n - 1)
        color = n == done ? ORANGE : n < done ? INK : DIM
        shown = name == "DRAW" ? "$name $(arguments[3]) $(arguments[4])" : name == "DRAW_INDEXED" ? "$name $(arguments[4])" : name
        code!(f, shown, (92, y); size = 18, color, name = "command $n", change = :fade)
        n <= length(PARTS) && txt!(f, PARTS[n], (290, y); size = 17, color, name = "part $n $(PARTS[n])")
    end
    shows(n) = done >= n
    ax = example!(f, PICTURE...; backgroundcolor = shows(3) ? BACK : :transparent, xgridvisible = shows(4), ygridvisible = shows(5), xticklabelsvisible = shows(6), yticklabelsvisible = shows(7),
        xticksvisible = shows(11), yticksvisible = shows(12), bottomspinevisible = shows(13), leftspinevisible = shows(14))
    shows(9) && points!(ax)
end
const ORDERS = "The renderer turns the messages into commands for the graphics card."
step!(f -> (commands!(f, 0); say!(f, ORDERS)); seconds = 1.2, hold = 2)
for n in (3, 5, 7, 9, 12, 14, 16)
    step!(f -> (commands!(f, n); say!(f, n < 16 ? ORDERS : "$(length(COMMANDS)) commands draw the whole figure.")); seconds = 0.45, hold = n == 16 ? 3 : 0.45)
end
function hosts!(f, both)
    box!(f, (420, 500), (440, 110), "core"; border = both ? LINE : INK)
    txt!(f, "Renderer", (640, 572); size = 25, align = (:center, :center))
    txt!(f, "written in Julia", (640, 535); size = 17, color = DIM, align = (:center, :center))
    both || return
    for (n, (x, title, how)) in enumerate(((150, "On the desktop", "a library for your computer"), (690, "In the browser", "WebAssembly")))
        box!(f, (x, 300), (440, 110), "host $n")
        txt!(f, title, (x + 220, 372); size = 25, align = (:center, :center))
        txt!(f, how, (x + 220, 335); size = 17, color = DIM, align = (:center, :center))
        arrow!(f, (640 + (n == 1 ? -90 : 90), 492), (x + 220, 418), "to host $n")
        arrow!(f, (x + 220, 292), (640 + (n == 1 ? -120 : 120), 218), "from host $n")
    end
    box!(f, (420, 130), (440, 80), "card"; border = INK)
    txt!(f, "Graphics card", (640, 170); size = 25, align = (:center, :center))
end
step!(f -> (hosts!(f, false); say!(f, "The renderer itself is a small Julia program.")); seconds = 1.2, hold = 1.6)
step!(f -> (hosts!(f, true); say!(f, "It is compiled once for the desktop and once for the browser, and gives the same commands in both.")); seconds = 1, hold = 3.4)
