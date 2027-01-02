# The wind tunnel in a window of Julia, changed from the REPL, to find out when it flashes.
#   WIND_TUNNEL = "<WgpuMakie>/examples/11_fluid.jl"; include("live.jl"); show_tunnel()
# `change(; wind = 0.05)` changes one thing. `tour()` changes one thing at a time, by itself, and `stop()` ends that. `LOG` has the time of each change.
using Dates
include_string(Main, first(split(read(WIND_TUNNEL, String), "\nfigure, ")), WIND_TUNNEL)

const LOG = Tuple{DateTime, String}[]
const USUAL = (; marker = :rect, count = 1_000_000, markersize = 1.0, wind = 0.1, cylinder = Vec2f(512 / 5, 129), size = (1024, 512), even = false)
settings = USUAL
wind, cylinder = Observable(USUAL.wind), Observable(USUAL.cylinder)
screen = figure = plot = nothing
touring = Ref(false)

note(text) = (push!(LOG, (now(), text)); println(Dates.format(now(), "HH:MM:SS"), "  ", text))

# The function of the example, with parameters that can change, and with another marker.
program = first(split(last(split(read(WIND_TUNNEL, String), "\nfunction wind_tunnel")), "\nfigure, "))
program = "function tunnel" * replace(program, "marker = :rect" => "marker = the_marker", "markersize = 1" => "markersize = the_size",
    "cylinder = Vec2f(width / 5, height / 2 + 1)" => "cylinder", "wind = 0.1" => "wind", "return figure," => "return figure, plot,",
    ## With `even`, every frame gets the same number of steps: the animation does at most 4 rounds for a frame, and with this rate it always does 4. Each round
    ## is an eighth of the usual one, so on a screen with 120 refreshes per second the points move as fast as usual.
    "elements = (fluid, fluid, fluid, fluid, fluid, fluid, fluid, fluid, drift)," => "elements = is_even ? (fluid, drift) : (fluid, fluid, fluid, fluid, fluid, fluid, fluid, fluid, drift), rate = is_even ? 1.0e4 : 60,",
    "steps = 8.0" => "steps = is_even ? 1.0 : 8.0")
the_marker, the_size, is_even = USUAL.marker, USUAL.markersize, USUAL.even
include_string(Main, program, "tunnel")

function show_tunnel()
    global figure, plot, screen, the_marker, the_size, is_even
    the_marker, the_size, is_even = settings.marker, settings.markersize, settings.even
    # The window keeps the size that the user gave it.
    isnothing(figure) || (global settings = merge(settings, (; size = size(figure.scene))))
    figure, plot, _ = Base.invokelatest(tunnel, settings.count; size = settings.size)
    screen = isnothing(screen) ? display(figure) : display(screen, figure)
    note("new plot: $settings")
end
function change(; changes...)
    global settings = merge(settings, values(changes))
    any(name -> haskey(changes, name), (:marker, :count, :even)) && return show_tunnel()
    haskey(changes, :wind) && (wind[] = settings.wind)
    haskey(changes, :cylinder) && (cylinder[] = settings.cylinder)
    haskey(changes, :markersize) && (plot.markersize = settings.markersize)
    haskey(changes, :size) && resize!(figure.scene, settings.size...)
    note(join(("$name = $value" for (name, value) in pairs(changes)), ", "))
end

# Each step stays for `seconds`. `slide` goes from one value to another meanwhile.
pause(seconds) = (stop_at = time() + seconds; while touring[] && time() < stop_at; sleep(0.05); end)
function slide(set, from, to, seconds)
    start = time()
    while touring[] && time() < start + seconds
        set(from + (to - from) * (time() - start) / seconds)
        sleep(1 / 60)
    end
end
stop() = (touring[] = false; note("stopped"))
function tour(; seconds = 20)
    touring[] = true
    errormonitor(@async begin
        steps = [
            "as in the example" => () -> pause(seconds),
            "the window gets narrower and wider" => () -> (w(x) = resize!(figure.scene, round(Int, x), round(Int, x / 2)); slide(w, 1024, 600, seconds / 2); slide(w, 600, 1024, seconds / 2)),
            "markersize from 0.5 to 2 and back" => () -> (m(x) = (plot.markersize = x); slide(m, 0.5, 2, seconds / 2); slide(m, 2, 0.5, seconds / 2); plot.markersize = 1.0),
            "wind 0.03" => () -> (wind[] = 0.03; pause(seconds)),
            "wind 0.13" => () -> (wind[] = 0.13; pause(seconds); wind[] = 0.1),
            "the cylinder moves" => () -> (slide(t -> (cylinder[] = Vec2f(102 + 60sin(t), 129 + 50sin(1.4t))), 0, 4pi, seconds); cylinder[] = USUAL.cylinder),
            "4 million points" => () -> (change(; count = 4_000_000); pause(seconds)),
            "100,000 points" => () -> (change(; count = 100_000); pause(seconds)),
            "FastPixel(), 1 million points" => () -> (change(; count = 1_000_000, marker = FastPixel()); pause(seconds)),
            ":circle, 1 million points" => () -> (change(; marker = :circle); pause(seconds); change(; marker = :rect)),
        ]
        while touring[]
            for (name, step) in steps
                touring[] || break
                note(name)
                Base.invokelatest(step)
            end
        end
    end)
end
