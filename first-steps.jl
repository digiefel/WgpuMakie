# Say what Julia does between the first change after a rest and the picture, on macOS: julia --project=. first-steps.jl
using WgpuMakie, WgpuMakie.Makie
const STEPS = WgpuMakie.Desktop.STEPS
WgpuMakie.activate!(viewer = :julia)
sizehint!(STEPS, 100_000)
fig = Figure(size = (400, 300)); scatterlines!(Axis(fig[1, 1]), 1:10, sin.(1:10))
screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
WgpuMakie.Desktop.place!(screen.window, 20, 60)
sleep(10)
for i in 1:2
    empty!(STEPS)
    rested, start = screen.window.rests, time_ns()
    fig.scene.backgroundcolor[] = RGBAf(i / 8, 1, 1, 1)
    while screen.description.changed && time_ns() - start < 2_000_000_000 sleep(0.0005) end
    stop = time_ns()
    ms(time) = round((Int(time) - Int(start)) / 1e6; digits = 2)
    println("== change ", i, ", rested ", rested, ", described after ", ms(stop), " ms. Each step in ms from the change:")
    foreach(((name, from, to),) -> println("  ", rpad(name, 24), lpad(ms(from), 10), " to ", lpad(ms(to), 8)), sort(STEPS; by = step -> step[2]))
    sleep(2)
end
close(screen)
