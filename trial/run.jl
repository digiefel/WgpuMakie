using WgpuMakie, Makie, Colors, GeometryBasics
using WgpuMakie: Description, describe!, Desktop
include("../test/core.jl"); const DEVICE = Desktop.device(); include("../test/open_viewer.jl")
fig = Figure(size = (120, 100); figure_padding = 0); scene = Scene(fig.scene; camera = campixel!)
points = [Point2f(0, 50), Point2f(30, 50), Point2f(100, 50)]
s = Scene(size = (120, 100), camera = campixel!); lines!(s, points; color = :black, linewidth = 4, linestyle = Linestyle([0, 2.5, 5]))
f = Figure(size = (300, 200)); ax = Axis(f[1, 1]); t = range(0, 12; length = 2000)
lines!(ax, [Point2f(x, sin(x) + 0.3sin(1000x)) for x in t]; color = :blue, linestyle = :dash, linewidth = 4)
row(p) = join(p[x, y][1] < 80 ? '#' : p[x, y][1] < 200 ? '+' : '.' for y in 50, x in 1:100)
g = Figure(size = (120, 100)); a = LScene(g[1, 1]; show_axis = false, scenekw = (camera = campixel!,)); 
try
    q = Figure(size = (120, 100)); sc = Scene(q.scene; viewport = Observable(Rect2i(0, 0, 120, 100)), camera = campixel!)
    lines!(sc, points; color = :black, linewidth = 4, linestyle = Linestyle([0, 2.5, 5]))
    p = draw!(OpenViewer(q, typemax(Int)), q)
    for y in 48:53; println("RESULT ", ARGS[1], " ", join(p[x, y][1] < 80 ? '#' : p[x, y][1] < 200 ? '+' : '.' for x in 1:110)); end
catch e; println("RESULT error ", first(sprint(showerror, e), 300)); end
small, large = copy(draw!(OpenViewer(f, typemax(Int)), f)), copy(draw!(OpenViewer(f, 1000), f))
println("RESULT ", ARGS[1], " far off ", count(((x, y),) -> maximum(abs.(Int.(x) .- Int.(y))) > 70, zip(small, large)), " blue ", count(c -> c[1] < 100 && c[3] > 200, small), " ", count(c -> c[1] < 100 && c[3] > 200, large))
