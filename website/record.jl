# Record the live figure of the page: the points of an attractor, a box around them with a square at each corner, and the floor.
#
#     figs/attractor.bin     the messages that WgpuMakie sends to its viewer to draw the figure, in a gzip file
#     figs/attractor.json    the ids of the scenes and plots, by which attractor.js changes them, and the colormaps
#
# The page computes the points and the colours itself, so here they only need to exist. Run it in a Julia project that has
# WgpuMakie, in the version of viewer.sh, because a viewer only reads the messages of its own version:
#
#     julia --project website/record.jl
using WgpuMakie
using WgpuMakie.Makie

const SIZE = (1440, 800)
figs = joinpath(@__DIR__, "figs")

figure = Figure(; size = SIZE, figure_padding = 0, backgroundcolor = :black)
scene = Scene(figure.scene; viewport = Observable(Rect2i(0, 0, SIZE...)), clear = true, backgroundcolor = :black)
cam3d!(scene)
plots = (
    floor = linesegments!(scene, fill(Point3f(0), 2); linewidth = 1, color = :gray),
    box = linesegments!(scene, fill(Point3f(0), 24); linewidth = 1, color = :gray),
    points = scatter!(scene, [Point3f(sin(i), cos(i), i / 100) for i in 1:100];
        color = Float32.(1:100), colormap = :lipari, colorrange = (0, 6), markersize = 2.6),
    corners = scatter!(scene, fill(Point3f(0), 8); marker = :rect, markersize = 8, color = :gray),
)

screen = WgpuMakie.offline_screen(figure; size = SIZE)
recording = IOBuffer()
WgpuMakie.write_frame(recording, WgpuMakie.hello_message(screen))
WgpuMakie.write_frame(recording, Dict{String,Any}("op" => "batch", "messages" => WgpuMakie.drawn_messages(screen)))
open(pipeline(`gzip -9 -n`; stdout = joinpath(figs, "attractor.bin")), "w") do gzip
    write(gzip, take!(recording))
end

id(x) = string(UInt64(objectid(x)); base = 16)
ids = ["scene" => id(scene), "root" => id(figure.scene),
    (string(name) => id(only(Makie.collect_atomic_plots(plot))) for (name, plot) in pairs(plots))...]
colors(map) = [Makie.Colors.hex(RGBf(c)) for c in Makie.to_colormap(map)[round.(Int, range(1, end; length = 32))]]
object(pairs) = "{" * join(("\"$key\":$value" for (key, value) in pairs), ",") * "}"
write(joinpath(figs, "attractor.json"), object([
    "ids" => object(key => repr(value) for (key, value) in ids),
    "colormaps" => object(map => "[" * join(repr.(colors(map)), ",") * "]" for map in (:lipari, :viridis, :managua, :hawaii)),
]))
