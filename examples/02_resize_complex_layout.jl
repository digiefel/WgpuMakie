# Resize a figure with a very complex layout: 50 axes in nested grids, with colorbars, legends and shared limits.
#
# Drag an edge or a corner of the window. Makie lays out the whole figure again for each new size, and WgpuMakie sends only what changed
# to the graphics card.
using WgpuMakie, Random

rng = Xoshiro(1)
names = ["length", "width", "depth", "mass", "age", "speed"]
colors = [:dodgerblue, :darkorange, :seagreen]
# Three groups of 300 animals with six measurements each. The measurements of an animal depend on each other.
mixing = randn(rng, 6, 6)
groups = [mixing * randn(rng, 6, 300) .+ 25 .+ 4 .* randn(rng, 6) for _ in 1:3]

fig = Figure(size = (1500, 900), fontsize = 11)
Label(fig[0, 1:2], "Six measurements of 900 animals"; fontsize = 20, font = :bold)

# Left: each measurement against each other one. All axes of a column share their x limits, and those of a row their y limits.
pairs = GridLayout(fig[1, 1])
axes = [Axis(pairs[i, j]; xlabel = names[j], ylabel = i == j ? "count" : names[i], xticks = WilkinsonTicks(3), yticks = WilkinsonTicks(3)) for i in 1:6, j in 1:6]
for i in 1:6, j in 1:6, (group, color) in zip(groups, colors)
    if i == j
        hist!(axes[i, i], group[i, :]; bins = 20, color = (color, 0.5))
    elseif i > j
        scatter!(axes[i, j], group[j, :], group[i, :]; color = (color, 0.6), markersize = 4)
    else
        contour!(axes[i, j], Makie.KernelDensity.kde((group[j, :], group[i, :])); color, levels = 4, linewidth = 1)
    end
end
for k in 1:6
    linkxaxes!(axes[:, k]...)
    linkyaxes!(axes[k, setdiff(1:6, k)]...)
    k < 6 && foreach(ax -> hidexdecorations!(ax; grid = false), axes[k, :])
    k > 1 && foreach(i -> i == k || hideydecorations!(axes[i, k]; grid = false), 1:6)
end
colgap!(pairs, 6)
rowgap!(pairs, 6)

# Right: a map with the distribution along each side, six sensors over time, and two views of the groups.
right = GridLayout(fig[1, 2])
joint = GridLayout(right[1, 1])
top, center, side = Axis(joint[1, 1]), Axis(joint[2, 1]; xlabel = names[1], ylabel = names[2]), Axis(joint[2, 2])
all_animals = reduce(hcat, groups)
density = hexbin!(center, all_animals[1, :], all_animals[2, :]; bins = 30, colormap = :viridis)
hist!(top, all_animals[1, :]; bins = 40, color = :gray60)
hist!(side, all_animals[2, :]; bins = 40, color = :gray60, direction = :x)
linkxaxes!(top, center)
linkyaxes!(side, center)
hidedecorations!(top)
hidedecorations!(side)
Colorbar(joint[2, 3], density; label = "animals")
colsize!(joint, 2, Relative(0.15))
rowsize!(joint, 1, Relative(0.2))

recordings = GridLayout(right[1, 2])
traces = [Axis(recordings[k, 1]; ylabel = "$k", yticks = WilkinsonTicks(2)) for k in 1:6]
for (k, ax) in enumerate(traces), color in colors
    lines!(ax, 0:0.05:50, cumsum(randn(rng, 1001)); color, linewidth = 1)
    k < 6 && hidexdecorations!(ax; grid = false)
end
linkxaxes!(traces...)
traces[end].xlabel = "time (h)"
traces[1].title = "sensors"
rowgap!(recordings, 4)

space = Axis3(right[2, 1]; xlabel = names[1], ylabel = names[2], zlabel = names[3])
direction = PolarAxis(right[2, 2]; title = "direction", rticklabelsvisible = false)
for (k, (group, color)) in enumerate(zip(groups, colors))
    scatter!(space, group[1, :], group[2, :], group[3, :]; color, markersize = 5)
    angles = range(0, 2π; length = 200)
    lines!(direction, angles, 2 .+ sin.((k + 1) .* angles .+ k); color, linewidth = 2)
end

correlations = GridLayout(right[3, 1:2])
for (k, group) in enumerate(groups)
    ax = Axis(correlations[1, k]; title = "group $k", aspect = DataAspect(), xticks = (1:6, names), yticks = (1:6, names), xticklabelrotation = π / 4)
    values = [sum((group[i, :] .- sum(group[i, :]) / 300) .* (group[j, :] .- sum(group[j, :]) / 300)) for i in 1:6, j in 1:6]
    scale = [sqrt(values[i, i] * values[j, j]) for i in 1:6, j in 1:6]
    heatmap!(ax, values ./ scale; colormap = :balance, colorrange = (-1, 1))
    k > 1 && hideydecorations!(ax)
end
Colorbar(correlations[1, 4]; colormap = :balance, colorrange = (-1, 1), label = "correlation")

Legend(fig[2, 1:2], [MarkerElement(; marker = :circle, color) for color in colors], ["group $k" for k in 1:3]; orientation = :horizontal)
colsize!(fig.layout, 1, Relative(0.5))

screen = display(fig; title = "Resize this window")

isinteractive() || wait(screen)
