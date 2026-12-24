# The two figures of `measure.mjs`, from random numbers: a scatter plot, and the same one with a histogram for each axis.
using WgpuMakie, WgpuMakie.Makie, Random
using WgpuMakie: Description, describe!
WgpuMakie.activate!(viewer = :julia)
Random.seed!(1)
x, y = randn(Float32, 108_000), randn(Float32, 108_000)
colors = [RGBAf(clamp(0.5 + a / 4, 0, 1), 0.7, clamp(0.5 - a / 4, 0, 1), 0.5) for a in x]
function plot(with_histograms)
    figure = Figure(size = (1280, 720), backgroundcolor = :black)
    main = Axis(figure[with_histograms ? 2 : 1, 1]; backgroundcolor = :transparent)
    scatter!(main, x, y; color = colors, markersize = 1.6, marker = :rect)
    if with_histograms
        hist!(Axis(figure[1, 1]; backgroundcolor = :transparent), x; bins = 60)
        hist!(Axis(figure[2, 2]; backgroundcolor = :transparent), y; bins = 60, direction = :x)
        rowsize!(figure.layout, 1, Relative(0.22)); colsize!(figure.layout, 2, Relative(0.22))
    end
    return figure
end
for (k, with_histograms) in enumerate((false, true))
    description = Description(; transitions = true)
    messages = collect(describe!(description, plot(with_histograms)))
    write("figure-$k.bin", WgpuMakie.with_arrays(messages, description.new_arrays))
end
