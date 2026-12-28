# The first section: 108,000 stars in four plots.
# julia --project=website/scripts website/scripts/stars.jl
#
#     figure    in space    only stars  map of     only     only stars    by color and     with room for      with two
#                                       the sky    stars                  brightness       two histograms     histograms
#     way           sphere      axes      axes       stars       axes          the axes make        stars fly
#                   unrolls     come      leave      move        come          room                 into the bars
#
# How far the reader scrolls for each, and how the speed changes on the way, is in `stars.js`.
#
# The catalogue `stars.bin` has five numbers for each star, all for the first star, then for the second …: its place around the Sun in parsecs, its color and its brightness.
include("page.jl")

# Half a parsec is a fifth of a pixel in the picture of space, but a near star needs its direction from the Sun more precisely.
fine(p) = short(p, norm(p) > 256 ? 2 : norm(p) > 64 ? 4 : 8)
const N, CATALOGUE = open(joinpath(@__DIR__, "stars.bin")) do io
    all = Int(ltoh(read(io, UInt32)))
    ## `STARS=8000` makes a file with fewer stars, for tests on a computer without a graphics card.
    n = min(all, parse(Int, get(ENV, "STARS", "$all")))
    columns = [ltoh.(read!(io, Vector{Int16}(undef, all)))[1:n] for _ in 1:5]
    bright = round.(32 .* clamp.((9 .- columns[5] ./ 1000) ./ 9, 0, 1.1)) ./ 32
    ## The file is much smaller if stars with the same brightness and color follow each other. But the last star is on top, and the catalogue has them in no order.
    ## So this sorts only within each eight thousand.
    order = sortperm(1:n; by = i -> (i ÷ 8000, bright[i], round(columns[4][i] / 50), columns[4][i]))
    n, (; places = [fine(Point3d(c...) ./ 32) for c in zip(columns[1:3]...)][order], color = (columns[4] ./ 1000)[order], magnitude = (columns[5] ./ 1000)[order], bright = bright[order])
end
const (; places, color, magnitude, bright) = CATALOGUE
distance(p) = max(norm(p), 1e-3)
const SKY = [short(Point3f(rad2deg(atan(p[2], p[1])), rad2deg(asin(clamp(p[3] / distance(p), -1, 1))), 0), 8) for p in places]
const ABSOLUTE = magnitude .- 5 .* log10.(distance.(places) ./ 10)
const DIAGRAM = [Point3f(round(512c) / 512, round(128m) / 128, 0) for (c, m) in zip(color, ABSOLUTE)]

# From blue to red.
const COLORS = cgrad([RGBf(130 / 255, 165 / 255, 1), RGBf(175 / 255, 200 / 255, 1), RGBf(240 / 255, 242 / 255, 1), RGBf(1, 236 / 255, 200 / 255), RGBf(1, 205 / 255, 140 / 255), RGBf(1, 160 / 255, 90 / 255), RGBf(1, 110 / 255, 70 / 255)],
    ([-0.3, 0, 0.35, 0.65, 1, 1.45, 2] .+ 0.3) ./ 2.3)
star_colors(alpha) = [RGBAf(RGBf(COLORS[clamp((round(c / 0.05) * 0.05 + 0.3) / 2.3, 0, 1)]), min(1, alpha + 0.6b)) for (c, b) in zip(color, bright)]
sizes(f) = [Vec2f(round(16f(b)) / 16) for b in bright]

# ## How the website opens

# The stars stream into the plot, from the farthest to those near the Sun, and the brightest come last. While the website loads, a picture shows the first of
# them: see `save_first_stars`. Then a wave of light runs from the Sun outward, and each star begins to turn
# when the wave reaches it. The website gives the plot only the time:
#
#     seconds     0                       streams                 streams + wave
#                 ├──────────────────────────┼──────────────────────────┤
#     stars        appear                     get bright for a moment     all turn, and those that began last
#                                             and begin to turn           have soon caught up
#
smoothly(t) = (s = clamp(t, 0.0f0, 1.0f0); s * s * (3 - 2 * s))
# How far a star has turned `seconds` after it began, in radians. It gets faster for a second and a half.
turned(seconds) = 0.05f0 * (seconds < 1.5f0 ? max(seconds, 0.0f0)^2 / 3 : seconds - 0.75f0)
# How many seconds ago the wave has reached a star `far` parsecs away. The farthest one is 1000 parsecs away, and the wave gets faster on its way.
since_the_wave(far, after) = after.seconds - after.streams - after.wave * (far / 1000)^0.77f0
# When a star comes in the stream, from 0 to 1. The power of `far` gives nearly the share of the stars that are farther away. The number of the star spreads those
# at the same distance over some time. The large stars come last, and the largest at the very end. The size of the smallest stars is 1.5.
begins_in_stream(far, i, size) = size < 3 ? 0.88f0 * exp(-(far / 263)^1.25f0) + 0.12f0 * mod(i * 0.618034f0, 1.0f0) : 0.9f0 + 0.1f0 * min((size - 3) / 4, 1.0f0)
# The stars that come before this are at their places from the beginning, because the picture that loads first shows them.
const FIRST = 0.05f0
# How far a star has come while they stream in, from 0 (not there yet) to 1 (at its place). It takes a little more than a second.
function arrived_in_stream(far, i, size, after)
    begins = begins_in_stream(far, i, size)
    begins < FIRST && return 1.0f0
    front = FIRST + (1.3f0 - FIRST) * clamp(after.seconds / after.streams, 0.0f0, 1.0f0)^1.3f0
    return clamp((front - begins) / 0.3f0, 0.0f0, 1.0f0)
end
# A star appears a little farther from the Sun than its place, and slows down on its way there.
const DRIFT = 0.08f0
light_of_wave(since) = 0 < since < 0.6f0 ? min(since / 0.08f0, 1.0f0) * (1 - since / 0.6f0)^2 : 0.0f0

# ## From space to the map

# The website shows the functions `unroll` and `fly` beside the stars, exactly as they are here. So they are written for a reader who sees
# nothing else, and `write-lists.mjs` stops the build if the website has another version. Of the numbers above them, the reader can change each.
#
# First the stars come to the same distance from the Sun, so that they form a sphere. Then the sphere unrolls into the map:
#
#     t         0                  1/3                 2/3                 1
#     apart     1                  0                   0                   0
#     bend      1                  1                   1/2                 0
#               stars in space     sphere  ( ∙ )       open  \___/         map  _____
#
# `t` is the moment, from 0 to 1, and `middle` how far the middle of the sphere has moved away behind the map.
function unroll(star, sky, t, radius)
    apart = max(1 - 3t, 0)
    bend = min(3(1 - t) / 2, 1)
    lon, lat = bend .* deg2rad.(sky)
    middle = radius / bend - radius
    far = norm(star) / radius
    r = middle + radius * far^apart

    x = r * cos(lat) * sin(lon)
    y = r * sin(lat)
    z = middle - r * cos(lat) * cos(lon)
    return Point3f(x, y, z)
end

# What the website draws is this movement as a camera behind the Sun sees it, which the reader can turn. It also draws the stars in space, at the moment 0,
# with the stream and the wave.
between(a, b, t) = a + (b - a) * t
function unroll_in_view(before, after, moment, i)
    star, sky, map = before.data_positions[i], after.data_positions[i], after.camera
    t = min(moment, 0.9999f0)
    open = clamp((3t - 1) / 2, 0.0f0, 1.0f0)
    bend = 1 - open
    x, y, z = unroll(star, Vec2f(sky[1], sky[2]), t, after.radius)
    ## From behind the Sun, longitude grows to the left, as in the sky.
    x = -x

    ## The camera turns from where the reader left it, by the shorter way. It reaches its place behind the Sun a little before the map is flat.
    apart = bend * (1 - 0.45f0 * open)
    away = after.first_turn + after.turn + turned(after.seconds - after.streams) - Float32(pi)
    away -= 2 * Float32(pi) * floor(away / (2 * Float32(pi)) + 0.5f0)
    ## A star that began later is behind, and catches up in four seconds.
    far = norm(star)
    since = since_the_wave(far, after)
    away -= (turned(after.seconds - after.streams) - turned(since)) * (1 - smoothly(since / 4))
    turn, tilt = away * apart, (after.first_tilt + after.tilt) * apart
    x, z = cos(turn) * x - sin(turn) * z, cos(turn) * z + sin(turn) * x
    y, z = cos(tilt) * y - sin(tilt) * z, cos(tilt) * z + sin(tilt) * y

    first, second = before.color[i], after.color[i]
    color = first + (second - first) * open
    arrived = arrived_in_stream(far, i, before.markersize[i][1] / after.small, after)
    color = Vec4f(color[1], color[2], color[3], color[4] * min(2 * arrived, 1.0f0))
    color += (Vec4f(1, 1, 1, 1) - color) * light_of_wave(since)

    drift = 1 + DRIFT * (1 - arrived)^3
    x, y = drift * x, drift * y
    w = 1 - bend * z / after.far
    w > 0.01f0 || return (; positions = Point3f(3, 3, 0), color)

    ## At the end, the scale and the middle are those of the map.
    degrees = rad2deg(1.0f0) / after.radius
    across, up = between(after.scale[1], -map[1, 1] * degrees, open), between(after.scale[2], map[2, 2] * degrees, open)
    return (; positions = Point3f(open * map[1, 4] + across * x / w, open * map[2, 4] + up * y / w, 0), color)
end

# ## The figures

# The room for the text is at the left of a wide figure. A tall one has the title above it, and the code below.
const SCREENS = (
    desktop = (; size = (1440, 810), padding = (570, 56, 64, 64), fontsize = 15, far = 900, aside = (0.3, 0.0), radius = 260, aspect = 2.0, small = 1),
    phone = (; size = (390, 700), padding = (12, 16, 402, 16), fontsize = 11, far = 1000, aside = (0.0, 0.45), radius = 125, aspect = 1.5, small = 0.65),
)
const BEYOND, TURN, TILT = 600, 0.6, 0.22

# All figures have the stars in one scene, which reaches beyond the figure, so that nothing cuts them off on their way. Its middle is where the Sun is in
# the picture of space.
function star_rectangle(screen)
    middle, half = screen.size ./ 2 .* (1 .+ screen.aside), screen.size ./ 2 .+ BEYOND
    return Rect2f(middle .- half, 2 .* half)
end
star_scene!(figure, screen, camera) = LScene(figure; bbox = star_rectangle(screen), show_axis = false, scenekw = (; camera, clear = false))
stars!(block, points, colors, sizes; settings...) = scatter!(block, points; color = colors, markersize = sizes, marker = Circle, overdraw = true, settings...)
# A scene for the stars whose places are those of the axis `axis`, with the limits `(left, right)` and `(low, high)`.
function star_scene!(figure, screen, axis::Axis, (left, right), (low, high))
    Makie.update_state_before_display!(figure)
    area, whole = axis.scene.viewport[], star_rectangle(screen)
    (x, y), (a, b) = area.origin .- whole.origin, 2 .* area.widths ./ whole.widths ./ (right - left, high - low)
    block = star_scene!(figure, screen, identity)
    Makie.set_proj_view!(block.scene.camera, Mat4d([a 0 0 2x/whole.widths[1]-1-a*left; 0 b 0 2y/whole.widths[2]-1-b*low; 0 0 -1e-4 0; 0 0 0 1]), Mat4d(I))
    return block
end

# Texts over the stars, in the same scene, so that they move with it. The shadow of a letter would darken the letter beside it, so all shadows come first.
function labels!(block, places; options...)
    shadow = text!(block, places; color = RGBAf(GROUND, 0.6), glowwidth = 4, glowcolor = RGBAf(GROUND, 0.6), overdraw = true, options...)
    text!(block, places; color = INK, overdraw = true, options...)
    return shadow
end

# The camera is `far` parsecs away from the Sun, and sees 45 degrees of the figure. The scene is taller than that.
function space_figure(screen)
    figure = Figure(; size = screen.size, figure_padding = 0)
    fov = 2 * atand(tand(22.5) * star_rectangle(screen).widths[2] / screen.size[2])
    block = star_scene!(figure, screen, scene -> cam3d!(scene; fov, center = false))
    stars!(block, places, star_colors(0.6), sizes(b -> screen.small * (1.5 + 6b^3)))
    eyeposition = screen.far * Vec3d(cos(TILT) * cos(TURN), cos(TILT) * sin(TURN), sin(TILT))
    update_cam!(block.scene, eyeposition, Vec3d(0), Vec3d(0, 0, 1))
    return figure
end

# The picture that moves while the website loads: the stars that the stream begins with drift to their places one after another, and a wave of light that runs inward again and
# again. The figure has the same stars at the same places from its first moment on, and covers the picture.
function save_first_stars(file, screen)
    scene = only(space_figure(screen).content).scene
    on_screen(place) = (p = Makie.project(scene, :data, :pixel, place) .+ [minimum(scene.viewport[]); 0]; Vec2d(p[1], screen.size[2] - p[2]))
    sun, all_sizes, colors = on_screen(Point3d(0)), sizes(b -> screen.small * (1.5 + 6b^3)), star_colors(0.6)
    begins = [begins_in_stream(Float32(norm(places[i])), i, all_sizes[i][1] / screen.small) for i in 1:N]
    is_inside(i) = all(0 .< on_screen(places[i]) .< screen.size)
    first_ones = sort(filter(i -> begins[i] < FIRST && is_inside(i), 1:N); by = i -> begins[i])
    open(file, "w") do io
        println(io, """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $(screen.size[1]) $(screen.size[2])"><style>
circle { fill: currentColor; stroke: currentColor; stroke-width: 0; transform-origin: $(round(sun[1]; digits = 1))px $(round(sun[2]; digits = 1))px; animation: appear 1.2s cubic-bezier(.2, .7, .3, 1) both, wave 1.6s infinite both }
@keyframes appear { from { opacity: 0; transform: scale($(1 + DRIFT)) } }
@keyframes wave { 0%, 60%, 100% { fill-opacity: .5; stroke-width: 0 } 25% { fill-opacity: 1; stroke-width: $(1.3 * screen.small) } }
</style>""")
        for (k, i) in enumerate(first_ones)
            x, y = place = on_screen(places[i])
            comes, passes = 0.8 * k / length(first_ones), 1.6 - 1.6 * norm(place - sun) / screen.size[2]
            println(io, """<circle cx="$(round(x; digits = 1))" cy="$(round(y; digits = 1))" r="$(round(all_sizes[i][1] / 2; digits = 2))" color="#$(hex(RGB(colors[i])))" style="animation-delay:$(round(comes; digits = 2))s,$(round(passes; digits = 2))s"/>""")
        end
        println(io, "</svg>")
        println(basename(file), ": ", length(first_ones), " stars")
    end
end

# With `comes_from_space`, the figure has the way of the stars from space to the map.
function sky_figure(screen, has_axis; comes_from_space = false)
    figure = Figure(; size = screen.size, figure_padding = screen.padding, screen.fontsize)
    axis = Axis(figure[1, 1]; xreversed = true, xlabel = "Galactic longitude", ylabel = "Galactic latitude", xticks = -180:90:180, yticks = -90:45:90, limits = (-180, 180, -90, 90), screen.aspect,
        xtickformat = v -> string.(Int.(v), "°"), ytickformat = v -> string.(Int.(v), "°"))
    block = star_scene!(figure, screen, axis, (180, -180), (-90, 90))
    plot = stars!(block, SKY, star_colors(0.42), sizes(b -> screen.small * (1.1 + 9b^3)))
    if !has_axis
        delete!(axis)
        comes_from_space || return figure, ()
        ## How large a parsec is in the picture of space, where 2 is the whole scene.
        scale = 1 / tand(22.5) / screen.far * screen.size[2] ./ star_rectangle(screen).widths
        parameters = (; seconds = 60.0, streams = 5.0, wave = 3.0, turn = 0.0, tilt = 0.0, first_turn = TURN, first_tilt = TILT, far = Float64(screen.far), radius = Float64(screen.radius), small = Float64(screen.small), scale)
        return figure, (plot => Transition(; elements = unroll_in_view, parameters),)
    end
    names = ["Sirius" => (227.23, -8.89), "Canopus" => (261.21, -25.29), "Arcturus" => (15.05, 69.11), "Vega" => (67.45, 19.24), "Antares" => (351.95, 15.06), "Deneb" => (84.28, 2.0), "Alpha Centauri" => (315.73, -0.68)]
    at = [Point2f(lon > 180 ? lon - 360 : lon, lat) for (_, (lon, lat)) in names]
    ## Names stand to the right of their stars. On a phone there is no room for that near the right edge.
    left = screen.size[1] > 800 ? String[] : ["Alpha Centauri", "Sirius", "Canopus"]
    below = screen.size[1] > 800 ? String[] : ["Alpha Centauri", "Canopus"]
    shadow = labels!(block, at; text = first.(names), fontsize = screen.fontsize + 1,
        align = [(name in left ? (name == "Alpha Centauri" ? :right : :center) : :left, name in below ? :top : :bottom) for name in first.(names)],
        offset = [Vec2f(name in left ? 0 : 9, name in below ? -8 : 7) for name in first.(names)])
    return figure, (Makie.Text => Shaders.Write, shadow => Shaders.Fade)
end

# ## From the diagram to the histograms

# One star in twenty flies into the bar that counts it: straight up into the histogram of the colors, and to the right into that of the brightness. The bars
# begin one after another, and each star arrives when its bar is as high as the star's place in it:
#
#     moment     0.3                0.5                0.95
#                 ∙                     ∙                ▇▇
#                  ∙ ∙              ▇▇ ∙                 ▇▇ ▇▇
#                ▁▁▁▁▁▁▁▁▁▁▁▁      ▁▇▇▇▇▁▁▁▁▁▁▁      ▁▇▇▇▇▇▇▇▇▁▁
#
const BARS, BAR_COUNT, FLIGHT = colorant"#8ea4ff", 60, 0.25f0
# The moment at which the bar `bar`, counted from 0, is as high as `height`, where 1 is the end of its axis.
fills_at(bar, height) = FLIGHT + 0.25f0 * bar / BAR_COUNT + 0.45f0 * height
# In the scene of an axis, the places go from -1 to 1. The bars grow in the direction `up`, and follow each other in the direction `along`.
function fill_bars(now, moment, i)
    height, along = (dot(now.up, now.place) + 1) / 2, (dot(now.along, now.place) + 1) / 2
    return Vec4f(now.color[1], now.color[2], now.color[3], fills_at(floor(BAR_COUNT * along), height) < moment)
end
# The way of one star, where `t` is its own time from 0 to 1. The website shows this function too.
function fly(from, to, t, curve)
    along = to - from
    across = Vec2f(-along[2], along[1])
    bow = curve * sinpi(t) * across
    return from + t^2 * along + bow
end
# `before` has the place of the star in the diagram, and `after` that in its bar. The third number of the latter is the moment at which the star arrives.
function fly_into_bar(before, after, moment, i)
    color = after.color[i]
    from, to = Vec2f(before.positions[i][1], before.positions[i][2]), Vec2f(after.positions[i][1], after.positions[i][2])
    share = clamp((moment - after.data_positions[i][3]) / FLIGHT + 1, 0.0f0, 1.0f0)
    x, y = fly(from, to, share, after.curve)
    blue = share^4
    return (; positions = Point3f(x, y, 0),
        color = Vec4f(between(color[1], after.bars[1], blue), between(color[2], after.bars[2], blue), between(color[3], after.bars[3], blue), min(6 * share, 1.0f0) * (share < 1)))
end

# `kind` is `:stars`, `:axis`, `:room` or `:histograms`, and `kept` are the numbers of the stars that show.
const LIMITS = ((-0.4, 2.1), (-8, 16))
function diagram_figure(screen, kind, kept = 1:N)
    figure = Figure(; size = screen.size, figure_padding = screen.padding, screen.fontsize)
    has_histograms, ways = kind in (:room, :histograms), ()
    axis = Axis(figure[has_histograms ? 2 : 1, 1]; yreversed = true, xlabel = "Colour, from blue to red", ylabel = "Brightness (absolute magnitude)", xticks = 0:0.5:2, yticks = -5:5:15, limits = LIMITS)
    if has_histograms
        histograms = map(((color, LIMITS[1]), (ABSOLUTE, LIMITS[2]))) do (values, (low, high))
            edges = range(low, high; length = BAR_COUNT + 1)
            counts = [count(v -> a <= v < b, values) for (a, b) in zip(edges[1:end-1], edges[2:end])]
            return (; values, edges, counts, most = 1.05 * maximum(counts))
        end
        top = Axis(figure[1, 1]; ylabel = "Stars", limits = (LIMITS[1], (0, histograms[1].most)))
        right = Axis(figure[2, 2]; xlabel = "Stars", yreversed = true, xticks = screen.size[1] > 800 ? (0:5000:10000) : [0, 8000], limits = ((0, histograms[2].most), LIMITS[2]))
        ways = (top => Shaders.Write, right => Shaders.Write)
        if kind == :histograms
            ways = map(((top, histograms[1], :y, (; up = Vec2f(0, 1), along = Vec2f(1, 0))), (right, histograms[2], :x, (; up = Vec2f(1, 0), along = Vec2f(0, -1))))) do (axis, (; edges, counts), direction, parameters)
                bars = barplot!(axis, (edges[1:end-1] .+ edges[2:end]) ./ 2, counts; color = BARS, gap = 0.15, width = step(edges), direction)
                return bars => Transition(; pixels = fill_bars, parameters)
            end
        end
        hidexdecorations!(top; grid = false); hideydecorations!(right; grid = false)
        rowsize!(figure.layout, 1, Relative(0.22)); colsize!(figure.layout, 2, Relative(0.22))
    end
    block = star_scene!(figure, screen, axis, LIMITS[1], reverse(LIMITS[2]))
    area = axis.scene.viewport[]
    alpha, size = has_histograms ? (0.45, b -> 1.4 + b) : (0.5, b -> 1.6 + 1.2b)
    ## A star outside of the axis has no size.
    inside(p) = LIMITS[1][1] <= p[1] <= LIMITS[1][2] && LIMITS[2][1] <= p[2] <= LIMITS[2][2]
    colors, markersize = star_colors(alpha), ifelse.(inside.(DIAGRAM), sizes(size), Ref(Vec2f(0)))
    stars!(block, DIAGRAM[kept], colors[kept], markersize[kept])
    if kind == :stars
        delete!(axis)
    elseif has_histograms
        flying = [i for i in 1:20:N if inside(DIAGRAM[i])]
        Makie.update_state_before_display!(figure)
        above, beside = top.scene.viewport[], right.scene.viewport[]
        ## The bar of a star, and a height in it by chance.
        function place((; values, edges, counts, most), i, seed)
            bar = clamp(searchsortedlast(edges, values[i]), 1, BAR_COUNT)
            height = mod(i * 0.618034 + seed, 1) * counts[bar] / most
            return height, fills_at(bar - 1, height)
        end
        ## The same places in the units of the diagram.
        function in_top(i)
            height, arrives = place(histograms[1], i, 0)
            return Point3f(DIAGRAM[i][1], LIMITS[2][1] - (minimum(above)[2] + height * above.widths[2] - maximum(area)[2]) * 24 / area.widths[2], arrives)
        end
        function in_right(i)
            height, arrives = place(histograms[2], i, 0.5)
            return Point3f(LIMITS[1][2] + (minimum(beside)[1] + height * beside.widths[1] - maximum(area)[1]) * 2.5 / area.widths[1], DIAGRAM[i][2], arrives)
        end
        places = kind == :room ? repeat(DIAGRAM[flying], 2) : short.([in_top.(flying); in_right.(flying)], 512)
        flights = stars!(block, places, repeat([RGBAf(RGBf(c), 0) for c in colors[flying]], 2), round(16 * 2.4 * screen.small) / 16)
        kind == :histograms && (ways = (ways..., flights => Transition(; elements = fly_into_bar, parameters = (; bars = Vec3f(BARS.r, BARS.g, BARS.b), curve = 0.2))))
    else
        shadow = labels!(block, Point2f[(1.4, -5.2), (0.88, 7.8), (0.42, 11.2)]; text = ["giants", "stars like the Sun", "white dwarfs"], fontsize = screen.fontsize + 1,
            align = [(:left, :center), (:right, :center), (:left, :center)])
        ways = (Makie.Text => Shaders.Write, shadow => Shaders.Fade)
    end
    return figure, ways, (; area, colors, markersize)
end

# Up to 300 stars lie on one pixel of the last two figures, and the upper ones cover the others almost completely. Drawing all of them takes a phone
# longer than it has for a frame. This finds the stars that still count: those that give at least one pixel more than a hundredth of its color. The later
# star is on top, so it goes from the last star to the first.
#
#     stars on one pixel, from the top      1      2      3      4      5      6      7
#     share of the pixel's color          50 %   25 %   12 %    6 %    3 %   1.6 %  0.8 %
#                                          drawn                                left out
#
function mark_seen!(seen, (; area, colors, markersize); px = 2)
    width, height = area.widths .* px
    through = ones(Float32, ceil(Int, width) + 1, ceil(Int, height) + 1)
    for i in N:-1:1
        markersize[i][1] == 0 && continue
        x, y = (DIAGRAM[i][1] + 0.4) / 2.5 * width, (16 - DIAGRAM[i][2]) / 24 * height
        radius = markersize[i][1] * px / 2
        reach = radius + 0.7
        for column in max(0, floor(Int, x - reach)):min(Base.size(through, 1) - 1, floor(Int, x + reach)), row in max(0, floor(Int, y - reach)):min(Base.size(through, 2) - 1, floor(Int, y + reach))
            ## The edge of a marker is soft.
            inside = smooth(clamp((radius - hypot(column + 0.5 - x, row + 0.5 - y) + 0.7071) / 1.4142, 0, 1))
            share = through[column + 1, row + 1] * Makie.alpha(colors[i]) * inside
            share > 0.01 && (seen[i] = true)
            through[column + 1, row + 1] -= share
        end
    end
    return seen
end

for (screen_name, screen) in pairs(SCREENS)
    seen = falses(N)
    foreach(kind -> mark_seen!(seen, diagram_figure(screen, kind)[3]), (:axis, :histograms))
    kept = findall(seen)
    println(screen_name, ": ", length(kept), " of ", N, " stars show in the last two figures")
    save_step(name, (figure, ways)) = save_page("stars/$name-$screen_name", figure, ways...)
    save_step("in-space", (space_figure(screen), ()))
    save_first_stars(joinpath(@__DIR__, "..", "figures", "stars", "first-stars-$screen_name.svg"), screen)
    save_step("of-the-map", sky_figure(screen, false; comes_from_space = true))
    save_step("map", sky_figure(screen, true))
    save_step("leave-the-map", sky_figure(screen, false))
    save_step("all-of-the-diagram", diagram_figure(screen, :stars)[1:2])
    save_step("of-the-diagram", diagram_figure(screen, :stars, kept)[1:2])
    save_step("diagram", diagram_figure(screen, :axis, kept)[1:2])
    save_step("room-for-histograms", diagram_figure(screen, :room, kept)[1:2])
    save_step("histograms", diagram_figure(screen, :histograms, kept)[1:2])
end
