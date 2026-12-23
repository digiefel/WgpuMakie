# How many pictures a window shows while a figure turns into another one: julia --project=. play.jl
# One window opens for about 40 seconds. Each transition takes 3 seconds, so a screen with 120 frames per second can show 360 pictures.
using WgpuMakie, WgpuMakie.Makie
WgpuMakie.activate!(viewer = :julia)
const COUNT = parse(Int, get(ARGS, 1, "20000"))
fig = Figure(size = (900, 600))
ax = Axis(fig[1, 1]; title = "Before", limits = (0, 1, 0, 1))
plot = scatter!(ax, rand(Point2f, COUNT); markersize = 6, color = :steelblue)
screen = display(WgpuMakie.Screen(; viewer = :julia), fig)
WgpuMakie.Desktop.place!(screen.window, 60, 60)
pictures() = (WgpuMakie.Desktop.look_up!(screen.window); screen.window.pictures)
const SECONDS = 3.0
function garbage(stop, pause)
    kept, longest, last = Any[], 0.0, time()
    while time() < stop
        length(kept) > 1_000_000 ? empty!(kept) : push!(kept, rand(10))
        length(kept) % 1000 == 0 && pause()
        now = time()
        longest, last = max(longest, now - last), now
    end
    return longest
end
limits(i) = isodd(i) ? (0.0, 0.4, 0.0, 0.4) : (0.0, 1.0, 0.0, 1.0)
function measure(name, i, during; steps = false)
    collected, start = Base.gc_num().total_time, pictures()
    stop = time() + SECONDS
    if !steps
        WgpuMakie.play!(fig; duration = SECONDS) do
            limits!(ax, limits(i)...)
            ax.title = "Number $i"
        end
        ## Julia needs a moment to describe the figure.
        sleep(0.05)
        stop = time() + SECONDS - 0.05
    end
    longest = during(stop)
    count = pictures() - start
    println(rpad(name, 60), lpad(count, 5), " pictures in 3 s, ", round(Int, (Base.gc_num().total_time - collected) / 1e6), " ms of garbage collection",
        longest isa Real ? ", the longest pause of Julia $(round(Int, 1000longest)) ms" : "")
    sleep(1.5)
end
# As without `play!`: Julia changes the limits of the axis for each picture.
function step_by_step(i, pause)
    a, b = limits(i - 1), limits(i)
    return function (stop)
        start, kept = stop - SECONDS, Any[]
        while time() < stop
            share = clamp((time() - start) / SECONDS, 0, 1)
            limits!(ax, (a .+ (b .- a) .* share)...)
            pause(kept)
        end
    end
end
make_garbage(kept) = (length(kept) > 1_000_000 && empty!(kept); foreach(_ -> push!(kept, rand(10)), 1:5000); sleep(0.001))
wait_for(stop) = sleep(stop - time())
sleep(3)
measure("the library plays, a first time", 1, wait_for)
for turn in 0:1
    k = 6turn
    measure("the library plays, Julia rests", k + 2, wait_for)
    measure("the library plays, Julia makes garbage and yields", k + 3, stop -> garbage(stop, yield))
    measure("the library plays, Julia makes garbage and never yields", k + 4, stop -> garbage(stop, () -> nothing))
    measure("Julia changes the limits for each picture", k + 5, step_by_step(k + 5, _ -> sleep(0.001)); steps = true)
    measure("the same, and makes garbage between the pictures", k + 6, step_by_step(k + 6, make_garbage); steps = true)
    limits!(ax, limits(k + 7)...)
end
println("failed: ", screen.window.has_failed)
close(screen)
