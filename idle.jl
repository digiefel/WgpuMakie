# Measure a window of the Julia viewer while nothing changes, and how soon it shows a change after that: julia --project=. idle.jl
# Two windows open, one after the other, for about 25 seconds each. First comes a flat axis, then a 3D scene.
using WgpuMakie, WgpuMakie.Makie
WgpuMakie.activate!(viewer = :julia)
processor() = @ccall(clock()::Culong) / 1_000_000
flat() = (fig = Figure(size = (400, 300)); scatterlines!(Axis(fig[1, 1]), 1:10, sin.(1:10)); fig)
in_space() = (fig = Figure(size = (400, 300)); scatter!(LScene(fig[1, 1]), rand(Point3f, 10)); fig)
for (name, make) in ("flat" => flat, "3D" => in_space)
    fig = make()
    screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
    WgpuMakie.Desktop.place!(screen.window, 20, 60)
    sleep(4)
    events_seen = Ref(0)
    on(_ -> events_seen[] += 1, events(fig).mouseposition)
    for second in 1:8
        events_seen[] = 0
        used, start = processor(), time()
        sleep(1)
        println(name, ", ", second, " s: ", round(100 * (processor() - used) / (time() - start); digits = 2), " % of a core, seen ", screen.window.seen, ", rests ", screen.window.rests,
            ", moves of the pointer ", events_seen[])
    end
    waits = map(1:8) do i
        sleep(1.3)
        start = time_ns()
        fig.scene.backgroundcolor[] = RGBAf(i / 8, 1, 1, 1)
        while (screen.description.changed || !screen.window.is_drawn) && time_ns() - start < 2_000_000_000 sleep(0.0005) end
        round((time_ns() - start) / 1e6; digits = 1)
    end
    println(name, ", milliseconds from a change after a rest until the window has drawn it: ", waits)
    close(screen)
end
