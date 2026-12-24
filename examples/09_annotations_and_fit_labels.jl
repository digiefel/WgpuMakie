# Plot annotations and a live fit label, which the editor changes like the rest of the plot.
# Open the editor with its button in the bar at the corner of the figure to change them.

using Grafico
using WgpuMakie

# Fit A * exp(-t / tau) to what is above the baseline. The logarithm of it is a straight line.
function decay(t, v; baseline = 0.35)
    logs = log.(v .- baseline)
    away = t .- sum(t) / length(t)
    slope = sum(away .* logs) / sum(abs2, away)
    A = exp(sum(logs) / length(logs) - slope * sum(t) / length(t))
    return (; t, v = @.(A * exp(slope * t) + baseline), A, tau = -1 / slope)
end

xs = collect(range(0.0, 10.0; length = 65))
ys = [2.4 * exp(-x / 3.2) + 0.35 + 0.06 * exp(-x / 3.2) * sin(2.5 * x) for x in xs]
df = (t = xs, v = ys)

p = @plot data(df) * mapping(:t => "Time (ms)", :v => "Voltage (V)") begin
    f = apply([:t, :v] => decay)
    visual(Scatter; color = :steelblue, markersize = 10)
    f * visual(Lines; color = :crimson, linewidth = 2.5)
    annotate(LabelBox, f; x = relative(0.70), y = relative(0.94), digits = 3, title = "Exponential Fit")
    annotate(VSpan, 1.6, 3.2; color = (:gold, 0.22), strokecolor = :goldenrod, strokewidth = 1)
    annotate(Makie.Text, 1.7, 2.74; text = "Pulse window")
    annotate(HLines, 0.35; color = :gray45, linestyle = :dash, linewidth = 1.5)
    annotate(Makie.Text, 8.4, 0.38; text = "Baseline", color = :gray45)
    annotate(Callout, 0.0, 2.75; text = "Peak t = 0", tx = 0.55, ty = 2.48, color = :navy)
    annotate(Arrows2D, 3.4, 1.48, 2.2, -0.52; color = :darkgreen)
    annotate(Makie.Text, 7.8, 0.72; text = "Steady tail", color = :gray25)
end

fig = Figure(p; size = (980, 620))

screen = display(fig; title = "WgpuMakie Annotations & Fit Label")
isinteractive() || wait(screen)
