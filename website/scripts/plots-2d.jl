# Six plots in two dimensions, in four themes. In the dark theme there is also a figure with all values at rest, from which the plots grow. The page stays dark, so
# only the axes take the background of the theme, and all text outside of them is light.
# julia --project=website/scripts website/scripts/plots-2d.jl
include("page.jl")
using Random
const CHANCE = Xoshiro(8)
groups = [((-1.1, 0.4), (0.5, 0.35), 0.5), ((0.9, 1.0), (0.45, 0.5), -0.4), ((0.5, -1.1), (0.7, 0.35), 0.3)]
clouds = [[(a = randn(CHANCE); Point2f(x + w * a, y + h * (r * a + sqrt(1 - r^2) * randn(CHANCE)))) for _ in 1:150] for ((x, y), (w, h), r) in groups]
heights = [3.1 4.4 5.2; 2.2 3.9 6.1; 1.4 2.9 4.6; 2.7 3.3 3.9]
sets = [randn(CHANCE, 300) .* s .+ m .+ (k == 3 ? 1.6 .* (rand(CHANCE, 300) .> 0.6) : 0) for (k, (m, s)) in enumerate(((0.2, 0.5), (1.1, 0.8), (0.1, 0.45), (1.7, 0.55)))]
x, y = range(-3, 3; length = 90), range(-2, 2; length = 70)
peaks(x, y) = 3 * (1 - x)^2 * exp(-x^2 - (y + 1)^2) - 10 * (x / 5 - x^3 - y^5) * exp(-x^2 - y^2) - exp(-(x + 1)^2 - y^2) / 3
angles = range(0, 2pi; length = 361)
lobes = [abs(cos(3a))^1.6 * (0.55 + 0.45cos(a)) for a in angles]
waves = [0.32 + 0.12 * cos(8a) for a in angles]
flow(p) = Point2f(p[2], (1 - p[1]^2) * p[2] * 0.9 - p[1])

# The dark theme is that of the page, with colors for the plots.
const COLORS = [colorant"#8ea4ff", colorant"#ff9b6a", colorant"#7fd6b0"]
# Bars and violins take their colors from a palette of their own.
colors(list) = (; color = list, patchcolor = list)
outside = (; xticklabelcolor = INK, yticklabelcolor = INK, xlabelcolor = INK, ylabelcolor = INK, xtickcolor = DIM, ytickcolor = DIM)
over(first, rest...) = foldl((theme, one) -> merge(one, theme), rest; init = first) # later themes win
base = Theme(; backgroundcolor = GROUND, textcolor = INK)
themes = (;
    dark = over(PAGE, Theme(; linecolor = INK, palette = colors(COLORS), Axis = (; backgroundcolor = GROUND, xticklabelcolor = INK, yticklabelcolor = INK), Legend = (; framevisible = false, backgroundcolor = :transparent))),
    light = over(theme_light(), base, Theme(; palette = colors(Makie.wong_colors()), Axis = (; outside..., backgroundcolor = :white), Legend = (; labelcolor = :gray30, backgroundcolor = :transparent),
        PolarAxis = (; backgroundcolor = :white, rgridcolor = (:black, 0.1), thetagridcolor = (:black, 0.1), spinevisible = false))),
    ggplot2 = over(theme_ggplot2(), base, Theme(; palette = colors([colorant"#F8766D", colorant"#00BA38", colorant"#619CFF"]), Axis = (; outside...), Legend = (; labelcolor = :gray20, backgroundcolor = :transparent),
        PolarAxis = (; backgroundcolor = :gray92, rgridcolor = :white, thetagridcolor = :white, spinevisible = false))),
    latex = over(theme_latexfonts(), Theme(; backgroundcolor = GROUND, textcolor = INK, linecolor = INK, palette = colors([colorant"#ededf0", colorant"#e8b04a", colorant"#5fb3d9"]),
        Axis = (; outside..., backgroundcolor = :transparent, (Symbol(k, :spinecolor) => INK for k in (:left, :right, :top, :bottom))..., xtickcolor = INK, ytickcolor = INK, xminortickcolor = INK, yminortickcolor = INK,
            xgridvisible = false, ygridvisible = false, xminorticksvisible = true, yminorticksvisible = true, xtickalign = 1, ytickalign = 1, xminortickalign = 1, yminortickalign = 1, xticksmirrored = true, yticksmirrored = true),
        Legend = (; framevisible = false, backgroundcolor = :transparent), PolarAxis = (; backgroundcolor = :transparent, rgridcolor = colorant"#3a3a44", thetagridcolor = colorant"#3a3a44", spinecolor = INK))))
themes.dark.PolarAxis = Attributes(; backgroundcolor = :transparent, rgridcolor = colorant"#2a2a33", thetagridcolor = colorant"#2a2a33", spinecolor = DIM)

# `t` is 0 at rest and 1 with the values.
function regular(size, fontsize, columns, t; ground, colormap, flowmap)
    figure = Figure(; size, fontsize, figure_padding = columns == 3 ? (60, 60, 30, 30) : (10, 14, 12, 12))
    at(k) = figure[(k - 1) ÷ columns + 1, (k - 1) % columns + 1]
    a = Axis(at(1); xlabel = "Component 1", ylabel = "Component 2", limits = (-3, 3, -2.6, 3))
    for (k, cloud) in enumerate(clouds)
        scatter!(a, [Point2f(0, 0) + t * p for p in cloud]; markersize = columns == 3 ? 7 : 4, alpha = 0.75, label = "ABC"[k:k])
    end
    axislegend(a; position = :lt, orientation = :horizontal, padding = (4, 4, 4, 4))
    b = Axis(at(2); xlabel = "Sample", ylabel = "Yield (%)", limits = (0.4, 4.6, 0, 7), xticks = (1:4, ["1", "2", "3", "4"]))
    for k in 1:3
        barplot!(b, 1:4, max.(t .* heights[:, k], 1e-3); dodge = fill(k, 4), n_dodge = 3, gap = 0.25)
    end
    c = Axis(at(3); xlabel = "Group", ylabel = "Delay (ns)", limits = (0.4, 4.6, -2, 4), xgridvisible = false, xticks = 1:4)
    for (k, set) in enumerate(sets)
        middle = sum(set) / length(set)
        violin!(c, fill(k, length(set)), middle .+ max(t, 0.02) .* (set .- middle); color = (Cycled((k - 1) % 3 + 1)), width = 0.8, show_median = true, mediancolor = ground)
    end
    d = Axis(at(4); xlabel = "x", ylabel = "y")
    contourf!(d, x, y, [t * peaks(u, v) for u in x, v in y]; levels = range(-7, 8.5; length = 16), colormap)
    e = Axis(at(5); xlabel = "Position", ylabel = "Velocity", limits = (-3, 3, -3, 3))
    streamplot!(e, flow, -3 .. 3, -3 .. 3; colormap = flowmap, gridsize = (22, 22), arrow_size = columns == 3 ? 7 : 4, linewidth = 1.2, density = 0.8)
    f = PolarAxis(at(6); rlimits = (0, 1), rticklabelsvisible = false, clip = false)
    ## A polar axis draws no background of its own when its lines may cross its edge.
    ground == GROUND || translate!(band!(f, angles, zeros(361), ones(361); color = ground), 0, 0, -200)
    lines!(f, angles, t .* lobes; linewidth = 2); lines!(f, angles, t .* waves; linewidth = 2)
    colgap!(figure.layout, columns == 3 ? 46 : 14); rowgap!(figure.layout, columns == 3 ? 34 : 12)
    return figure
end
grounds = (; dark = GROUND, light = colorant"white", ggplot2 = colorant"gray92", latex = GROUND)
flows = (; dark = :cool, light = :plasma, ggplot2 = :viridis, latex = :cool)
maps = (; dark = :magma, light = :viridis, ggplot2 = :cividis, latex = :lipari)
for (name, size, fontsize, columns) in (("desktop", (1440, 860), 14, 3), ("phone", (390, 640), 8.5, 2)), (kind, look, t) in (("before-they-grow", :dark, 0.0), (("$k-theme", k, 1.0) for k in keys(themes))...)
    ## The letters of LaTeX's font are smaller.
    figure = with_theme(() -> regular(size, look === :latex ? 1.15fontsize : fontsize, columns, t; ground = grounds[look], colormap = maps[look], flowmap = flows[look]), themes[look])
    save_page("2d-plots/$kind-$name", figure)
end
