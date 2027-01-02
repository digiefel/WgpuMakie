# The README figure: 10,000,000 points with single-sample spikes, and two zooms whose y axes
# auto-scale to the visible data with WgpuMakie.data_limits while the x limits change.

using WgpuMakie

n = 10_000_000
xs = collect(Float32, range(0.0f0, 100.0f0; length = n))
# The fast components become visible as the view narrows; the finest view still
# contains thousands of samples rather than a straight segment of a slow wave.
ys = @. 0.45f0 * sin(2.1f0 * xs) + 0.35f0 * sin(0.8f0 * xs) +
         0.18f0 * sin(80.0f0 * xs) + 0.07f0 * sin(1500.0f0 * xs)

# Four sharp single-sample spikes that stride subsampling would miss.
ys[1_250_000] = 8.5f0
ys[3_750_000] = -8.5f0
ys[6_250_000] = 8.5f0
ys[8_750_000] = -8.5f0

fig = Figure(size = (1440, 480), figure_padding = (24, 24, 24, 24))

Label(fig[0, 1:3], "GPU line simplification preserves single-sample spikes · data_limits auto-scales y in view";
    fontsize = 19, halign = :left, padding = (0, 0, 10, 0))

ax_full = Axis(fig[1, 1]; title = "10,000,000 points (0 – 100 s)", xlabel = "Time (s)", ylabel = "Signal")
ax_mid = Axis(fig[1, 2]; title = "125× zoom (~80,000 points)", xlabel = "Time (s)")
ax_fine = Axis(fig[1, 3]; title = "2,500× zoom (~4,000 points)", xlabel = "Time (s)")
colgap!(fig.layout, 28)

plot = lines!(ax_full, xs, ys; color = :royalblue, linewidth = 1.3)
lines!(ax_mid, xs, ys; color = :royalblue, linewidth = 1.3)
lines!(ax_fine, xs, ys; color = :darkorange, linewidth = 2)

# Auto-scale y to the data within the visible x range.
function autoscale_y(ax)
    on(ax.finallimits) do lims
        left, right = lims.origin[1], lims.origin[1] + lims.widths[1]
        box = WgpuMakie.data_limits(plot, left..right)
        low, high = minimum(box)[2], maximum(box)[2]
        if isfinite(low) && isfinite(high) && high > low
            pad = 0.06 * (high - low)
            ylims!(ax, low - pad, high + pad)
        end
    end
end
autoscale_y(ax_mid)
autoscale_y(ax_fine)

xlims!(ax_mid, 41.6, 42.4)
xlims!(ax_fine, 41.70, 41.74)

# Mark the actual data range in each zoom so the boxes follow the signal.
function zoom_box(left, right)
    indices = searchsortedfirst(xs, Float32(left)):searchsortedlast(xs, Float32(right))
    low, high = extrema(@view ys[indices])
    pad = 0.08f0 * (high - low)
    Rect2f(left, low - pad, right - left, high - low + 2pad)
end
poly!(ax_full, zoom_box(41.6, 42.4);
    color = (:darkorange, 0.10), strokecolor = :darkorange, strokewidth = 1.5, inspectable = false)
poly!(ax_mid, zoom_box(41.70, 41.74);
    color = (:darkorange, 0.10), strokecolor = :darkorange, strokewidth = 1.5, inspectable = false)

screen = display(fig; title = "WgpuMakie — 10M points + data_limits")
isinteractive() || wait(screen)
