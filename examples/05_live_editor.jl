# The live editor of a Grafico plot: each edit in the panel changes the plot, and the panel shows its code.
# Open the editor with its button in the bar at the corner of the figure, to change layers, scales and the theme, or to copy the code.

using Grafico
using WgpuMakie

xs = collect(range(0.1, 10.0; length = 60))
rows = vcat(
    [(x = x, signal = sin(x) + 1.4, series = "alpha", phase = round(mod(x, 2pi); digits = 3)) for x in xs],
    [(x = x, signal = 0.7 * cos(1.5 * x) + 1.8, series = "beta", phase = round(mod(1.5 * x, 2pi); digits = 3)) for x in xs],
)

spec = @plot data(rows) * mapping(:x => "Time (s)", :signal => "Signal (V)"; color = binned(:series)) begin
    visual(Scatter; markersize = 9)
    visual(Lines; linewidth = 2)
    Scales(color = (; categories = ["alpha", "beta"]))
    Axes(x = (; scale = identity))
    Theme(Legend = (; position = :right))
    Inspector(:series; title = "Signal Trace", digits = 4)
end

fig = Figure(spec)

screen = display(fig; title = "WgpuMakie Live Editor")
isinteractive() || wait(screen)
