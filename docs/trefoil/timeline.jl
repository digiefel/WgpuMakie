# # When each part of the animation happens
#
# The animation is a list of moves. The *story* is how far it has come: 0 at the three curves, 1 more after each move.
#
#     story   0 ────────▶ 1 ────────▶ 2 ────────▶ 3 ─────────────────────▶ 4
#             curves      samples     x–z plot    line                     name
#                                                      the camera moves
#
# It plays once forward, with a pause before each move, and then rewinds to the start without pauses, so that the file repeats without a cut.
const FPS = 50

# The pause before each move and the length of the move, in seconds.
const MOVES = [(0.90, 0.90), (0.35, 1.90), (0.30, 0.80), (0.00, 10.0)]
const FORWARD = sum(sum, MOVES)
const REWIND = 3.2
const SECONDS = FORWARD + REWIND
# Which part of the rewind each move takes. The last one is longest, because the most happens in it.
const REWIND_SHARES = (0.12, 0.20, 0.08, 0.60)

# From 0 to 1, where both the speed and its change begin and end at 0.
ease(u) = (u = clamp(u, 0, 1); u^3 * (10 - 15u + 6u^2))

# The story after `seconds`.
function story(seconds)
    seconds >= FORWARD && return rewind((seconds - FORWARD) / REWIND)
    for (n, (pause, length)) in enumerate(MOVES)
        seconds -= pause
        seconds <= 0 && return n - 1.0
        ## The path of the camera has its own speed.
        seconds < length && return n - 1 + (n == 4 ? seconds / length : ease(seconds / length))
        seconds -= length
    end
    return 4.0
end
function rewind(u)
    left = 1 - glide(u)
    for (n, share) in enumerate(REWIND_SHARES)
        left <= share && return n - 1 + left / share
        left -= share
    end
    return 4.0
end
# From 0 to 1 with an even speed in the middle. It starts and stops within a quarter of the time.
function glide(u, edge = 0.25)
    u > 0.5 && return 1 - glide(1 - u, edge)
    return (u < edge ? u^2 / 2edge : u - edge / 2) / (1 - edge)
end

# The camera passes these poses at these times, as shares of its move, and keeps a smooth speed between them.
const POSES = [
    (0.000, 2.40),   # the x–z plot
    (0.190, 4.55),   # the whole knot in space
    (0.300, 6.00),   # 24 small knots
    (0.360, 7.05),
    (0.600, 10.90),  # the spiral
    (0.690, 12.60),  # the wave
    (0.840, 14.55),  # the name
    (1.000, 15.10),  # the colors have moved on
]
# A cubic curve through the poses that never goes back (Fritsch and Carlson).
function pose(share)
    times, values = first.(POSES), last.(POSES)
    steps = diff(values) ./ diff(times)
    slope(i) = i in (1, length(times)) ? 0.0 : 2steps[i - 1] * steps[i] / (steps[i - 1] + steps[i])
    i = clamp(searchsortedlast(times, share), 1, length(times) - 1)
    width = times[i + 1] - times[i]
    u = clamp((share - times[i]) / width, 0, 1)
    return (1 + 2u) * (1 - u)^2 * values[i] + u * (1 - u)^2 * width * slope(i) + u^2 * (3 - 2u) * values[i + 1] + u^2 * (u - 1) * width * slope(i + 1)
end
