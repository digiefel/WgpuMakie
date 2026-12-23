# Find why the first change after a rest takes long on macOS: julia --project=. --trace-compile=stderr --trace-compile-timing first-change.jl
using WgpuMakie, WgpuMakie.Makie
WgpuMakie.activate!(viewer = :julia)
fig = Figure(size = (400, 300)); scatterlines!(Axis(fig[1, 1]), 1:10, sin.(1:10))
screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
WgpuMakie.Desktop.place!(screen.window, 20, 60)
sleep(5)
collections() = Base.gc_num().pause
for i in 1:3
    println(stderr, "== change ", i, ", rests ", screen.window.rests, ", seen ", screen.window.seen)
    before, start = collections(), time_ns()
    fig.scene.backgroundcolor[] = RGBAf(i / 8, 1, 1, 1)
    set = time_ns()
    while screen.description.changed && time_ns() - start < 2_000_000_000 sleep(0.0005) end
    described = time_ns()
    while !screen.window.is_drawn && time_ns() - start < 2_000_000_000 sleep(0.0005) end
    println(stderr, "== ms: set ", (set - start) / 1e6, ", described ", (described - start) / 1e6, ", drawn ", (time_ns() - start) / 1e6, ", garbage collections ", collections() - before)
    sleep(1.5)
end
close(screen)
