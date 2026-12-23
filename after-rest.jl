# How soon a window shows a change after a rest, if it looks at the change at once or at the next refresh: julia --project=. after-rest.jl
using WgpuMakie, WgpuMakie.Makie
const Desktop = WgpuMakie.Desktop
WgpuMakie.activate!(viewer = :julia)
const AT_ONCE = Ref(true)
# The same as in src/desktop/refresh.jl, but with both ways.
@eval Desktop function follow_screen(window)
    clock = window.clock
    while isopen(window)
        window.seen = sees(clock, window)
        if @atomic window.rests
            rest(clock, window)
            window.rested = true
            $AT_ONCE[] || continue
            window.seen = isopen(window) && sees(clock, window)
        elseif window.seen
            wait_for_refresh(clock, window)
        else
            sleep(UNSEEN_PAUSE)
        end
        window.refreshed = window.seen
        notify(LOOK)
    end
    close(clock)
    notify(LOOK)
    return
end
ms(from, to) = round((to - from) / 1e6; digits = 1)
middle(values) = sort(values)[(end + 1) ÷ 2]
for round in 1:3, at_once in (true, false)
    AT_ONCE[] = at_once
    fig = Figure(size = (400, 300))
    scatterlines!(Axis(fig[1, 1]), 1:10, sin.(1:10))
    screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
    Desktop.place!(screen.window, 20, 60)
    sleep(3)
    described, drawn = Float64[], Float64[]
    for i in 1:13
        start = time_ns()
        fig.scene.backgroundcolor[] = RGBAf(i / 13, 1, 1, 1)
        while screen.description.changed && time_ns() - start < 1_000_000_000 sleep(0.0005) end
        push!(described, ms(start, time_ns()))
        while !Desktop.look_up!(screen.window).is_drawn && time_ns() - start < 1_000_000_000 sleep(0.0005) end
        push!(drawn, ms(start, time_ns()))
        sleep(1.2 + rand() / 10)
    end
    println(at_once ? "at once          " : "at the refresh   ", "described after ", middle(described), " ms, drawn after ", middle(drawn), " ms; all: ", drawn)
    close(screen)
end
