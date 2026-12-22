# The Style tab: the theme, the legend and the colorbar of a Grafico plot.

struct StyleTab <: Tab end
title(::StyleTab) = "Style"
icon(::StyleTab) = STYLE_ICON

"Four themes, each with a small picture. `chosen` is the theme of the plot."
struct ThemeTiles
    themes::Vector{Union{Nothing, String}}
    chosen::Union{Nothing, String}
end
same_blocks(a::ThemeTiles, b::ThemeTiles) = a.themes == b.themes
subject(line::ThemeTiles) = line.themes

const THEMES = Union{Nothing, String}[nothing, "default", "dark", "black", "light", "minimal", "ggplot2", "latexfonts"]
## The colors of the background, the grid and the line in the picture of a theme.
theme_colors(theme) =
    theme == "dark" ? (rgb(38, 42, 50), rgb(72, 78, 92), rgb(90, 175, 240)) :
    theme == "black" ? (rgb(12, 13, 16), rgb(48, 52, 62), rgb(245, 170, 50)) :
    theme == "ggplot2" ? (rgb(229, 229, 233), rgb(255, 255, 255), rgb(240, 118, 108)) :
    theme == "minimal" ? (rgb(255, 255, 255), rgb(236, 236, 236), rgb(75, 135, 200)) :
    theme == "latexfonts" ? (rgb(252, 250, 245), rgb(226, 222, 214), rgb(45, 95, 165)) :
    (rgb(250, 251, 253), rgb(224, 228, 234), rgb(40, 118, 210))

const SIDES = Segments(["L" => ":left", "R" => ":right", "T" => ":top", "B" => ":bottom"])
const LEGEND_SETTINGS = [
    ("show", "Show", Toggle(), "true"),
    ("position", "Position", Segments([SIDES.options; "In" => ":inside"]), ":right"),
    ("orientation", "Orient", Segments(["Auto" => "auto", "V" => ":vertical", "H" => ":horizontal"]), "auto"),
    ("title", "Title", TextField(), "\"\""),
    ("framevisible", "Frame", Toggle(), "true"),
    ("framecolor", "Frame Color", Swatch(), ":black"),
    ("backgroundcolor", "Fill", Swatch(), ":white"),
    ("nbanks", "Columns", Drag(1, 6, 1, 0.05), "1"),
    ("labelsize", "Text Size", Drag(8, 28, 0.5), "14"),
    ("merge", "Merge", Toggle(), "false"),
]
const COLORBAR_SETTINGS = [
    ("show", "Show", Toggle(), "true"),
    ("position", "Position", SIDES, ":right"),
    ("label", "Label", TextField(), "\"\""),
    ("size", "Width", Drag(6, 36, 0.5), "12"),
]

# A line for each of `settings`, with the code of the plot's entry for it, or else the default.
function setting_lines(panel, setting, settings, entries)
    codes = Dict(key => entry["expr"] for (key, entry) in entries)
    return [property_line(panel, Titled(setting(key), text), control, get(codes, key, default); removable = haskey(codes, key))
        for (key, text, control, default) in settings]
end

function cards(panel, ::StyleTab)
    (; state) = panel
    theme = something(state["theme"], Dict{String, Any}("base" => nothing, "settings" => []))
    dark = theme["base"] in ("dark", "black")
    base = Any[heading(panel, :theme, "Theme", INDIGO)]
    if base[1].open
        append!(base, [ThemeTiles(collect(themes), theme["base"]) for themes in Iterators.partition(THEMES, 4)])
        append!(base, setting_lines(panel, key -> ThemeSetting(theme["base"], key), [
            ("fontsize", "Font Size", Drag(6, 36, 0.5), "14"),
            ("backgroundcolor", "Background", Swatch(), theme["base"] == "dark" ? ":gray10" : dark ? ":black" : ":white"),
            ("textcolor", "Text Color", Swatch(), dark ? ":white" : ":black"),
        ], theme["settings"]))
    end
    legend = Any[heading(panel, :legend, "Legend", TEAL)]
    legend[1].open && append!(legend, setting_lines(panel, LegendSetting, LEGEND_SETTINGS, state["legend"]))
    colorbar = Any[heading(panel, :colorbar, "Colorbar", AMBER; open = false)]
    colorbar[1].open && append!(colorbar, setting_lines(panel, ColorbarSetting, COLORBAR_SETTINGS, state["colorbar"]))
    return [CardLines(:theme, base), CardLines(:legend, legend), CardLines(:colorbar, colorbar)]
end

# The picture of a theme: a line with its highest point in the middle, over a grid.
function theme_drawing(theme)
    background, grid, line = theme_colors(theme)
    parts = [
        [Point2f[(-26, -7), (26, -7), (26, 7), (-26, 7)]] => background,
        strokes((-24, 0), (24, 0); width = 0.8) => grid,
        strokes((0, -6), (0, 6); width = 0.8) => grid,
        strokes((-20, -4), (0, 3), (20, -2); width = 1.6) => line,
        circle(0, 3, 2) => line,
    ]
    return reduce(vcat, first.(parts)), reduce(vcat, [fill(color, length(drawing)) for (drawing, color) in parts])
end

function draw!(place::LinePlace, line::ThemeTiles)
    inner = inside(place, 1:4, 4; gap = 5)
    border(theme, line) = theme == line.chosen ? INDIGO : BORDER_COLOR
    tiles = map(enumerate(line.themes)) do (i, theme)
        drawing, drawingcolor = theme_drawing(theme)
        cell = quiet_grid(2, 1)
        inner.grid[1, i] = cell
        tile = Plate(place.panel.area.scene; color = LAYER_COLOR, strokecolor = border(theme, line), strokecolor_hover = MUTED_TEXT)
        picture = Plate(place.panel.area.scene; drawing, drawingcolor, height = 18)
        label = Plate(place.panel.area.scene; label = theme === nothing ? "none" : theme, labelcolor = MUTED_TEXT, fontsize = 10, height = 15)
        cell[1:2, 1], cell[1, 1], cell[2, 1] = tile, picture, label
        rowgap!(cell, 1)
        append!(place.row.blocks, (tile, picture, label))
        on_click(() -> theme == place.row.line.chosen || send!(place.panel, command("set_theme"; base = theme, key = nothing, expr = nothing)), tile)
        theme => tile
    end
    return line -> foreach(((theme, tile),) -> set!(tile.strokecolor, border(theme, line)), tiles)
end
