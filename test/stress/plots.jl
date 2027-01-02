# Plots that try to break the renderer of WgpuMakie. Each one looks like a plot from a laboratory or
# a company, but has more data, harder numbers or faster changes than most.
#
#     include("test/stress/run.jl")   # loads this file and WgpuMakie
#     stress_plots()                  # print the name of each plot, what it shows and what it attacks
#     show_plot("rolling_signal")     # open it in a window; a plot with steps moves through them
#     show_plot("star_catalogue"; size = 10)      # with 10 times as much data
#
# This file needs only Makie, and draws with the backend that is active. `run.jl` compares the
# pictures.
#
# A plot moves in *steps*, numbered from 0. Three functions describe it:
#
#     state(k, m) ──▶ all data at step k, with m times the usual number of points
#     draw(s; split) ──▶ a new figure of the data s
#     change!(h, s) ──▶ brings the figure that `draw` returned to the data s
#
# So the figure that lived through steps 0 to k and a new figure of `state(k, m)` show the same data,
# and their pictures have to be equal.
#
# The renderer leaves out hidden pieces of a plot that has at least 50,000 markers, line segments or
# meshes, because run.jl sets that limit. With `split = true`, `draw` cuts such a plot into several
# smaller plots, for which the renderer draws every piece.

using Makie, Random
using Makie: Point2f, Point3f, Point2d, Vec2f, Vec3f, Rect2f, Rect3f, RGBf, RGBAf
using Makie.GeometryBasics: Polygon, GLTriangleFace, Tessellation, Sphere, coordinates, faces, normal_mesh
using Makie.LinearAlgebra: norm

const FEWEST_PIECES = 50_000
const FEWEST_TRIANGLES = 128_000

struct StressPlot
    name::String
    looks::String      # what a scientist would say it is
    attacks::String    # what it tries to break
    steps::Int         # the number of the last step
    judges::Tuple      # how `run.jl` compares: some of :fresh, :split, :cairo and :check
    cairo_steps::Any   # the steps at which :cairo compares
    loose::Int         # how many pixels may differ for :fresh and :split; the plot says why
    unjudged::Vector{Int}   # steps that are drawn, but have no correct picture to compare with
    state::Function
    draw::Function
    change!::Function
    check::Function    # with :check, takes the picture and the state, and returns "" or what is wrong
end

const STRESS_PLOTS = StressPlot[]

function stress!(name; looks, attacks, state, draw, steps = 0, change! = (h, s) -> nothing, judges = (:fresh,), cairo_steps = 0:steps, loose = 0, unjudged = Int[], check = (img, s) -> "")
    push!(STRESS_PLOTS, StressPlot(name, looks, attacks, steps, judges, cairo_steps, loose, unjudged, state, draw, change!, check))
end

"Print every plot: its name, what it shows and what it attacks."
function stress_plots()
    for p in STRESS_PLOTS
        println(rpad(p.name, 24), p.looks, "\n", " "^24, "Attacks: ", p.attacks)
    end
end

find_plot(name) = something(findfirst(p -> p.name == name, STRESS_PLOTS), 0) |> i -> i == 0 ? error("no plot named $name; stress_plots() prints the names") : STRESS_PLOTS[i]

"""
    show_plot(name; size = 1, seconds = 0.5, rounds = 10)

Show a plot in a window. A plot with steps goes forwards and backwards through them `rounds` times and waits
`seconds` after each step. `size` multiplies the number of points.
"""
function show_plot(name; size = 1, seconds = 0.5, rounds = 10)
    p = find_plot(name)
    h = p.draw(p.state(0, size))
    display(h.fig)
    p.steps == 0 && return h.fig
    ## The states are made first, so that only drawing takes time between two steps.
    states = [p.state(k, size) for k in 0:p.steps]
    for _ in 1:rounds, k in [2:p.steps+1; p.steps:-1:1]
        isempty(h.fig.scene.current_screens) && break
        p.change!(h, states[k])
        sleep(seconds)
    end
    return h.fig
end

# ── Helpers ─────────────────────────────────────────────────────────────────────────────────────

rng(seed) = Random.MersenneTwister(seed)
many(n, m) = round(Int, n * m)

# The ranges that cut `n` pieces into plots of fewer than `most`, or a single range.
function parts(n, split; most = FEWEST_PIECES)
    split || return [1:n]
    size = most * 4 ÷ 5
    return [a:min(a + size - 1, n) for a in 1:size:max(n, 1)]
end

# The values of the points in `r`, if each point has its own.
part(value, r, n) = value isa AbstractVector && length(value) == n ? value[r] : value

function scatter_parts!(ax, points; split = false, kw...)
    n = length(points)
    return [scatter!(ax, points[r]; (k => part(v, r, n) for (k, v) in kw)...) for r in parts(n, split)]
end

function meshscatter_parts!(ax, points; split = false, kw...)
    n = length(points)
    return [meshscatter!(ax, points[r]; (k => part(v, r, n) for (k, v) in kw)...) for r in parts(n, split)]
end

# `points` holds two points for each segment, and `color` and `linewidth` one value for each segment.
# CairoMakie needs the width of each point.
function segments_parts!(ax, points; split = false, color, linewidth, kw...)
    n = length(points) ÷ 2
    return [linesegments!(ax, points[2first(r)-1:2last(r)]; color = repeat(part(color, r, n); inner = 2), linewidth = repeat(part(linewidth, r, n); inner = 2), kw...) for r in parts(n, split)]
end

random_colors(r, n) = [RGBf(rand(r), rand(r), rand(r)) for _ in 1:n]
hexagon(x, y, radius) = Polygon([Point2f(x + radius * cos(a), y + radius * sin(a)) for a in range(0, 2pi; length = 7)[1:6]])
ring(x, y, radius, n) = [Point2f(x + radius * cos(a), y + radius * sin(a)) for a in range(0, 2pi; length = n + 1)[1:n]]

# A ball as a triangle mesh with 2 * n * (n - 1) triangles. `bump` moves each vertex outwards.
function ball(n; bump = (a, b) -> 0.0, center = Point3f(0))
    points = [center + Point3f((1 + bump(a, b)) .* (sin(b) * cos(a), sin(b) * sin(a), cos(b))) for a in range(0, 2pi; length = n + 1), b in range(0, pi; length = n)]
    index = LinearIndices(points)
    triangles = GLTriangleFace[]
    for j in 1:n-1, i in 1:n
        push!(triangles, GLTriangleFace(index[i, j], index[i, j+1], index[i+1, j+1]), GLTriangleFace(index[i, j], index[i+1, j+1], index[i+1, j]))
    end
    return vec(points), triangles
end

# Look at `target` from `eye`. Step k of a plot that only moves the camera has its own `eye`.
look!(scene, eye, target = Vec3f(0), up = Vec3f(0, 0, 1)) = update_cam!(scene, Vec3f(eye), Vec3f(target), Vec3f(up))
around(k; distance = 4, height = 1.5) = Vec3f(distance * cos(0.5 + 0.13k), distance * sin(0.5 + 0.13k), height)

# Without `center = false`, Makie moves the camera of a new figure back when the figure is displayed.
scene3d(position) = LScene(position; show_axis = false, scenekw = (; camera = scene -> cam3d!(scene; center = false)))

# ── Large plots whose view moves ────────────────────────────────────────────────────────────────

stress!("star_catalogue";
    looks = "A map of 60,000 stars, whose size shows their brightness, with labels.",
    attacks = "Skipping hidden markers in a flat plot: a few huge markers over many small ones, equal positions, NaN and Inf.",
    judges = (:fresh, :split, :cairo), steps = 4,
    state = function (k, m)
        r, n = rng(1), many(60_000, m)
        points = [Point2f(rand(r) < 0.6 ? 3 .+ randn(r, 2) : 10 .* rand(r, 2)) for _ in 1:n]
        points[1:50:n] .= Ref(Point2f(5, 5))
        points[7:997:n] .= Ref(Point2f(NaN, 3))
        points[8:997:n] .= Ref(Point2f(2, Inf))
        sizes = [min(3 / rand(r)^0.45, 70) for _ in 1:n]
        return (; points, sizes, colors = random_colors(r, n), x = (0.0, 10.0) .+ (0.0, 0.37, 0.41, 4.0, 0.0)[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (700, 500))
        ax = Axis(fig[1, 1]; title = "Stars", limits = (s.x, (0, 10)))
        hlines!(ax, 5; color = :black, linewidth = 6)
        scatter_parts!(ax, s.points; split, markersize = s.sizes, color = s.colors)
        lines!(ax, 0 .. 14, x -> 5 + 3sin(x); color = :red, linewidth = 5)
        text!(ax, [Point2f(2, 8), Point2f(6, 2)]; text = ["Lyra", "Ursa Major"], fontsize = 34, strokewidth = 1, strokecolor = :white)
        return (; fig, ax)
    end,
    change! = (h, s) -> xlims!(h.ax, s.x))

stress!("tissue_hexagons";
    looks = "36,000 hexagonal spots on a tissue slide, each coloured by the activity of a gene, under a region with two holes.",
    attacks = "Skipping hidden polygons one by one, in a mesh of 144,000 triangles that overlap.",
    judges = (:fresh, :split, :cairo), steps = 3,
    state = function (k, m)
        r, n = rng(2), many(36_000, m)
        spots = [hexagon(10rand(r), 10rand(r), 0.05 + 0.25rand(r)^3) for _ in 1:n]
        return (; spots, values = rand(r, n), y = (0.0, 10.0) .+ (0.0, 0.2, -3.0, 0.0)[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (700, 500))
        ax = Axis(fig[1, 1]; title = "Expression", limits = ((0, 10), s.y))
        for r in parts(length(s.spots), split; most = FEWEST_TRIANGLES ÷ 4)
            poly!(ax, s.spots[r]; color = s.values[r], colorrange = (0, 1), colormap = :viridis, strokewidth = 0)
        end
        region = Polygon(ring(5, 5, 4, 40), [ring(4, 4, 1, 20), ring(6.5, 6, 1.2, 5)])
        poly!(ax, region; color = (:white, 0.7), strokecolor = :black, strokewidth = 3)
        Colorbar(fig[1, 2]; colormap = :viridis, limits = (0, 1))
        return (; fig, ax)
    end,
    change! = (h, s) -> ylims!(h.ax, s.y))

stress!("bus_routes";
    looks = "55,000 bus trips as straight lines of different width, and one long bus route in changing colours.",
    attacks = "Skipping hidden line segments: widths from 0.5 to 25, a colour for each point, segments of length 0.",
    ## At step 2, CairoMakie cuts thick lines where their middle leaves the axis, so that a corner is missing there.
    judges = (:fresh, :split, :cairo), cairo_steps = [0, 1, 3], steps = 3,
    state = function (k, m)
        r, n = rng(3), many(55_000, m)
        trips = Point2f[]
        for i in 1:n
            from = Point2f(10rand(r), 10rand(r))
            push!(trips, from, i % 100 == 0 ? from : from + Point2f(randn(r), randn(r)) * 0.6f0)
        end
        return (; trips, widths = [0.5f0 + 24.5f0 * rand(r)^6 for _ in 1:n], colors = random_colors(r, n),
            route = cumsum([Point2f(randn(r), randn(r)) * 0.02f0 for _ in 1:n]) .+ Ref(Point2f(5)), hours = range(0, 24; length = n),
            x = (0.0, 10.0) .+ (0.0, 0.1, 2.0, 0.0)[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (700, 500))
        ax = Axis(fig[1, 1]; limits = (s.x, (0, 10)))
        segments_parts!(ax, s.trips; split, color = s.colors, linewidth = s.widths)
        ## Two parts share a point. With round ends they look as if they were joined.
        for r in parts(length(s.route), split)
            r = first(r):min(last(r) + 1, length(s.route))
            lines!(ax, s.route[r]; color = s.hours[r], colorrange = (0, 24), colormap = :hsv, linewidth = 7, linecap = :round, joinstyle = :round)
        end
        return (; fig, ax)
    end,
    change! = (h, s) -> xlims!(h.ax, s.x))

stress!("layers_by_height";
    looks = "60,000 cells of three types in a 2D plot. The z of a cell puts its type above or below the others.",
    attacks = "A plot in a 2D axis that isn't flat, but in which many markers have the same depth, so that the order of drawing decides.",
    judges = (:fresh, :split), steps = 3,
    state = function (k, m)
        r, n = rng(4), many(60_000, m)
        return (; points = [Point3f(10rand(r), 10rand(r), rand(r, 1:3)) for _ in 1:n], colors = random_colors(r, n),
            x = (0.0, 10.0) .+ (0.0, 0.3, 0.0, 0.0)[k+1], gap = k == 2)
    end,
    draw = function (s; split = false)
        fig = Figure(size = (600, 450))
        ax = Axis(fig[1, 1]; limits = (s.x, (0, 10)))
        plots = scatter_parts!(ax, with_gap(s); split, color = s.colors, markersize = 14)
        return (; fig, ax, plots)
    end,
    change! = (h, s) -> (xlims!(h.ax, s.x); only(h.plots)[1] = with_gap(s)))
# The upper two types leave the right half, and show the lowest one there.
with_gap(s) = s.gap ? [p[3] > 1 && p[1] > 5 ? Point3f(p[1] - 5, p[2], p[3]) : p for p in s.points] : s.points

stress!("floor_from_above";
    looks = "60,000 points of a laser scan of a flat floor, seen from straight above in a 3D scene, with a table that moves away.",
    attacks = "Markers at equal depth in a 3D scene with perspective, which isn't treated as a flat plot.",
    judges = (:fresh, :split), steps = 3,
    state = function (k, m)
        r, n = rng(5), many(60_000, m)
        return (; points = [Point3f(4rand(r) - 2, 4rand(r) - 2, 0) for _ in 1:n], colors = random_colors(r, n), x = (0.0, 0.1, 0.0, 0.0)[k+1], table = k == 2 ? 0.9 : -0.6)
    end,
    draw = function (s; split = false)
        fig = Figure(size = (500, 500))
        ax = scene3d(fig[1, 1])
        table = mesh!(ax, Rect3f(Point3f(-0.5, -0.7, 0.1), Vec3f(1.2, 1.4, 0.1)); color = :saddlebrown)
        translate!(table, s.table, 0, 0)
        scatter_parts!(ax, s.points; split, color = s.colors, markersize = 14)
        look!(ax.scene, (s.x, 0, 4), (s.x, 0, 0), (0, 1, 0))
        return (; fig, ax, table)
    end,
    change! = (h, s) -> (translate!(h.table, s.table, 0, 0); look!(h.ax.scene, (s.x, 0, 4), (s.x, 0, 0), (0, 1, 0))))

stress!("scanned_statue";
    looks = "A 3D scan: 60,000 points on two shells, one inside the other, cut open by two planes.",
    attacks = "Skipping hidden markers with clip planes, which show the inner shell, while the camera turns.",
    judges = (:fresh, :split), steps = 4,
    state = function (k, m)
        r, n = rng(6), many(60_000, m)
        points = map(1:n) do i
            v = randn(r, Vec3f)
            Point3f(v / norm(v) * (isodd(i) ? 1.0f0 : 0.6f0))
        end
        points[1:999:n] .= Ref(Point3f(NaN))
        return (; points, heights = [p[3] for p in points], sizes = [isodd(i) ? 9 : 5 for i in 1:n], azimuth = 0.3 + (0, 0.05, 0.1, pi, 0)[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (550, 500))
        ax = Axis3(fig[1, 1]; azimuth = s.azimuth, aspect = :data, limits = (-1.1, 1.1, -1.1, 1.1, -1.1, 1.1))
        planes = [Plane3f(Vec3f(1, 0, 0), -0.2f0), Plane3f(Vec3f(0, 1, 0.3), -0.5f0)]
        scatter_parts!(ax, s.points; split, color = s.heights, colorrange = (-1, 1), colormap = :turbo, markersize = s.sizes, clip_planes = planes)
        return (; fig, ax)
    end,
    change! = (h, s) -> (h.ax.azimuth = s.azimuth))

stress!("crystal_grains";
    looks = "51,000 grains of a crystal as boxes, each with its own size and rotation.",
    attacks = "Skipping hidden meshes of a mesh scatter plot: sizes that differ in x, y and z, rotations, and some grains without a colour.",
    judges = (:fresh, :split), steps = 3,
    state = function (k, m)
        r, n = rng(7), many(51_000, m)
        values = rand(r, Float32, n)
        values[1:50:n] .= NaN
        return (; points = [Point3f(randn(r), randn(r), randn(r)) * 0.5f0 for _ in 1:n], values,
            sizes = [Vec3f(0.01 + 0.12rand(r)^3, 0.02, 0.01 + 0.08rand(r)) for _ in 1:n],
            rotations = [Makie.qrotation(Vec3f(randn(r), randn(r), randn(r)), 6rand(r)) for _ in 1:n], eye = around(k; distance = 3))
    end,
    draw = function (s; split = false)
        fig = Figure(size = (500, 450))
        ax = scene3d(fig[1, 1])
        meshscatter_parts!(ax, s.points; split, marker = Rect3f(Point3f(-0.2, -0.5, -0.5), Vec3f(1)), markersize = s.sizes, rotation = s.rotations,
            color = s.values, colorrange = (0, 1), colormap = :inferno)
        look!(ax.scene, s.eye)
        return (; fig, ax)
    end,
    change! = (h, s) -> look!(h.ax.scene, s.eye))

stress!("terrain";
    looks = "A mountain range as a surface with lakes cut out, contour lines, a grid and labelled peaks.",
    attacks = "Skipping hidden parts of a surface with holes, with lines that lie on the surface and a marker behind it.",
    steps = 4,
    state = function (k, m)
        n = many(270, sqrt(m))
        xs = range(-3, 3; length = n)
        z = [exp(-x^2 / 2 - y^2) + 0.3sin(4x) * cos(3y) for x in xs, y in xs]
        z[(abs.(z .+ 0.1) .< 0.02)] .= NaN
        return (; xs, z, azimuth = 1.0 + (0, 0.04, 0.08, 2.5, 0)[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (600, 500))
        ax = Axis3(fig[1, 1]; azimuth = s.azimuth)
        surface!(ax, s.xs, s.xs, s.z; colormap = :terrain)
        wireframe!(ax, s.xs[1:15:end], s.xs[1:15:end], s.z[1:15:end, 1:15:end]; color = :black, linewidth = 1, depth_shift = -0.0005f0)
        contour3d!(ax, s.xs, s.xs, s.z .+ 0.01; levels = 8, color = :red, linewidth = 2)
        scatter!(ax, [Point3f(0, 0, 1.2), Point3f(-2.5, 2.5, 0)]; color = :magenta, markersize = 25, strokewidth = 2)
        text!(ax, Point3f(0, 0, 1.3); text = "Summit", fontsize = 20)
        return (; fig, ax)
    end,
    change! = (h, s) -> (h.ax.azimuth = s.azimuth))

stress!("smoke_and_pipes";
    looks = "Smoke of 60,000 faint particles around two solid pipes and a glass wall.",
    attacks = "Transparent markers that opaque plots hide, a transparent mesh, and the change between transparent and opaque.",
    judges = (:fresh, :split), steps = 5,
    state = function (k, m)
        r, n = rng(8), many(60_000, m)
        return (; points = [Point3f(randn(r), randn(r), randn(r)) * 0.6f0 for _ in 1:n], transparency = k != 3, alpha = k == 3 ? 1.0 : 0.06, eye = around(min(k, 3)))
    end,
    draw = function (s; split = false)
        fig = Figure(size = (500, 450))
        ax = scene3d(fig[1, 1])
        for x in (-0.6, 0.6)
            mesh!(ax, Makie.GeometryBasics.Cylinder(Point3f(x, 0, -1.5), Point3f(x, 0, 1.5), 0.3f0); color = :orange)
        end
        mesh!(ax, Rect3f(Point3f(0.9, -1.5, -1.5), Vec3f(0.05, 3, 3)); color = (:cyan, 0.3), transparency = true)
        smoke = scatter_parts!(ax, s.points; split, color = (:gray20, s.alpha), markersize = 16, transparency = s.transparency)
        look!(ax.scene, s.eye)
        return (; fig, ax, smoke)
    end,
    change! = function (h, s)
        look!(h.ax.scene, s.eye)
        foreach(p -> Makie.update!(p; color = (:gray20, s.alpha), transparency = s.transparency), h.smoke)
    end)

# ── Many kinds of plots in one figure ───────────────────────────────────────────────────────────

const PLANE_PATH = Makie.BezierPath([Makie.MoveTo(0, 0.5), Makie.LineTo(0.12, 0.1), Makie.LineTo(0.5, -0.1), Makie.LineTo(0.1, -0.1), Makie.CurveTo((0.1, -0.3), (0.2, -0.4), (0.2, -0.5)),
    Makie.LineTo(-0.2, -0.5), Makie.CurveTo((-0.2, -0.4), (-0.1, -0.3), (-0.1, -0.1)), Makie.LineTo(-0.5, -0.1), Makie.LineTo(-0.12, 0.1), Makie.ClosePath()])

stress!("marker_zoo";
    looks = "A legend of every kind of marker, with growing sizes, turning, with outlines and, in one step, with a glow.",
    attacks = "Each shape of marker, sizes that differ in x and y, and changes of the marker, outline and glow alone.",
    ## CairoMakie draws no glow, and centres an outline on the edge of the marker. WgpuMakie draws it outside, as GLMakie does.
    judges = (:fresh, :cairo), cairo_steps = [0], steps = 3,
    ## Makie accepts only a new marker of the same type as the old one.
    state = (k, m) -> (; shapes = k == 2 ? [:diamond, :hexagon, :dtriangle, :star8, :xcross, 'Q', '♞', :star4, Circle, Rect] :
                                           [:circle, :rect, :utriangle, :star5, :cross, 'g', '☎', PLANE_PATH, Circle, Rect],
        glow = k == 1 ? 8 : 0, stroke = (0, 2, 2, 5)[k+1], turn = 0.1k),
    draw = function (s; split = false)
        fig = Figure(size = (700, 600))
        ax = Axis(fig[1, 1]; limits = (0, 13, 0, 11), xgridvisible = false)
        plots = map(enumerate(s.shapes)) do (row, marker)
            scatter!(ax, 1:12, fill(row, 12); marker, markersize = [Vec2f(10 + 3i, i > 8 ? 20 : 10 + 3i) for i in 1:12], rotation = [s.turn + 0.2i for i in 1:12],
                color = 1:12, colormap = :viridis, strokewidth = s.stroke, strokecolor = :black, glowwidth = s.glow, glowcolor = :red)
        end
        return (; fig, plots)
    end,
    change! = function (h, s)
        for (p, marker) in zip(h.plots, s.shapes)
            Makie.update!(p; marker, rotation = [s.turn + 0.2i for i in 1:12], strokewidth = s.stroke, glowwidth = s.glow)
        end
    end)

stress!("image_markers";
    looks = "Weather stations on a map, each shown as a small picture.",
    attacks = "A picture as the marker of a scatter plot, and a change of that picture.",
    judges = (:fresh, :cairo), steps = 1,
    state = (k, m) -> (; picture = [RGBf(i / 16, j / 16, (i - 8)^2 + (j - 8)^2 < 30 ? k : 1 - k) for i in 1:16, j in 1:16]),
    draw = function (s; split = false)
        fig = Figure(size = (400, 300))
        ax = Axis(fig[1, 1]; limits = (0, 5, 0, 5))
        p = scatter!(ax, [Point2f(1, 1), Point2f(2.5, 3), Point2f(4, 2)]; marker = s.picture, markersize = 60)
        return (; fig, p)
    end,
    change! = (h, s) -> (h.p.marker = s.picture))

stress!("missing_with_outline";
    looks = "Measurements coloured by a value. Points without a value are shown as an empty outline.",
    attacks = "Markers whose colour is fully transparent, but whose outline isn't.",
    judges = (:cairo,),
    state = (k, m) -> (; values = [i % 3 == 0 ? NaN : i for i in 1:60]),
    draw = function (s; split = false)
        fig = Figure(size = (500, 300))
        ax = Axis(fig[1, 1])
        scatter!(ax, 1:60, sin.((1:60) ./ 6); color = s.values, markersize = 26, strokewidth = 2, strokecolor = :black, nan_color = :transparent)
        return (; fig)
    end)

stress!("county_map";
    looks = "A map of 2,500 counties with borders. Some have lakes as holes, and one region is marked in half-transparent red.",
    attacks = "Polygons with holes, borders that cover their neighbours, half-transparent polygons over opaque ones, and small labels.",
    judges = (:fresh, :cairo), steps = 2,
    state = function (k, m)
        r, side = rng(9), many(50, sqrt(m))
        corner = [Point2f(i + 0.3rand(r), j + 0.3rand(r)) for i in 0:side, j in 0:side]
        counties = map(CartesianIndices((side, side))) do I
            i, j = Tuple(I)
            outside = [corner[i, j], corner[i+1, j], corner[i+1, j+1], corner[i, j+1]]
            (i + j) % 7 == 0 ? Polygon(outside, [reverse(ring(i - 0.35, j - 0.35, 0.2, 8))]) : Polygon(outside)
        end
        return (; counties = vec(counties), values = rand(r, side^2), x = (0, side) .+ (0, 1, 0)[k+1] .* side ./ 9, side)
    end,
    draw = function (s; split = false)
        fig = Figure(size = (700, 600))
        ax = Axis(fig[1, 1]; limits = (s.x, (0, s.side)), backgroundcolor = :lightblue)
        poly!(ax, s.counties; color = s.values, colormap = :greens, strokewidth = 1, strokecolor = :gray30)
        poly!(ax, [Polygon(ring(20, 20, 9, 60)), Polygon(ring(28, 22, 9, 3))]; color = (:red, 0.4), strokewidth = 3, strokecolor = (:darkred, 0.6))
        text!(ax, [Point2f(5i, 5j) for i in 1:9 for j in 1:9]; text = ["C$i$j" for i in 1:9 for j in 1:9], fontsize = 11, align = (:center, :center))
        return (; fig, ax)
    end,
    change! = (h, s) -> xlims!(h.ax, s.x))

stress!("recording";
    looks = "200,000 samples of a voltage with spikes and pauses, a band for the noise, error bars and 52,000 tick marks for spikes.",
    attacks = "Thinning out a long line: spikes of one sample, NaN gaps, zooms by 1,000, and a dashed copy.",
    ## At step 3, more than 1,000 points share a pixel column, and the two backends mix so many antialiased edges differently.
    judges = (:fresh, :cairo), cairo_steps = [0, 1, 2, 4], steps = 4,
    state = function (k, m)
        r, n = rng(10), many(200_000, m)
        t = range(0, 100; length = n)
        v = [sin(x) + 0.1randn(r) for x in t]
        v[5_000:9_973:n] .= 4
        v[n÷3:n÷3+n÷40] .= NaN
        v[n÷2] = NaN
        return (; t, v, spikes = [100rand(r)^2 for _ in 1:many(52_000, m)], x = ((0, 100), (30, 40), (49.99, 50.05), (-50, 250), (0, 100))[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (900, 400))
        ax = Axis(fig[1, 1]; limits = (s.x, (-3, 5)), xlabel = "t / s")
        coarse = 0:0.5:100
        band!(ax, coarse, sin.(coarse) .- 0.4, sin.(coarse) .+ 0.4; color = (:orange, 0.5))
        lines!(ax, s.t, s.v; color = :black, linewidth = 1.5)
        lines!(ax, coarse, 1.5 .+ sin.(coarse); color = :blue, linestyle = :dash, linewidth = 3)
        errorbars!(ax, 0:5:100, fill(3, 21), 0.2:0.05:1.2; color = :red, whiskerwidth = 8)
        linesegments!(ax, [Point2f(x, y) for x in s.spikes for y in (-2.9, -2.4)]; color = :purple, linewidth = 1)
        return (; fig, ax)
    end,
    change! = (h, s) -> xlims!(h.ax, s.x))

stress!("spectra_dashboard";
    looks = "Heatmaps with even and uneven cells, a photo, filled and plain contours, a log axis and colour bars.",
    attacks = "Cells of very different size, NaN and values beyond the colour range, a log axis, and an image that is upside down if its direction is wrong.",
    judges = (:fresh, :cairo), steps = 2,
    state = function (k, m)
        z = [sin(x / 4) * cos(y / 3) + 0.02x for x in 1:40, y in 1:30]
        z[10:12, 5:9] .= NaN
        return (; z, range = ((-0.5, 0.9), (-1, 1), (-0.5, 0.9))[k+1], colormap = k == 1 ? :magma : :viridis)
    end,
    draw = function (s; split = false)
        fig = Figure(size = (900, 600))
        a = Axis(fig[1, 1]; title = "Even")
        p = heatmap!(a, s.z; colorrange = s.range, colormap = s.colormap, lowclip = :red, highclip = :magenta, nan_color = :gray)
        Colorbar(fig[1, 2], p)
        b = Axis(fig[1, 3]; xscale = log10, title = "Uneven, log")
        q = heatmap!(b, 10 .^ range(-3, 3; length = 41), cumsum(1:31) ./ 10, s.z; colorrange = s.range, colormap = s.colormap)
        c = Axis(fig[2, 1]; title = "Photo", aspect = DataAspect())
        image!(c, [RGBf(i / 60, j / 40, i < 15 && j > 30 ? 1 : 0) for i in 1:60, j in 1:40])
        d = Axis(fig[2, 3]; title = "Contours")
        clean = replace(s.z, NaN => 0.0)
        contourf!(d, 1:40, 1:30, clean; levels = 8)
        contour!(d, 1:40, 1:30, clean; levels = 5, color = :black, labels = true)
        return (; fig, p, q)
    end,
    change! = (h, s) -> foreach(p -> Makie.update!(p; colorrange = s.range, colormap = s.colormap), (h.p, h.q)))

stress!("statistics_report";
    looks = "One page of a report: bars, a histogram, box plots, violins, hexagonal bins and a density, with a legend.",
    attacks = "Recipes that make many small plots, half-transparent fills with outlines, and a legend over the plots.",
    judges = (:fresh, :cairo), steps = 1,
    state = (k, m) -> (r = rng(11 + k); (; samples = randn(r, 5_000) .+ rand(r, (0, 4), 5_000), group = rand(r, 1:4, 5_000), heights = rand(r, 12))),
    draw = function (s; split = false)
        fig = Figure(size = (900, 600))
        samples, heights = Observable(s.samples), Observable(s.heights)
        a = Axis(fig[1, 1]; limits = (nothing, (0, 2.2)))
        barplot!(a, repeat(1:4, 3), heights; stack = repeat(1:3, inner = 4), color = repeat(1:3, inner = 4), strokewidth = 2)
        errorbars!(a, 1:4, fill(1.9, 4), fill(0.2, 4); whiskerwidth = 12)
        b = Axis(fig[1, 2]; limits = (-5, 9, 0, 0.3))
        hist!(b, samples; bins = -5:0.25:9, normalization = :pdf, color = (:blue, 0.4), strokewidth = 1, label = "histogram")
        density!(b, samples; color = (:red, 0.3), strokecolor = :red, strokewidth = 3, label = "density", boundary = (-5, 9))
        axislegend(b; backgroundcolor = (:white, 0.8))
        c = Axis(fig[1, 3]; limits = (0, 5, -5, 9))
        boxplot!(c, s.group, samples; color = :orange, show_notch = true)
        d = Axis(fig[2, 1]; limits = (0, 5, -6, 10))
        violin!(d, s.group, samples; color = (:teal, 0.5), strokewidth = 2, show_median = true)
        e = Axis(fig[2, 2:3]; limits = (-5, 9, -4, 4))
        h = hexbin!(e, @lift(Point2f.($samples, 0.7 .* circshift($samples, 1) .- 1)); bins = 40, colorrange = (0, 30), strokewidth = 0.5)
        Colorbar(fig[2, 4], h)
        return (; fig, samples, heights, s)
    end,
    ## The groups differ between the states, so only the samples and the heights change.
    change! = (h, s) -> (h.samples[] = s.samples; h.heights[] = s.heights))
## The groups of both steps have to be equal for the comparison with a new figure.
let p = pop!(STRESS_PLOTS)
    state = (k, m) -> merge(p.state(k, m), (; group = p.state(0, m).group))
    push!(STRESS_PLOTS, StressPlot(p.name, p.looks, p.attacks, p.steps, p.judges, p.cairo_steps, p.loose, p.unjudged, state, p.draw, p.change!, p.check))
end

stress!("wind_field";
    looks = "Wind over an island: streamlines, arrows with their own colour, and isobars.",
    attacks = "Recipes that work in pixels, so that the arrows change when the axis moves.",
    judges = (:fresh, :cairo), steps = 2,
    state = (k, m) -> (; wind = k == 1 ? 1.4 : 0.9, x = k == 2 ? (-1.0, 3.0) : (-3.0, 3.0)),
    draw = function (s; split = false)
        fig = Figure(size = (900, 450))
        wind = Observable(s.wind)
        flow(p, w) = Point2f(w - p[2]^2 / 4, sin(p[1]) * w)
        a = Axis(fig[1, 1]; limits = (s.x, (-3, 3)))
        streamplot!(a, @lift(p -> flow(p, $wind)), -3 .. 3, -3 .. 3; colormap = :magma, linewidth = 2)
        b = Axis(fig[1, 2]; limits = (s.x, (-3, 3)))
        grid = vec([Point2f(x, y) for x in -2.8:0.4:2.8, y in -2.8:0.4:2.8])
        arrows2d!(b, grid, @lift([0.3f0 * Vec2f(flow(p, $wind)) for p in grid]); color = [p[1] for p in grid], colormap = :turbo)
        contour!(b, -3:0.1:3, -3:0.1:3, (x, y) -> x^2 - y^2; levels = 9, color = (:black, 0.5))
        return (; fig, axes = (a, b), wind)
    end,
    change! = (h, s) -> (h.wind[] = s.wind; foreach(ax -> xlims!(ax, s.x), h.axes)))

stress!("brain_scan";
    looks = "A scan of a head: the volume, a surface of equal density, slices, and a segmentation as voxels.",
    attacks = "Volumes with each way of drawing them and voxels, with new data and new settings.",
    steps = 3,
    state = function (k, m)
        n = many(24, cbrt(m))
        at = range(-1, 1; length = n)
        data = Float32[exp(-3 * (x^2 + 2y^2 + z^2)) + 0.2sin(5x + 0.5min(k, 2)) for x in at, y in at, z in at]
        return (; data, isovalue = k == 2 ? 0.7f0 : 0.5f0, colormap = k == 1 ? :viridis : :plasma)
    end,
    draw = function (s; split = false)
        fig = Figure(size = (900, 600))
        data = Observable(s.data)
        styles = [(:absorption, (; absorption = 5f0)), (:iso, (; isovalue = s.isovalue, isorange = 0.05f0)), (:mip, (;))]
        volumes = map(enumerate(styles)) do (i, (algorithm, kw))
            volume!(scene3d(fig[1, i]), -1 .. 1, -1 .. 1, -1 .. 1, data; algorithm, colormap = s.colormap, colorrange = (0, 1), kw...)
        end
        voxels!(scene3d(fig[2, 1]), -1 .. 1, -1 .. 1, -1 .. 1, @lift(ifelse.($data .> 0.4, $data, NaN32)); colorrange = (0, 1.2), gap = 0.1)
        n = size(s.data, 1)
        slices = volumeslices!(scene3d(fig[2, 2]), 1:n, 1:n, 1:n, data; colorrange = (0, 1))
        contour!(scene3d(fig[2, 3]), -1 .. 1, -1 .. 1, -1 .. 1, data; levels = 4, alpha = 0.3)
        return (; fig, data, volumes, slices)
    end,
    change! = function (h, s)
        h.data[] = s.data
        foreach(p -> (p.colormap = s.colormap), h.volumes)
        h.volumes[2].isovalue = s.isovalue
    end)

stress!("extreme_numbers";
    looks = "Clock times near 1.7e9 with milliseconds between them, lengths near 1e-12, one lonely point and an empty plot, with linked axes.",
    attacks = "Coordinates that 32-bit numbers can't tell apart, plots without points, and a zoom that changes how Makie rescales them.",
    ## Makie moves the origin of large numbers only after a large change, so the 32-bit positions of a new figure can
    ## differ in the last digit, which moves an antialiased edge by a fraction of a pixel.
    judges = (:fresh, :cairo), loose = 20, steps = 3,
    state = function (k, m)
        r = rng(12)
        t = 1.7e9 .+ (0:499) ./ 1000
        return (; t, v = cumsum(randn(r, 500)), x = 1.7e9 .+ ((0.0, 0.5), (0.2, 0.21), (-1e6, 1e6), (0.0, 0.5))[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (800, 600))
        a = Axis(fig[1, 1]; limits = (s.x, (-40, 40)))
        lines!(a, s.t, s.v; color = :blue)
        scatter!(a, s.t, s.v; color = :black, markersize = 5)
        b = Axis(fig[2, 1])
        barplot!(b, s.t[1:50:end], 1:10; width = 0.02, color = :orange, strokewidth = 1)
        linkxaxes!(a, b)
        xlims!(a, s.x)
        c = Axis(fig[1, 2]; title = "1e-12")
        scatterlines!(c, 1e-12 .* (1:10), 1e-15 .* (1:10) .^ 2; color = :green)
        d = Axis(fig[2, 2]; title = "One and none")
        scatter!(d, Point2f[]; color = :red)
        lines!(d, Point2f[]; color = Float32[])
        text!(d, Point2f[]; text = String[])
        poly!(d, Polygon{2,Float32}[]; color = :blue)
        scatter!(d, [Point2f(3, 4)]; markersize = 20)
        lines!(d, [Point2f(3, 4)]; color = :red)
        return (; fig, a)
    end,
    change! = (h, s) -> xlims!(h.a, s.x))

stress!("notes_over_data";
    looks = "A figure for a talk: 60,000 points with a trend, a grey zone, callouts, and plots moved up or down with translate!.",
    attacks = "Order of drawing in a 2D axis that mixes opaque plots and plots with antialiased edges, text, and translations in z.",
    judges = (:fresh, :split, :cairo), steps = 2,
    state = function (k, m)
        r, n = rng(13), many(60_000, m)
        return (; points = [Point2f(10rand(r), 5 + 1.5randn(r)) for _ in 1:n], colors = random_colors(r, n), x = (0, 10) .+ (0, 0.2, 0)[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (700, 500))
        ax = Axis(fig[1, 1]; limits = (s.x, (0, 10)))
        late = lines!(ax, 0 .. 11, x -> 5 + sin(x); color = :red, linewidth = 14)
        translate!(late, 0, 0, 5)
        vspan!(ax, 2, 4; color = (:gray, 0.6))
        scatter_parts!(ax, s.points; split, color = s.colors, markersize = 9)
        behind = poly!(ax, Rect2f(1, 1, 9, 8); color = :yellow)
        translate!(behind, 0, 0, -5)
        vspan!(ax, 6, 7; color = (:black, 0.5))
        lines!(ax, 0 .. 11, x -> 4 - sin(x); color = (:blue, 0.5), linewidth = 14)
        scatter!(ax, [Point2f(5, 5), Point2f(5.2, 5)]; color = [:white, :cyan], markersize = 60, strokewidth = 1)
        text!(ax, Point2f(5, 5); text = "peak", align = (:center, :center), fontsize = 26)
        textlabel!(ax, Point2f(8, 8); text = "outlier", fontsize = 22)
        return (; fig, ax)
    end,
    change! = (h, s) -> xlims!(h.ax, s.x))

stress!("callouts";
    looks = "A small plot with a half-transparent zone over a yellow area that is moved behind everything.",
    attacks = "The same order of drawing as notes_over_data, in an axis without a large plot, which the renderer draws in another way.",
    judges = (:cairo,),
    state = (k, m) -> (;),
    draw = function (s; split = false)
        fig = Figure(size = (400, 300))
        ax = Axis(fig[1, 1]; limits = (0, 10, 0, 10))
        vspan!(ax, 2, 4; color = (:gray, 0.6))
        behind = poly!(ax, Rect2f(1, 1, 8, 5); color = :yellow)
        translate!(behind, 0, 0, -5)
        return (; fig)
    end)

stress!("boxed_labels";
    looks = "Eight small plots, each with a label in a box.",
    attacks = "textlabel!, which Makie puts at z = 10,000, the nearest height that the camera of a 2D axis shows.",
    judges = (:cairo,),
    state = (k, m) -> (;),
    draw = function (s; split = false)
        fig = Figure(size = (900, 130))
        for i in 1:8
            ax = Axis(fig[1, i]; limits = (0, 10, 0, 10), title = "$i")
            hidedecorations!(ax)
            i in (3, 6) && vspan!(ax, 2, 8; color = :green)
            textlabel!(ax, Point2f(5, 7); text = "LAB", fontsize = 16)
        end
        return (; fig)
    end)

stress!("zoom_inset";
    looks = "A volcano plot of 60,000 genes with an inset that magnifies one corner, a legend inside the plot and a second, linked plot.",
    attacks = "Several scenes over each other: the points behind the inset and the legend mustn't show through.",
    judges = (:fresh, :split, :cairo), steps = 2,
    state = function (k, m)
        r, n = rng(14), many(60_000, m)
        x = 2 .* randn(r, n)
        points = [Point2f(a, abs(a) * rand(r) * 3) for a in x]
        return (; points, colors = [p[2] > 6 ? RGBf(0.8, 0, 0) : RGBf(0.5, 0.5, 0.6rand(r)) for p in points], limits = (0.5k, 4 + 0.5k, 5, 9))
    end,
    draw = function (s; split = false)
        fig = Figure(size = (900, 500))
        a, b = Axis(fig[1, 1]), Axis(fig[1, 2]; yaxisposition = :right)
        linkaxes!(a, b)
        limits!(a, -8, 8, 0, 20)
        scatter_parts!(a, s.points; split, color = s.colors, markersize = 8)
        scatter_parts!(b, s.points; split, color = s.colors, markersize = 8, marker = :rect)
        inset = Axis(fig[1, 1]; width = Relative(0.45), height = Relative(0.45), halign = 0.95, valign = 0.95, limits = s.limits, backgroundcolor = :white)
        scatter_parts!(inset, s.points; split, color = s.colors, markersize = 14, strokewidth = 1)
        translate!(inset.blockscene, 0, 0, 100)
        lines!(a, -8 .. 8, x -> 6.0; color = :black, label = "limit")
        axislegend(a; position = :lb, backgroundcolor = :white)
        return (; fig, inset)
    end,
    change! = (h, s) -> limits!(h.inset, s.limits...))

stress!("panned_sheet";
    looks = "A map of 60,000 trees on a sheet larger than the window, which the user moves.",
    attacks = "Skipping hidden markers in a scene that lies partly outside the window.",
    judges = (:fresh, :split), steps = 3,
    state = function (k, m)
        r, n = rng(15), many(60_000, m)
        corner = (Vec2f(0), Vec2f(-300, -250), Vec2f(-700, -20), Vec2f(250, 180))[k+1]
        return (; points = [Point2f(1200rand(r), 900rand(r)) for _ in 1:n], colors = random_colors(r, n), area = Makie.Rect2i(corner, Vec2f(1200, 900)))
    end,
    draw = function (s; split = false)
        fig = Figure(size = (600, 450))
        area = Observable(s.area)
        sheet = Scene(fig.scene; viewport = area, camera = campixel!, clear = true, backgroundcolor = :beige)
        scatter_parts!(sheet, s.points; split, color = s.colors, markersize = 24)
        return (; fig, area)
    end,
    change! = (h, s) -> h.area[] = s.area)

# The share of the pixels of `img` for which `test(red, green, blue)` holds.
share(test, img) = count(c -> test(Float32(c.r), Float32(c.g), Float32(c.b)), img) / length(img)

stress!("labels_over_model";
    looks = "A machine part in 3D with markers and lines that must stay visible in front of it (overdraw = true).",
    attacks = "`overdraw`, which draws a plot over what is in front of it.",
    judges = (:fresh, :check), steps = 1,
    state = (k, m) -> (; eye = around(3k)),
    draw = function (s; split = false)
        fig = Figure(size = (400, 400))
        ax = scene3d(fig[1, 1])
        mesh!(ax, Rect3f(Point3f(-1), Vec3f(2)); color = :gray)
        scatter!(ax, Point3f(0); color = :red, markersize = 60, overdraw = true)
        lines!(ax, [Point3f(-0.8, -0.8, -0.8), Point3f(0.8, 0.8, 0.8)]; color = RGBf(0, 0, 1), linewidth = 12, overdraw = true)
        look!(ax.scene, s.eye)
        return (; fig, ax)
    end,
    change! = (h, s) -> look!(h.ax.scene, s.eye),
    ## The marker has 60 pixels across, so it covers about 1.7 % of the picture, less the line over it.
    check = (img, s) -> share((r, g, b) -> r > 0.8 && g < 0.3 && b < 0.3, img) > 0.005 ? "" : "the red marker isn't in the picture")

# Makie itself accepts only a new value of the same type, so a solid line (`linestyle = nothing`) can't become dashed.
# Each entry changes one setting of one plot: the plot, the name of the setting, and its value before and after.
const SETTINGS = [
    (:scatter, :markersize, 20, 30), (:scatter, :marker, :rect, :star5), (:scatter, :rotation, 0.0, 0.7), (:scatter, :strokewidth, 2, 6),
    (:scatter, :strokecolor, :black, :red), (:scatter, :glowwidth, 0, 10), (:scatter, :glowcolor, :red, :blue), (:scatter, :colormap, :viridis, :hot),
    (:scatter, :colorrange, (0, 1), (0, 3)), (:scatter, :alpha, 1.0, 0.4), (:scatter, :marker_offset, Vec3f(0), Vec3f(15, 5, 0)),
    (:lines, :linestyle, :dot, :dash), (:lines, :linewidth, 4, 9), (:lines, :color, :black, :green), (:lines, :linecap, :butt, :round), (:lines, :alpha, 1.0, 0.3),
    (:linesegments, :linestyle, :dash, :dot), (:linesegments, :linewidth, 5, 12), (:linesegments, :linecap, :butt, :square),
    (:text, :text, "Text", "Other"), (:text, :fontsize, 30, 45), (:text, :font, :regular, :bold), (:text, :rotation, 0.0, 0.5), (:text, :align, (:left, :bottom), (:center, :top)),
    (:text, :offset, (0, 0), (20, 10)), (:text, :strokewidth, 0, 2), (:text, :strokecolor, :black, :red), (:text, :color, :black, :blue), (:text, :glowwidth, 0.0, 6.0),
    (:heatmap, :colormap, :viridis, :magma), (:heatmap, :colorrange, (0, 1), (0, 2)), (:heatmap, :interpolate, false, true), (:heatmap, :nan_color, :transparent, :red),
    (:heatmap, :highclip, :black, :white), (:heatmap, :colorscale, identity, sqrt),
    (:mesh, :color, :orange, :green), (:mesh, :shading, true, false), (:mesh, :shininess, 32f0, 2f0), (:mesh, :specular, Vec3f(0.2), Vec3f(1)), (:mesh, :diffuse, Vec3f(1), Vec3f(0.3)),
    (:mesh, :transparency, false, true), (:mesh, :clip_planes, Plane3f[], [Plane3f(Vec3f(0, 0, 1), 0.3f0)]), (:mesh, :visible, true, false),
    (:surface, :colormap, :viridis, :magma), (:surface, :color, zeros(12, 12), [Float64(i) for i in 1:12, j in 1:12]), (:surface, :interpolate, true, false),
    (:meshscatter, :markersize, 0.3, 0.5), (:meshscatter, :rotation, Makie.qrotation(Vec3f(1), 0), Makie.qrotation(Vec3f(1), 1)), (:meshscatter, :color, :red, :blue),
    (:meshscatter, :marker, normal_mesh(Rect3f(Point3f(-0.5), Vec3f(1))), normal_mesh(Sphere(Point3f(0), 0.5f0))),
    (:volume, :algorithm, :mip, :iso), (:volume, :isovalue, 0.5f0, 0.3f0), (:volume, :absorption, 1f0, 8f0), (:volume, :colormap, :viridis, :magma),
]

stress!("settings_panel";
    looks = "One small plot of each kind next to a panel with sliders. The user changes one setting after another.",
    attacks = "Settings that change alone. Each one has to reach the renderer, although nothing else changed.",
    steps = length(SETTINGS),
    ## Step k changes the setting with number k, and sets the one before it back.
    state = (k, m) -> (; settings = Dict((plot, name) => i == k ? after : before for (i, (plot, name, before, after)) in enumerate(SETTINGS))),
    draw = function (s; split = false)
        fig = Figure(size = (900, 500))
        kw(plot) = (name => value for ((p, name), value) in s.settings if p == plot)
        flat(at, limits) = (ax = Axis(at; limits); hidedecorations!(ax); ax)
        points = [Point3f(cos(i), sin(i), i / 6) for i in 1:6]
        deep(at) = (ax = scene3d(at); look!(ax.scene, (3, 3, 2.5)); ax)
        plots = Dict(
            :scatter => scatter!(flat(fig[1, 1], (0, 6, 0, 1)), 1:5, fill(0.5, 5); color = 0:0.25:1, kw(:scatter)...),
            :lines => lines!(flat(fig[1, 2], (0, 6, -1.5, 1.5)), 0:6, sin; kw(:lines)...),
            :linesegments => linesegments!(flat(fig[1, 3], (0, 6, -1.5, 1.5)), 0:5, sin.(0:5); kw(:linesegments)...),
            :text => text!(flat(fig[1, 4], (0, 6, 0, 6)), 1, 3; kw(:text)...),
            :heatmap => heatmap!(flat(fig[2, 1], (0, 8, 0, 8)), [i == j ? NaN : i * j / 40 for i in 1:8, j in 1:8]; kw(:heatmap)...),
            :mesh => mesh!(deep(fig[2, 2]), Sphere(Point3f(0), 1f0); kw(:mesh)...),
            :surface => surface!(deep(fig[2, 3]), range(-1, 1; length = 12), range(-1, 1; length = 12), [sin(i) * cos(j) / 3 for i in 1:12, j in 1:12]; kw(:surface)...),
            :meshscatter => meshscatter!(deep(fig[2, 4]), points; kw(:meshscatter)...),
            :volume => volume!(deep(fig[1:2, 5]), -1 .. 1, -1 .. 1, -1 .. 1, [exp(-(x^2 + y^2 + z^2) / 20) for x in -7:7, y in -7:7, z in -7:7]; colorrange = (0, 1), kw(:volume)...),
        )
        return (; fig, plots, settings = copy(s.settings))
    end,
    change! = function (h, s)
        for (at, value) in s.settings
            h.settings[at] === value && continue
            Makie.update!(h.plots[at[1]]; at[2] => value)
            h.settings[at] = value
        end
    end)

# ── Streams: the data changes in each step ──────────────────────────────────────────────────────

stress!("rolling_signal";
    looks = "A heart monitor: three channels that move to the left, with a peak marker and a time axis that follows.",
    attacks = "Lines that keep their number of points but change all of them, written into the same array, while the limits move.",
    judges = (:fresh, :cairo), steps = 8,
    state = function (k, m)
        n = many(60_000, m)
        t = 0.05k .+ range(0, 4; length = n)
        beat(x) = exp(-200 * (mod(x, 1) - 0.5)^2) + 0.1sin(40x)
        channels = [[Point2f(x, beat(x * (0.8 + 0.2c)) + 1.5c) for x in t] for c in 1:3]
        return (; channels, x = extrema(t), peak = channels[1][argmax(last.(channels[1]))])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (800, 400))
        ax = Axis(fig[1, 1]; limits = (s.x, (1, 6)))
        channels = [Observable(copy(c)) for c in s.channels]
        peak = Observable([s.peak])
        for (c, color) in zip(channels, (:green, :orange, (:blue, 0.4)))
            lines!(ax, c; color, linewidth = 3)
        end
        scatter!(ax, peak; color = :red, markersize = 20)
        return (; fig, ax, channels, peak)
    end,
    change! = function (h, s)
        for (c, new) in zip(h.channels, s.channels)
            c.val .= new
            notify(c)
        end
        h.peak[] = [s.peak]
        xlims!(h.ax, s.x)
    end)

stress!("detector_hits";
    looks = "Hits of a particle detector that collect until the run is reset, with lines from the centre to each hit.",
    attacks = "Counts around the threshold of 50,000: one fewer, exact, one more, far more, none, and back.",
    judges = (:fresh, :split), steps = 11,
    state = function (k, m)
        limit = many(50_000, m)
        n = (100, limit - 1, limit, limit + 1, limit * 7 ÷ 5, limit + 1, limit - 1, 0, limit, 1, limit * 7 ÷ 5, limit * 7 ÷ 5)[k+1]
        r = rng(k == 11 ? 16 : 15)
        colors = random_colors(r, limit * 7 ÷ 5)
        points = [Point2f(randn(r), randn(r)) for _ in 1:limit*7÷5]
        return (; points = points[1:n], colors = colors[1:n])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (700, 380))
        a, b = Axis(fig[1, 1]; limits = (-3, 3, -3, 3)), Axis(fig[1, 2]; limits = (-3, 3, -3, 3))
        hits = scatter_parts!(a, s.points; split, color = s.colors, markersize = 12)
        tracks = segments_parts!(b, [p * f for p in s.points for f in (0.9f0, 1.1f0)]; split, color = s.colors, linewidth = fill(6, length(s.points)))
        return (; fig, hits = hits[1], tracks = tracks[1])
    end,
    change! = function (h, s)
        Makie.update!(h.hits; arg1 = s.points, color = s.colors)
        Makie.update!(h.tracks; arg1 = [p * f for p in s.points for f in (0.9f0, 1.1f0)], color = repeat(s.colors; inner = 2), linewidth = fill(6, 2length(s.points)))
    end)

stress!("recoloured_cells";
    looks = "60,000 cells whose colour changes with the selected gene while they stay in place. The outline marks the selected ones.",
    attacks = "Colours and outlines that change without positions: from one colour to many, from opaque to half-transparent and back.",
    judges = (:fresh, :split), steps = 7,
    state = function (k, m)
        r, n = rng(17), many(60_000, m)
        points = [Point2f(randn(r), randn(r)) for _ in 1:n]
        many_colors(seed, alpha) = [RGBAf(c.r, c.g, c.b, alpha) for c in random_colors(rng(seed), n)]
        one(c) = fill(RGBAf(Makie.to_color(c)), n)
        colors = (many_colors(1, 1), many_colors(2, 1), many_colors(2, 0.3), many_colors(2, 1), one(:white), many_colors(3, 1), many_colors(4, 1), one(:gray))[k+1]
        return (; points, colors, stroke = k in (6, 7) ? 3 : 1)
    end,
    draw = function (s; split = false)
        fig = Figure(size = (500, 400))
        ax = Axis(fig[1, 1]; limits = (-3, 3, -3, 3))
        plots = scatter_parts!(ax, s.points; split, color = s.colors, markersize = 13, strokewidth = s.stroke, strokecolor = :black)
        return (; fig, plots)
    end,
    change! = (h, s) -> Makie.update!(only(h.plots); color = s.colors, strokewidth = s.stroke))

stress!("selected_stations";
    looks = "White stations on a map. The outline of each shows its state, which changes while the stations stay in place.",
    attacks = "One colour for all markers with an outline colour for each, which changes alone.",
    judges = (:fresh, :cairo), steps = 3,
    state = (k, m) -> (; outlines = k == 0 ? fill(RGBAf(0, 0, 0, 1), 40) : [RGBAf(Makie.to_color(isodd(i ÷ k) ? :red : :blue)) for i in 1:40]),
    draw = function (s; split = false)
        fig = Figure(size = (400, 300))
        ax = Axis(fig[1, 1]; limits = (0, 9, 0, 6))
        outlines = Observable(s.outlines)
        scatter!(ax, [Point2f(i, j) for i in 1:8 for j in 1:5]; color = :white, markersize = 24, strokewidth = 2, strokecolor = outlines)
        return (; fig, outlines)
    end,
    change! = (h, s) -> (h.outlines[] = s.outlines))

stress!("swarm";
    looks = "A swarm of 60,000 animals that keep their colours while they move, grow, turn and change their symbol.",
    attacks = "Positions, sizes, rotations and markers that change one at a time, with everything else kept.",
    judges = (:fresh, :split), steps = 6,
    state = function (k, m)
        r, n = rng(18), many(60_000, m)
        base = [Point2f(randn(r), randn(r)) for _ in 1:n]
        colors = random_colors(r, n)
        turn = k >= 1 ? 0.3k : 0.0
        points = [Point2f(p[1] * cos(turn) - p[2] * sin(turn), p[1] * sin(turn) + p[2] * cos(turn)) for p in base]
        return (; points, colors, sizes = k >= 2 ? [4f0 + 30rand(r)^8 for _ in 1:n] : fill(10f0, n), rotations = k >= 3 ? 6f0 .* rand(r, Float32, n) : zeros(Float32, n),
            marker = (:circle, :circle, :circle, :utriangle, :star5, :cross, :rect)[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (500, 400))
        ax = Axis(fig[1, 1]; limits = (-3, 3, -3, 3))
        plots = scatter_parts!(ax, s.points; split, color = s.colors, markersize = s.sizes, rotation = s.rotations, marker = s.marker)
        return (; fig, plots)
    end,
    change! = (h, s) -> Makie.update!(only(h.plots); arg1 = s.points, markersize = s.sizes, rotation = s.rotations, marker = s.marker))

stress!("live_spectrogram";
    looks = "A waterfall of sound spectra that moves by one row in each step, with contours and a colour bar that adapts.",
    attacks = "New values in a heatmap, first of the same size and then of another, NaN rows, and a colour range that follows the data.",
    judges = (:fresh, :cairo), steps = 5,
    state = function (k, m)
        w, h = k == 4 ? (80, 60) : (120, 90)
        z = Float32[(1 + 0.3k) * exp(-(y - 40 - 20sin((x + 5k) / 15))^2 / 50) for x in 1:w, y in 1:h]
        k in (2, 3) && (z[20+k, :] .= NaN)
        return (; z)
    end,
    draw = function (s; split = false)
        fig = Figure(size = (700, 400))
        ax = Axis(fig[1, 1]; limits = (0, 120, 0, 90))
        p = heatmap!(ax, s.z; colormap = :magma)
        c = contour!(ax, s.z; levels = [0.5], color = :white, linewidth = 2)
        Colorbar(fig[1, 2], p)
        return (; fig, plots = (p, c))
    end,
    change! = (h, s) -> foreach(p -> Makie.update!(p; arg1 = s.z), h.plots))

stress!("water_waves";
    looks = "Waves on water as a surface of 137,000 triangles, while the camera flies around it, with a buoy.",
    attacks = "A large surface whose heights and camera change in the same step, so nothing known from the last frame holds.",
    ## Makie sets the nearest and farthest depth of a 3D camera when the camera moves, from the data at that moment, so
    ## they depend on the steps before. That changes a sample of a few pixels where two pieces cut through each other.
    steps = 6, loose = 20,
    state = function (k, m)
        n = many(263, sqrt(m))
        xs = range(-4, 4; length = n)
        return (; xs, z = Float32[(k == 3 ? 1.5 : 0.4) * sin(3hypot(x, y) - k) for x in xs, y in xs], eye = around(4k; distance = 9, height = 2.5))
    end,
    draw = function (s; split = false)
        fig = Figure(size = (550, 400))
        ax = scene3d(fig[1, 1])
        z = Observable(s.z)
        surface!(ax, s.xs, s.xs, z; colormap = :blues, colorrange = (-1.5, 1.5))
        meshscatter!(ax, @lift([Point3f(0, 0, $z[end÷2, end÷2])]); color = :red, markersize = 0.5)
        look!(ax.scene, s.eye)
        return (; fig, ax, z)
    end,
    change! = (h, s) -> (h.z[] = s.z; look!(h.ax.scene, s.eye)))

stress!("breathing_lung";
    looks = "A simulated lung: a mesh of 137,000 triangles that swells, and whose triangles are cut anew in some steps, seen from the other side at the end.",
    attacks = "A mesh with moving vertices, with other faces of the same number, with fewer faces, with other colours, and with a side that turns into view.",
    steps = 7,
    state = function (k, m)
        n = many(262, sqrt(m))
        points, triangles = ball(n; bump = (a, b) -> 0.25sin(5a + min(k, 6)) * sin(b)^2 * sin(4b))
        k in (2, 3) && (triangles = triangles[randperm(rng(19), length(triangles))])
        k == 4 && (triangles = triangles[1:end÷3])
        k == 5 && (triangles = triangles[end÷50:end])
        return (; points, triangles, values = [Float32(p[k >= 6 ? 1 : 3]) for p in points], eye = k == 7 ? (-3, -2, 1) : (3, 2, 1))
    end,
    draw = function (s; split = false)
        fig = Figure(size = (450, 400))
        ax = scene3d(fig[1, 1])
        p = mesh!(ax, s.points, s.triangles; color = s.values, colorrange = (-1, 1), colormap = :RdBu)
        look!(ax.scene, s.eye)
        return (; fig, ax, p)
    end,
    change! = function (h, s)
        h.p.arg1[] == s.points && h.p.color[] == s.values || Makie.update!(h.p; arg1 = s.points, arg2 = s.triangles, color = s.values)
        look!(h.ax.scene, s.eye)
    end)

stress!("blinking_layers";
    looks = "A map with 60,000 points and layers that the user turns on and off with check boxes.",
    attacks = "A plot that covers everything appears and disappears, the points themselves hide and return, and their data changes while they are hidden.",
    judges = (:fresh, :split), steps = 7,
    state = function (k, m)
        r, n = rng(k >= 5 ? 21 : 20), many(60_000, m)
        return (; points = [Point2f(randn(r), randn(r)) for _ in 1:n], colors = random_colors(r, n),
            cover = k in (1, 3, 6), shown = !(k in (4, 5)), alpha = k == 3 ? 0.5 : 1.0)
    end,
    draw = function (s; split = false)
        fig = Figure(size = (500, 400))
        ax = Axis(fig[1, 1]; limits = (-3, 3, -3, 3))
        plots = scatter_parts!(ax, s.points; split, color = s.colors, markersize = 12, visible = s.shown)
        cover = poly!(ax, Rect2f(-2.5, -2.5, 4, 4); color = (:navy, s.alpha), visible = s.cover)
        lines!(ax, -3 .. 3, sin; color = :yellow, linewidth = 5)
        return (; fig, plots, cover)
    end,
    change! = function (h, s)
        Makie.update!(only(h.plots); arg1 = s.points, color = s.colors, visible = s.shown)
        Makie.update!(h.cover; color = (:navy, s.alpha), visible = s.cover)
    end)

# The sets that are shown at each step, from the one drawn first to the one drawn last.
const SHOWN_RUNS = [[1, 2, 3], [2, 3], [3], [3, 4], [3, 4, 5], [4, 5], [4, 5, 6, 7], [7]]

stress!("density_cloud";
    looks = "A 2D cloud of 60,000 faint points between a solid line and a solid marker, whose density shows as a darker colour.",
    attacks = "Transparent markers in a flat plot (transparency = true), which opaque plots before and after them hide or not, and a switch to opaque.",
    judges = (:fresh, :split), steps = 4,
    state = function (k, m)
        r, n = rng(26 + k ÷ 2), many(60_000, m)
        return (; points = [Point2f(randn(r), randn(r)) for _ in 1:n], alpha = k == 3 ? 1.0 : 0.05, transparency = k != 3, level = k == 1 ? -3 : 3)
    end,
    draw = function (s; split = false)
        fig = Figure(size = (500, 400))
        ax = Axis(fig[1, 1]; limits = (-3, 3, -3, 3))
        lines!(ax, -3 .. 3, sin; color = :green, linewidth = 14)
        plots = scatter_parts!(ax, s.points; split, color = (:blue, s.alpha), markersize = 14, transparency = s.transparency)
        front = scatter!(ax, Point2f(0.5, 0.5); color = :orange, markersize = 90)
        translate!(front, 0, 0, s.level)
        return (; fig, plots, front)
    end,
    change! = function (h, s)
        Makie.update!(only(h.plots); arg1 = s.points, color = (:blue, s.alpha), transparency = s.transparency)
        translate!(h.front, 0, 0, s.level)
    end)

stress!("see_through_globe";
    looks = "A globe of 137,000 triangles drawn flat in a 2D plot, so that its far side lies over its near side, with a shutter that moves away.",
    attacks = "One mesh in a flat plot whose triangles share corners and overlap, so that only their order says which is on top.",
    steps = 3,
    state = function (k, m)
        points, triangles = ball(many(262, sqrt(m)))
        longitude = [atan(p[2], p[1]) for p in points]
        return (; points = [Point2f(p[1], p[3] + 0.4p[2]) for p in points], triangles, longitude, shutter = (0.0, 0.0, 0.35, 5.0)[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (450, 400))
        ax = Axis(fig[1, 1]; limits = (-1.2, 1.2, -1.2, 1.2))
        mesh!(ax, s.points, s.triangles; color = s.longitude, colormap = :hsv, shading = false)
        shutter = poly!(ax, [Point2f(-1.5, -1.5), Point2f(1.5, -1.5), Point2f(1.5, 0.9), Point2f(-1.5, -0.4)]; color = :black)
        translate!(shutter, s.shutter, 0, 1)
        return (; fig, shutter)
    end,
    change! = (h, s) -> translate!(h.shutter, s.shutter, 0, 1))

stress!("new_panels";
    looks = "A dashboard in which the user opens a second and a third plot while 60,000 points stream into the first, and closes them again.",
    attacks = "Axes, a legend and a colour bar added to and deleted from a figure on the screen.",
    judges = (:fresh, :cairo), steps = 5,
    state = (k, m) -> (r = rng(30 + k); (; points = [Point2f(randn(r), randn(r)) for _ in 1:many(60_000, m)], colors = random_colors(r, many(60_000, m)), panels = (1, 2, 3, 3, 2, 1)[k+1])),
    draw = function (s; split = false)
        fig = Figure(size = (800, 350))
        ax = Axis(fig[1, 1]; limits = (-3, 3, -3, 3))
        p = scatter!(ax, s.points; color = s.colors, markersize = 9)
        return (; fig, p, panels = Any[open_panel!(fig, i) for i in 2:s.panels])
    end,
    change! = function (h, s)
        while length(h.panels) + 1 > s.panels
            foreach(delete!, pop!(h.panels))
            Makie.trim!(h.fig.layout)
        end
        while length(h.panels) + 1 < s.panels
            push!(h.panels, open_panel!(h.fig, length(h.panels) + 2))
        end
        Makie.update!(h.p; arg1 = s.points, color = s.colors)
    end)
function open_panel!(fig, i)
    ax = Axis(fig[1, i]; title = "Panel $i", limits = (0, 10, 0, 10))
    if i == 2
        scatterlines!(ax, 1:9, 1:9; color = :red, markersize = 20, label = "trend")
        return (ax, axislegend(ax; position = :lt))
    end
    p = heatmap!(ax, 0:10, 0:10, [x * y for x in 1:10, y in 1:10])
    return (ax, Colorbar(fig[1, i+1], p))
end

stress!("runs_come_and_go";
    looks = "A comparison of simulation runs: old runs are deleted from the plot and new ones are added on top.",
    attacks = "Plots deleted and added between other changes: a new plot has to be on top, also after many were deleted.",
    judges = (:fresh, :cairo), steps = 7,
    state = (k, m) -> (; runs = SHOWN_RUNS[k+1], shift = 0.1k),
    draw = function (s; split = false)
        fig = Figure(size = (600, 400))
        ax = Axis(fig[1, 1]; limits = (0, 10, -2, 3))
        side = Axis(fig[1, 2]; limits = (0, 1, 0, 1), width = 80)
        scatter!(side, rand(rng(1), 20), rand(rng(2), 20))
        shift = Observable(s.shift)
        plots = Dict(i => draw_run!(ax, i, shift) for i in s.runs)
        return (; fig, ax, shift, plots)
    end,
    change! = function (h, s)
        for i in setdiff(sort(collect(keys(h.plots))), s.runs)
            foreach(p -> delete!(h.ax, p), pop!(h.plots, i))
        end
        for i in setdiff(s.runs, keys(h.plots))
            h.plots[i] = draw_run!(h.ax, i, h.shift)
        end
        h.shift[] = s.shift
    end)
function draw_run!(ax, i, shift)
    color = Makie.wong_colors()[i]
    curve = @lift([Point2f(x, sin(x + i / 3) + $shift) for x in 0:0.05:10])
    return [lines!(ax, curve; color, linewidth = 30), scatter!(ax, @lift($curve[1:20:end]); color, markersize = 40, strokewidth = 2)]
end

stress!("orbiting_cells";
    looks = "A simulation of 52,000 dividing cells in 3D, with the camera in orbit and the number of cells changing.",
    attacks = "A mesh scatter plot whose positions, colours, count and camera change together, near the threshold of 50,000.",
    ## The nearest and farthest depth depend on the steps before, as in water_waves.
    judges = (:fresh, :split), loose = 20, steps = 6,
    state = function (k, m)
        n = many((52_000, 52_000, 49_999, 50_000, 52_000, 52_000, 300)[k+1], m)
        r = rng(22)
        points = [Point3f(randn(r), randn(r), randn(r)) * (0.4f0 + 0.1f0 * sin(k)) for _ in 1:n]
        return (; points, values = Float32[p[1] + 0.2k for p in points], eye = around(5k; distance = 3))
    end,
    draw = function (s; split = false)
        fig = Figure(size = (450, 400))
        ax = scene3d(fig[1, 1])
        plots = meshscatter_parts!(ax, s.points; split, marker = Rect3f(Point3f(-0.5), Vec3f(1)), markersize = 0.08, color = s.values, colorrange = (-1, 2))
        look!(ax.scene, s.eye)
        return (; fig, ax, plots)
    end,
    change! = (h, s) -> (Makie.update!(only(h.plots); arg1 = s.points, color = s.values); look!(h.ax.scene, s.eye)))

stress!("two_sensors";
    looks = "Positions and values that arrive from two sensors, one a moment after the other, in packets of different length.",
    attacks = "Two Observables of different length. Between the two updates, the number of colours and points differs, and the plot is drawn.",
    steps = 7, unjudged = [1, 3, 5],
    state = function (k, m)
        limit = many(50_000, m)
        counts = (limit + 10, 200, limit - 5, limit + 500)
        r = rng(23)
        points = [Point2f(rand(r), rand(r)) for _ in 1:limit+500]
        values = rand(r, Float32, limit + 500)
        ## In odd steps, only the positions have arrived. In step 5, the values are first.
        a, b = counts[(k+1)÷2+1 > 4 ? 4 : (k+1)÷2+1], counts[k÷2+1]
        k == 5 && ((a, b) = (b, a))
        return (; points = points[1:a], values = values[1:b])
    end,
    draw = function (s; split = false)
        fig = Figure(size = (500, 400))
        ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
        points, values = Observable(s.points), Observable(s.values)
        scatter!(ax, points; color = values, colorrange = (0, 1), markersize = 12)
        return (; fig, points, values)
    end,
    change! = function (h, s)
        length(h.points[]) == length(s.points) || (h.points[] = s.points)
        length(h.values[]) == length(s.values) || (h.values[] = s.values)
    end)

stress!("restyled_track";
    looks = "A GPS track of 120,000 points that grows, while the user changes the style of the line.",
    attacks = "Changes of width, dashes, colour and gaps of a long line, which decide whether it is thinned out.",
    ## At step 3, WgpuMakie adds up the colour of the many half-transparent segments in a pixel, and CairoMakie draws the whole line at once.
    judges = (:fresh, :cairo), cairo_steps = [0, 1, 2, 4, 5, 6, 7], steps = 7,
    state = function (k, m)
        n = many((100_000, 120_000, 120_000, 120_000, 120_000, 120_000, 40, 120_000)[k+1], m)
        r = rng(24)
        points = cumsum([Point2f(1, 0.03randn(r) + sin(i / 9000)) for i in 1:120_000*max(m, 1)])[1:n]
        points = [Point2f(p[1] / 1.2f4, p[2] / 300) for p in points]
        k == 5 && (points[n÷2:n÷2+3000] .= Ref(Point2f(NaN)))
        style = k in (2, 3, 6) ? :dash : :dot
        return (; points, linestyle = style, linewidth = k == 1 ? 8 : 3, color = k == 3 ? RGBAf(1, 0, 0, 0.5) : k == 4 ? RGBAf(0, 0.5, 0, 1) : RGBAf(0, 0, 1, 1))
    end,
    draw = function (s; split = false)
        fig = Figure(size = (700, 400))
        ax = Axis(fig[1, 1]; limits = (0, 10, -40, 60))
        p = lines!(ax, s.points; linewidth = s.linewidth, color = s.color)
        ## Makie can't change a solid line into a dashed one, so the dashes have a line of their own.
        dashed = lines!(ax, below(s.points); linestyle = s.linestyle, linewidth = s.linewidth, color = :black)
        return (; fig, p, dashed)
    end,
    change! = function (h, s)
        Makie.update!(h.p; arg1 = s.points, linewidth = s.linewidth, color = s.color)
        Makie.update!(h.dashed; arg1 = below(s.points), linestyle = s.linestyle, linewidth = s.linewidth)
    end)
below(points) = [Point2f(p[1], p[2] - 15) for p in points[1:min(100, end):end]]

stress!("live_labels";
    looks = "A departure board: names, times and signs that change, get longer and vanish, next to a legend and an annotated curve.",
    attacks = "Text whose length and letters change, with letters never drawn before, empty strings, and rotations.",
    judges = (:fresh, :cairo), steps = 4,
    state = (k, m) -> (; labels = [["Oslo", "Rome", "Bern"], ["Zürich → Wien", "", "Q"], ["Łódź ∑∫√", "Москва 12:45", "Αθήνα"], ["", "", ""], ["Oslo", "Rome", "Bern"]][k+1],
        size = 20 + 4k, turn = 0.2k, title = "Step $k: ΔT = $(k)K"),
    draw = function (s; split = false)
        fig = Figure(size = (600, 400))
        labels = Observable(s.labels)
        ax = Axis(fig[1, 1]; limits = (0, 4, 0, 4), title = s.title)
        lines!(ax, 0 .. 4, x -> 1 + sin(x); label = "delay")
        p = text!(ax, [Point2f(0.5, 1), Point2f(1, 2), Point2f(1.5, 3)]; text = labels, fontsize = s.size, rotation = s.turn, color = [:red, :green, :blue])
        Legend(fig[1, 2], ax)
        return (; fig, ax, labels, p)
    end,
    change! = (h, s) -> (h.labels[] = s.labels; Makie.update!(h.p; fontsize = s.size, rotation = s.turn); h.ax.title = s.title))

stress!("resized_window";
    looks = "A window with 60,000 points in 2D and 3D that the user makes larger and smaller while data arrives.",
    attacks = "What the renderer keeps from the last frame, after the size of the picture has changed.",
    judges = (:fresh, :split), steps = 4,
    state = function (k, m)
        r, n = rng(25 + k ÷ 2), many(60_000, m)
        return (; flat = [Point2f(randn(r), randn(r)) for _ in 1:n], deep = [Point3f(randn(r), randn(r), randn(r)) for _ in 1:n],
            colors = random_colors(rng(1), n), size = ((600, 300), (605, 300), (400, 420), (900, 500), (600, 300))[k+1])
    end,
    draw = function (s; split = false)
        fig = Figure(size = s.size)
        a = scatter_parts!(Axis(fig[1, 1]; limits = (-3, 3, -3, 3)), s.flat; split, color = s.colors, markersize = 12)
        b = scatter_parts!(Axis3(fig[1, 2]; limits = (-3, 3, -3, 3, -3, 3)), s.deep; split, color = s.colors, markersize = 12)
        return (; fig, a, b)
    end,
    change! = function (h, s)
        only(h.a)[1] = s.flat
        only(h.b)[1] = s.deep
        resize!(h.fig, s.size...)
    end)

stress!("linked_clocks";
    looks = "A machine log with clock times near 1.7e9 s. New data arrives and two linked plots follow it.",
    attacks = "Data, limits and Makie's rescaling of large numbers that change in the same step.",
    ## As in extreme_numbers, the last digit of a position can differ.
    judges = (:fresh, :cairo), loose = 20, steps = 5,
    state = function (k, m)
        start = 1.7e9 + (0, 1, 2, 1000, 1000.5, 0)[k+1]
        t = start .+ range(0, 1; length = many(2_000, m))
        return (; points = [Point2d(x, sin(20 * (x - 1.7e9))) for x in t], x = (start, start + 1))
    end,
    draw = function (s; split = false)
        fig = Figure(size = (700, 450))
        points = Observable(s.points)
        a, b = Axis(fig[1, 1]; limits = (s.x, (-1.5, 1.5))), Axis(fig[2, 1]; limits = (s.x, (-1.5, 1.5)))
        linkxaxes!(a, b)
        lines!(a, points; linewidth = 3)
        scatter!(b, points; markersize = 6)
        band!(b, @lift(first.($points)), @lift(last.($points) .- 0.2), @lift(last.($points) .+ 0.2); color = (:red, 0.3))
        return (; fig, a, points)
    end,
    change! = (h, s) -> (h.points[] = s.points; xlims!(h.a, s.x)))
