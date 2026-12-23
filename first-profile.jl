# Say what Julia does during the first change after a rest, if it takes long: julia --project=. first-profile.jl
using WgpuMakie, WgpuMakie.Makie, Profile
WgpuMakie.activate!(viewer = :julia)
Profile.init(n = 10^7, delay = 0.002)
Profile.@profile sum(rand(10))
Profile.clear()
fig = Figure(size = (400, 300)); scatterlines!(Axis(fig[1, 1]), 1:10, sin.(1:10))
screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
WgpuMakie.Desktop.place!(screen.window, 20, 60)
sleep(5)
Base.cumulative_compile_timing(true)
for i in 1:2
    compiled, collected, start = Base.cumulative_compile_time_ns()[1], Base.gc_num().total_time, time_ns()
    Profile.start_timer()
    fig.scene.backgroundcolor[] = RGBAf(i / 8, 1, 1, 1)
    set = time_ns()
    while screen.description.changed && time_ns() - start < 2_000_000_000 sleep(0.0005) end
    described = time_ns()
    Profile.stop_timer()
    ms(from, to) = round((to - from) / 1e6; digits = 1)
    println("== change ", i, ": color set after ", ms(start, set), " ms, described after ", ms(start, described), " ms, compiled for ",
        ms(compiled, Base.cumulative_compile_time_ns()[1]), " ms, garbage collected for ", ms(collected, Base.gc_num().total_time), " ms")
    if i == 1 && described - start > 100_000_000
        Profile.print(IOContext(stdout, :displaysize => (200, 220)); C = true, format = :tree, mincount = 8, maxdepth = 45, noisefloor = 2)
    end
    Profile.clear()
    sleep(2)
end
close(screen)
