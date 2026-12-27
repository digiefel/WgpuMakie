using WgpuMakie, WgpuMakie.Makie.FileIO, Random

Random.seed!(3)
set_theme!(theme_dark(); backgroundcolor = "#0b0b0e", textcolor = "#d8d8de")
grid = (; backgroundcolor = "#15151a", xgridcolor = "#2a2a33", ygridcolor = "#2a2a33")

# ## Scatter plot with densities

fig = Figure(size = (1000, 700))
ga = fig[1, 1] = GridLayout()
gb = fig[2, 1] = GridLayout()
gcd = fig[1:2, 2] = GridLayout()
gc = gcd[1, 1] = GridLayout()
gd = gcd[2, 1] = GridLayout()

axtop = Axis(ga[1, 1]; grid...)
axmain = Axis(ga[2, 1]; xlabel = "before", ylabel = "after", grid...)
axright = Axis(ga[2, 2]; grid...)
linkyaxes!(axmain, axright)
linkxaxes!(axmain, axtop)

labels = ["treatment", "placebo", "control"]
data = randn(3, 100, 2) .+ [1, 3, 5]
for (label, col) in zip(labels, eachslice(data, dims = 1))
    scatter!(axmain, col; label)
    density!(axtop, col[:, 1])
    density!(axright, col[:, 2], direction = :y)
end

# ## Limits and ticks

ylims!(axtop, low = 0)
xlims!(axright, low = 0)
axmain.xticks = 0:3:9
axtop.xticks = 0:3:9

# ## Legend

leg = Legend(ga[1, 2], axmain; framevisible = false)
hidedecorations!(axtop, grid = false)
hidedecorations!(axright, grid = false)
leg.tellheight = true

# ## Gaps and title

colgap!(ga, 10)
rowgap!(ga, 10)
Label(ga[1, 1:2, Top()], "Stimulus ratings", valign = :bottom, font = :bold, padding = (0, 0, 5, 0))

# ## Contours

xs = LinRange(0.5, 6, 50)
ys = LinRange(0.5, 6, 50)
data1 = [sin(x^1.5) * cos(y^0.5) for x in xs, y in ys] .+ 0.1 .* randn.()
data2 = [sin(x^0.8) * cos(y^1.5) for x in xs, y in ys] .+ 0.1 .* randn.()

ax1, hm = contourf(gb[1, 1], xs, ys, data1, levels = 6)
ax1.title = "Histological analysis"
contour!(ax1, xs, ys, data1, levels = 5, color = :black)
hidexdecorations!(ax1)

ax2, hm2 = contourf(gb[2, 1], xs, ys, data2, levels = 6)
contour!(ax2, xs, ys, data2, levels = 5, color = :black)

# ## Color bar

cb = Colorbar(gb[1:2, 2], hm, label = "cell group")
low, high = extrema(data1)
edges = range(low, high, length = 7)
centers = (edges[1:6] .+ edges[2:7]) .* 0.5
cb.ticks = (centers, string.(1:6))
cb.alignmode = Mixed(right = 0)
colgap!(gb, 10)
rowgap!(gb, 10)

# ## Brain

brain = load(Makie.assetpath("brain.stl"))
ax3d = Axis3(gc[1, 1], title = "Brain activation", backgroundcolor = :transparent)
m = mesh!(ax3d, brain, color = [tri[1][2] for tri in brain for i in 1:3], colormap = Reverse(:magma))
Colorbar(gc[1, 2], m, label = "BOLD level")

# ## Traces

axs = [Axis(gd[row, col]; grid...) for row in 1:3, col in 1:2]
hidedecorations!.(axs, grid = false, label = false)
for row in 1:3, col in 1:2
    xrange = col == 1 ? (0:0.1:6pi) : (0:0.1:10pi)
    eeg = [sum(sin(pi * rand() + k * x) / k for k in 1:10) for x in xrange] .+ 0.1 .* randn.()
    lines!(axs[row, col], eeg, color = (:white, 0.6))
end
axs[3, 1].xlabel = "Day 1"
axs[3, 2].xlabel = "Day 2"
Label(gd[1, :, Top()], "EEG traces", valign = :bottom, font = :bold, padding = (0, 0, 5, 0))
rowgap!(gd, 10)
colgap!(gd, 10)

# ## Labels at the side

for (i, label) in enumerate(["sleep", "awake", "test"])
    Box(gd[i, 3], color = "#2a2a33", strokevisible = false)
    Label(gd[i, 3], label, rotation = pi / 2, tellheight = false)
end
colgap!(gd, 2, 0)

# ## Widths that fit the length of the days

n_day_1 = length(0:0.1:6pi)
n_day_2 = length(0:0.1:10pi)
colsize!(gd, 1, Auto(n_day_1))
colsize!(gd, 2, Auto(n_day_2))

# ## Letters

for (label, layout) in zip(["A", "B", "C", "D"], [ga, gb, gc, gd])
    Label(layout[1, 1, TopLeft()], label, fontsize = 26, font = :bold, padding = (0, 5, 5, 0), halign = :right)
end

# ## More room for the brain

colsize!(fig.layout, 1, Auto(0.5))
rowsize!(gcd, 1, Auto(1.5))
display(fig)
