# Check a window of the Julia viewer on a computer with a real screen:
#
#     julia --project=<environment with WgpuMakie> window-checks.jl measure    measures by itself, for about a minute
#     julia --project=<environment with WgpuMakie> window-checks.jl hands      writes down what the user does in the window, until it is closed
#
# Leave the pointer out of the windows while it measures. They close at the end.
using WgpuMakie, WgpuMakie.Makie, Statistics, Printf
const Desktop = WgpuMakie.Desktop

# Every event of a window, with the time when Julia took it. Apart from that, this is `events!` of `src/desktop/window.jl`.
const TAKEN = Tuple{Float64, Desktop.Event}[]
@eval Desktop function events!(window::Window)
    events = splice!(window.added, eachindex(window.added))
    window.window == C_NULL && return events
    given = Vector{GivenEvent}(undef, 64)
    while true
        count = @viewer viewer_events(window.window::Address, given::Ptr{GivenEvent}, length(given)::UInt32)::UInt32
        append!(events, (MEANINGS[event.kind](event) for event in view(given, 1:Int(count))))
        count < length(given) || continue
        append!($TAKEN, (time(), event) for event in events)
        return events
    end
end
taken(T) = [(time, event) for (time, event) in TAKEN if event isa T]

function open_figure(title; size = (600, 400))
    fig = Figure(; size)
    ax = Axis(fig[1, 1]; title, limits = (0, 11, -1.5, 1.5))
    points = Observable(Point2f.(1:10, sin.(1:10)))
    scatterlines!(ax, points; markersize = 14)
    return fig, points, display(WgpuMakie.Screen(; viewer = :julia, title, fps = true), fig)
end
# With `moves[]`, the points move at each refresh of the screen. `ticks` gets the time of each look at the figure.
function follow!(fig, points, moves)
    ticks = Float64[]
    on(events(fig).tick) do tick
        push!(ticks, time())
        moves[] && (points[] = Point2f.(1:10, sin.((1:10) .+ 3time())))
    end
    return ticks
end
# The processor time of this process in seconds.
processor() = @ccall(clock()::Culong) / 1_000_000
# `rate.times` has the times of the pictures in the last second before the last one.
function during(f, screen, ticks, seconds)
    empty!(ticks)
    used, start = processor(), time()
    f(start + seconds)
    lasted = time() - start
    drawn = count(>(time() - 1), screen.rate.times)
    gaps = 1000 .* diff(ticks)
    middle, longest = isempty(gaps) ? (NaN, NaN) : (median(gaps), maximum(gaps))
    @printf("%6.1f looks/s, %4d pictures in the last second, %5.1f ms between looks, longest %6.1f ms, processor %5.1f %% of a core\n", length(ticks) / lasted, drawn, middle, longest, 100 * (processor() - used) / lasted)
end
rest(stop) = while time() < stop sleep(0.05) end
compute(stop) = while time() < stop; sum(length(string(i)) for i in 1:20_000); yield(); end

function set_sizes(fig, screen)
    ## New sizes set by the program: from the order until Makie has the new layout and the window has drawn it.
    waits = map(1:40) do i
        wanted = (500 + 5i, 350 + 3i)
        start = time()
        Desktop.resize!(screen.window, wanted...)
        while !(size(fig.scene) == wanted && screen.window.is_drawn) && time() - start < 2 sleep(0.001) end
        1000 * (time() - start)
    end
    @printf("A new size, until the window has drawn it:  median %.1f ms, longest %.1f ms\n", median(waits), maximum(waits))
    return
end

function measure()
    fig, points, screen = open_figure("WgpuMakie check")
    moves = Ref(true)
    ticks = follow!(fig, points, moves)
    rest(time() + 3)
    say(what) = print(rpad(what, 44))
    say("The points move"); during(rest, screen, ticks, 5)
    say("The points move, and Julia computes"); during(compute, screen, ticks, 5)
    moves[] = false
    set_sizes(fig, screen)
    rest(time() + 1)
    say("Nothing changes"); during(rest, screen, ticks, 10)
    moves[] = true
    ## A larger window on top of the first one.
    Desktop.place!(screen.window, 200, 200)
    _, _, over = open_figure("WgpuMakie check, on top"; size = (900, 700))
    Desktop.place!(over.window, 100, 100)
    rest(time() + 2)
    say("The points move, covered by a window"); during(rest, screen, ticks, 5)
    println("    the first window says that the user can ", screen.window.seen ? "see it" : "not see it")
    close(over)
    rest(time() + 1)
    say("The points move, in sight again"); during(rest, screen, ticks, 3)
    moves[] = false
    return close(screen)
end

function hands()
    fig, points, screen = open_figure("Resize me, scroll, pinch, Cmd+click, then close me"; size = (700, 500))
    clicks = Any[]
    on(event -> push!(clicks, (event.action, sort!(string.(collect(events(fig).keyboardstate))))), events(fig).mousebutton; priority = 1000)
    ax = contents(fig[1, 1])[1]
    rest(time() + 2)
    set_sizes(fig, screen)
    empty!(TAKEN)
    println("While the window is open, please: drag its edge for some seconds; scroll with two fingers and let it run out; pinch; hold Cmd and click; press a key.")
    while isopen(screen) sleep(0.1) end
    pauses(events) = (gaps = 1000 .* diff(first.(events)); isempty(gaps) ? "none" : @sprintf("median %.1f ms", median(gaps)))
    sizes, scrolls, pinches = taken(Desktop.Resized), taken(Desktop.Scrolled), taken(Desktop.Pinched)
    ## Pauses longer than half a second are those between two drags.
    within = filter(<(500), 1000 .* diff(first.(sizes)))
    println("Sizes: ", length(sizes), isempty(within) ? "" : @sprintf(", every %.1f ms, longest pause %.1f ms", median(within), maximum(within)))
    println("Scrolls: ", length(scrolls), ", pause ", pauses(scrolls), ", phases ", [phase => count(((_, scroll),) -> scroll.phase == phase, scrolls) for phase in Desktop.PHASES])
    println("Pinches: ", length(pinches), ", pause ", pauses(pinches), ", together a factor of ", prod(1 + pinch.growth for (_, pinch) in pinches; init = 1.0))
    println("Keys: ", [event for (_, event) in taken(Desktop.KeyPressed)])
    println("Typed: ", [event for (_, event) in taken(Desktop.Typed)])
    println("Clicks, with the keys that were down: ", clicks)
    return println("Limits of the axis at the end: ", ax.finallimits[])
end
ARGS[1] == "hands" ? hands() : measure()
