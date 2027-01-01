# Resize a hyper-complex Makie figure: a Grafico plot with its live plot editor.
#
# Drag the edge or corner of the window to resize it freely and watch how quickly the figure
# follows. The same script runs on WgpuMakie (default) or GLMakie, so the two can be compared.
# On WgpuMakie, open the plot editor with its button in the corner bar of the figure; on GLMakie,
# which has no such bar, the editor panel opens in its own window below.
#
#     julia --project=examples examples/03_grafico_editor_resize.jl        # WgpuMakie
#     julia --project=examples examples/03_grafico_editor_resize.jl gl     # GLMakie
#
# Open the editor with its button in the bar at the corner of the figure, to change layers, scales
# and the theme, or to copy the code.

backend = length(ARGS) >= 1 ? lowercase(ARGS[1]) : "wgpu"
if backend == "gl"
    using GLMakie
    const BACKEND = GLMakie
elseif backend == "wgpu"
    using WgpuMakie
    const BACKEND = WgpuMakie
else
    error("Unknown backend \"$backend\"; use \"wgpu\" or \"gl\".")
end
using Grafico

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
size = (1180, 660)
# Resize the window freely at any time to see how the figure follows.
screen = display(fig; size, title = "Grafico Live Editor — resize the window ($(backend))")

# WgpuMakie has the editor button in the figure's corner bar; GLMakie has no bar, so open the panel here.
backend == "gl" && display(Grafico.plot_editor(fig))

isinteractive() || wait(screen)
