# # When each part of the animation happens
#
# The animation is a list of moves. The *story* is how far it has come: 0 at the three curves, 1 more after each move.
#
#     story   0 ────────▶ 1 ────────▶ 2 ────────▶ 3 ─────────────────────▶ 4 ────────▶ 5
#             curves      samples     x–z plot    line                     name        curves
#                                                      the camera moves
#
# The last move ends where the first one begins, so the file repeats without a cut.
const FPS = 50

# The pause before each move and the length of the move, in seconds.
const MOVES = [(1.50, 0.90), (0.30, 2.00), (0.30, 0.80), (0.50, 11.9), (0.00, 2.00)]
const SECONDS = sum(sum, MOVES)

# From 0 to 1, where both the speed and its change begin and end at 0.
ease(u) = (u = clamp(u, 0, 1); u^3 * (10 - 15u + 6u^2))

# The story after `seconds`.
function story(seconds)
    for (n, (pause, length)) in enumerate(MOVES)
        seconds -= pause
        seconds <= 0 && return n - 1.0
        ## The path of the camera and the letters of the name have their own speed.
        seconds < length && return n - 1 + (n >= 4 ? seconds / length : ease(seconds / length))
        seconds -= length
    end
    return 5.0
end

# The camera passes these poses at these times, in seconds from the start of its move, and keeps a smooth speed between them.
const POSES = [
    (0.0, 2.40),    # the x–z plot
    (2.1, 4.50),    # the whole knot in space
    (2.5, 4.66),    # the first two strands leave
    (4.9, 6.25),    # 24 small knots
    (5.5, 7.20),
    (6.7, 8.95),    # the tunnel
    (8.9, 12.44),   # the last ring of the tunnel passes
    (10.1, 13.94),  # the name
    (11.9, 15.10),  # the colors have moved on
]
# A cubic curve through the poses that never goes back (Fritsch and Carlson).
function pose(share)
    seconds = share * MOVES[4][2]
    times, values = first.(POSES), last.(POSES)
    steps = diff(values) ./ diff(times)
    slope(i) = i in (1, length(times)) ? 0.0 : 2steps[i - 1] * steps[i] / (steps[i - 1] + steps[i])
    i = clamp(searchsortedlast(times, seconds), 1, length(times) - 1)
    width = times[i + 1] - times[i]
    u = clamp((seconds - times[i]) / width, 0, 1)
    return (1 + 2u) * (1 - u)^2 * values[i] + u * (1 - u)^2 * width * slope(i) + u^2 * (3 - 2u) * values[i + 1] + u^2 * (u - 1) * width * slope(i + 1)
end
