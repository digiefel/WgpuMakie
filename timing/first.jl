# The first use of a viewer in a new Julia session, in seconds: load WgpuMakie, draw the first figure into a picture, then a second kind of
# figure, a 3D one, and open a window. Run it once for each viewer:
#     julia --project=<project> first.jl rust|julia
const T0 = time_ns()
using WgpuMakie
const LOADED = time_ns()
viewer = Symbol(ARGS[1])
WgpuMakie.activate!(; viewer)
seconds(a, b) = round((b - a) / 1e9; digits = 2)
function timed(f)
    start = time_ns(); compile = Base.cumulative_compile_time_ns()[1]
    f()
    return (seconds(start, time_ns()), round((Base.cumulative_compile_time_ns()[1] - compile) / 1e9; digits = 2))
end
Base.cumulative_compile_timing(true)
folder = mktempdir()
flat() = (fig = Figure(); ax = Axis(fig[1, 1]; title = "First"); lines!(ax, 1:10, rand(10)); scatter!(ax, 1:10, rand(10)); fig)
const fig = Ref{Any}()
making = timed(() -> fig[] = flat())
picture = timed(() -> save(joinpath(folder, "a.png"), fig[]))
again = timed(() -> save(joinpath(folder, "b.png"), flat()))
deep = timed(() -> save(joinpath(folder, "c.png"), surface(1:20, 1:20, rand(20, 20))))
window = try
    timed(() -> (screen = display(flat()); Makie.colorbuffer(screen); close(screen)))
catch e
    sprint(showerror, e)[1:min(end, 100)]
end
println(join(["RESULT", viewer, "using", seconds(T0, LOADED), "make", making, "picture", picture, "second", again, "3D", deep, "window", window], " "))
