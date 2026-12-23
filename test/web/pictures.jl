# Write a few figures for `check.mjs`, which draws them in a web page: the description of each figure, what changed after a
# step, and the pictures that the desktop host draws, as bytes with red, green, blue and alpha for each pixel.
#
#     julia --project=. test/web/pictures.jl <folder>
using WgpuMakie, Random
using WgpuMakie: Description, describe!, ViewerCore, Desktop

const FOLDER = mkpath(ARGS[1])
const DEVICE = Desktop.device()

function lines_and_letters()
    fig = Figure(size = (400, 300))
    ax = Axis(fig[1, 1]; title = "Dashes and letters", xlabel = "time (s)")
    x = 0:0.05:10
    y = Observable(sin.(x))
    lines!(ax, x, y; linestyle = :dash, linewidth = 3, label = "a wave")
    band!(ax, x, sin.(x) .- 0.3, sin.(x) .+ 0.3; color = (:orange, 0.4))
    scatter!(ax, x[1:10:end], cos.(x[1:10:end]); marker = :star5, markersize = 20, color = x[1:10:end], strokewidth = 1)
    axislegend(ax)
    return fig, () -> (y[] = 0.5 .* sin.(x); ylims!(ax, -1, 1))
end
function pictures_and_points()
    random = Xoshiro(1)
    fig = Figure(size = (400, 300))
    heatmap!(Axis(fig[1, 1]), rand(random, 20, 20))
    ax = Axis(fig[1, 2])
    points = Observable(rand(random, Point2f, 500))
    scatter!(ax, points; color = rand(random, 500))
    return fig, () -> (points[] = rand(random, Point2f, 500); hidespines!(ax))
end

for figure in (lines_and_letters, pictures_and_points)
    fig, change! = figure()
    description, core, size = Description(), ViewerCore.Core(), 2 .* widths(viewport(fig.scene)[])
    host = Desktop.Host(DEVICE, Desktop.Picture(DEVICE, size...))
    for step in 0:1
        step == 1 && change!()
        bytes = host.arrays[1] = copy(describe!(description, fig))
        write(joinpath(FOLDER, "$figure-$step.description"), bytes)
        ViewerCore.read!(core, bytes, 1)
        Desktop.run!(host, ViewerCore.draw!(core, size..., 2.0f0))
        write(joinpath(FOLDER, "$figure-$step.pixels"), Desktop.pixels(host.screen))
    end
end
