# Time a simulation that shows each of its steps in a window: julia --project=<environment with WgpuMakie> simulation.jl
#
# On macOS, the simulation and the windows share Julia's main thread. The thread of the library draws beside it, so showing the steps should
# cost the simulation little. The window opens for about 15 seconds.
using WgpuMakie, WgpuMakie.Makie, Statistics
WgpuMakie.activate!(viewer = :julia)
# Heat in a ring of 20,000 points: each step spreads it a little further.
function spread!(heat, times)
    for _ in 1:times
        last = heat[end]
        for i in eachindex(heat)
            right = heat[i == lastindex(heat) ? 1 : i + 1]
            heat[i], last = heat[i] + 0.2 * (last - 2heat[i] + right), heat[i]
        end
    end
    return heat
end
values = randn(20_000)
heat = Observable(values)
const LOOKS = Float64[]
fig, ax, plot = lines(heat; linewidth = 3, figure = (; size = (900, 700)))
on(_ -> push!(LOOKS, time()), events(fig).tick)
screen = display(fig)
sleep(2)
simulate(steps, shows) = @elapsed for _ in 1:steps
    spread!(values, 1000)
    shows && (heat[] = values)
    sleep(0.001)
end
simulate(10, true)
for turn in 1:3
    hidden = simulate(120, false)
    empty!(LOOKS)
    shown = simulate(120, true)
    waits = 1000 .* diff(LOOKS)
    println("120 steps: ", round(hidden; digits = 2), " s without showing them, ", round(shown; digits = 2), " s with; ", length(LOOKS),
        " looks of the window, between two of them ", round(median(waits); digits = 1), " ms, at most ", round(maximum(waits); digits = 1), " ms")
end
# The same while the simulation makes garbage that Julia has to collect.
keep = Vector{Any}(undef, 2_000_000)
empty!(LOOKS)
made = 0
start = time()
while time() - start < 4
    for _ in 1:20_000
        global made += 1
        keep[mod1(made, end)] = rand(4)
    end
    heat[] = values
    sleep(0.001)
end
waits = 1000 .* diff(LOOKS)
println("with much garbage: ", length(LOOKS), " looks, between two of them ", round(median(waits); digits = 1), " ms, at most ", round(maximum(waits); digits = 1), " ms")
close(screen)
