# # The core for programs without Julia
#
# `gen/core/build.jl` compiles these functions to a library for programs in other languages, and to WebAssembly for browsers. The
# library also has the host for the desktop, whose functions are in `library.jl` there. In a browser, the host is written in JavaScript.
# Both share the memory of the core with the program that uses it, so that no command is copied:
#
#     program                                      core
#        │ viewer_open(1000000000, 1, 1, parts) ───▶ │     make a core with these parts for the first figure, for a graphics card that allows so many bytes in a buffer and can mix values, and return its address
#        │ viewer_reserve_memory(core, 5000) ──────▶ │     reserve 5000 bytes of the core's memory for a message, and return their address
#        │ write the message there                   │
#        │ viewer_read(core, 5000, 1) ─────────────▶ │     read it as figure 1, and return an answer
#        │ run its commands, which fill buffers      │
#        │ viewer_draw(core, 0, 1, 1, 0, 800, 600) ▶ │     return an answer with the commands for a frame of figure 1
#        │ run them                                  │
#        │ viewer_close(core) ─────────────────────▶ │     give the memory back
#
# An *answer* is three numbers of 64 bits in the memory of the core: the address of the commands, the number of their 32-bit words, and what comes next:
#
#     0    the next frame is the same, unless a message changes the figure
#     1    a transition plays, so the next frame is another one
#     2    an animation runs, so the next frame is another one
#
# The answer and its commands stay there until the next call with this core.
#
# A program can have many cores, for example one for each canvas of a web page. If a message is not a figure description, the core
# ends the program, or in a browser only itself.

function answer!(core::At{Core}, commands::List{UInt32}, next::Int = 0)
    store!(address(core.answer), Answer(place_of(commands, 1), length(commands), next))
    return address(core.answer)
end

"""
Make a core for one figure, or for several between which it moves. The graphics card allows `largest_buffer` bytes in a buffer, and `mixes_values`
tells whether it has the feature `float32-filterable` of WebGPU, and `is_first` whether the host has no other figure yet: see `open_core`. `parts` are the parts of the code that the core has, each as a bit: see `parts.jl`. Returns the address by which the other functions know the core.
"""
viewer_open(largest_buffer::UInt32, mixes_values::UInt32, is_first::UInt32, parts::UInt32) = address(open_core(largest_buffer % Int, mixes_values != 0, is_first != 0, parts))

"Give the memory of the core back."
viewer_close(core::Address) = close_core!(At{Core}(core))

"""
Reserve `bytes` bytes of the core's memory, and return their address. A program writes a message there, and then calls `viewer_read`. The next call of this
function reserves the same memory again.
"""
viewer_reserve_memory(core::Address, bytes::UInt32) = place_of(set_length!(At{Core}(core).message, bytes % Int), 1)

"""
Read the message of `bytes` bytes that the program wrote to the address from `viewer_reserve_memory`. It is about the figure `state`, a number
from 1 on. Returns an answer, whose commands fill buffers from the arrays of the message.
"""
function viewer_read(core::Address, bytes::UInt32, state::UInt32)
    message = At{Core}(core).message
    bytes % Int <= length(message) || fault()
    return answer!(At{Core}(core), read!(At{Core}(core), place_of(message, 1), bytes % Int, state % Int))
end

"""
How many bytes a point in the array `number` of the figure `state` has, if the core needs the points: see `choose_copies!` in `large.jl`. Otherwise 0. If it does, call
`viewer_read_points` for the whole array, at most `POINTS_AT_ONCE` points at a time.
"""
viewer_wants_points(core::Address, state::UInt32, number::UInt32) = wants_points(At{Core}(core), state % Int, number % Int) % UInt32
"Read `count` points that the program wrote to the address from `viewer_reserve_memory`. They follow the first `from` points of the array."
viewer_read_points(core::Address, state::UInt32, number::UInt32, from::UInt32, count::UInt32) =
    read_points!(At{Core}(core), state % Int, number % Int, place_of(At{Core}(core).message, 1), from % Int, count % Int)

"""
Find an array whose points the core needs and only the graphics card has: see `find_unread!` in `large.jl`. Returns an answer without commands. The upper 32 bits of its third
number are the number of the figure, and the lower ones that of the array, or all are 0. The second number is how many of the points the core has already.
"""
function viewer_find_unread(core::Address)
    core = At{Core}(core)
    state, number, from = find_unread!(core)
    store!(address(core.answer), Answer(Address(0), from, state << 32 | number))
    return address(core.answer)
end
"Read the next `count` points of that array, which the program wrote to the address from `viewer_reserve_memory`."
viewer_read_unread(core::Address, state::UInt32, number::UInt32, count::UInt32) =
    read_unread!(At{Core}(core), state % Int, number % Int, place_of(At{Core}(core).message, 1), count % Int)

"The host has compiled a shader, so the next frame draws again what had to wait for it."
viewer_ready(core::Address) = shader_ready!(At{Core}(core))

"""
Draw a saved figure: write the commands for a frame of `width` x `height` pixels. It shows a moment between the figures `first` at 0 and `second` at 1,
as large as the frame allows, in its middle. For one figure alone, both are the same. Animations go on to the time `now`, in seconds
from any start, so let the time stand still while `viewer_ready` has yet to come for a shader. Returns an answer.
"""
function viewer_draw(core::Address, now::Float64, first::UInt32, second::UInt32, moment::Float32, width::UInt32, height::UInt32)
    core, first, second = At{Core}(core), first % Int, second % Int
    list = draw_saved!(core, now, first, second, moment, width % Int, height % Int)
    moves = (moment < 1 && is_animated(core.states[first])) || (moment > 0 && is_animated(core.states[second]))
    return answer!(core, list, moves ? 2 : 0)
end

"""
Draw a figure that Makie keeps up to date: write the commands for its frame at the time `now`. `px` is the number of pixels for a unit of the figure. After
a message `play`, the frame is a moment of the transition. For the time, the same holds as in `viewer_draw`. Returns an answer.
"""
function viewer_draw_now(core::Address, now::Float64, width::UInt32, height::UInt32, px::Float32)
    core = At{Core}(core)
    list = draw_now!(core, now, width % Int, height % Int, px)
    return answer!(core, list, is_playing(core) ? 1 : is_animated(core) ? 2 : 0)
end

"Write the commands that give back memory between two frames, and more of it if nobody can see the figure: see `drop_frame!`. Returns an answer."
viewer_drop_frame(core::Address, out_of_sight::UInt32) = answer!(At{Core}(core), drop_frame!(At{Core}(core), out_of_sight != 0))

"""
Write the commands for a picture whose pixels are the numbers of the plots and of their pieces, within a rectangle of the picture that `viewer_draw` makes
of the figure `state`: see `draw_numbers!`. Returns an answer.
"""
function viewer_draw_numbers(core::Address, state::UInt32, width::UInt32, height::UInt32, x::UInt32, y::UInt32, columns::UInt32, rows::UInt32)
    core, state = At{Core}(core), state % Int
    px, corner = middle(core.states[state].size, width % Int, height % Int)
    return answer!(core, draw_numbers!(core, width % Int, height % Int, px, (x % Int, y % Int, columns % Int, rows % Int), state, corner))
end

"""
Write the commands that find the box around the part of a plot between two values of x, in the units of its positions: see `find_limits!`. `plot` is its number
in the figure `state`. The host then reads `LIMITS_WORDS` words from the buffer `LIMITS_FOUND`. The size is that of
the last frame of `viewer_draw`. Returns an answer.
"""
function viewer_limits(core::Address, state::UInt32, plot::UInt32, left::Float32, right::Float32, width::UInt32, height::UInt32)
    core, state = At{Core}(core), state % Int
    px, corner = middle(core.states[state].size, width % Int, height % Int)
    return answer!(core, find_limits!(core, state, plot % Int, left, right, width % Int, height % Int, px, corner))
end

"""
Before the figure `state` is read, let its array `number` use the buffer of the array `other` of the figure `from`, which has the same values. Returns 1 if it
does, and the message of the figure then needs no values for this array. Returns 0 if the other figure has changed the array.
"""
viewer_share(core::Address, state::UInt32, number::UInt32, from::UInt32, other::UInt32) =
    UInt32(share_array!(At{Core}(core), state % Int, number % Int, from % Int, other % Int))

"""
Find where the graphics card has the array `number` of the figure `state`. If the array was given back because nobody saw the figure, write the commands that compute it
again. Returns an answer. The lower 32 bits of its third number are the number of the buffer, and the upper ones how many bytes the array has.
"""
function viewer_array(core::Address, state::UInt32, number::UInt32)
    core = At{Core}(core)
    figure, list = core.states[state % Int], open_list!(core)
    if figure.arrays[number % Int].buffer == 0 && has_part(core, ANIMATION_PART)
        start_animations!(core, figure)
        finish!(list)
    end
    core.finished = true
    array = figure.arrays[number % Int]
    return answer!(core, list, array.bytes << 32 | array.buffer % Int)
end

"""
The number of the scene that the user can move at a place of the last frame of `viewer_draw_now`, or 0. The place is in pixels from the upper left corner.
"""
viewer_movable(core::Address, x::Float64, y::Float64) = movable_scene(At{Core}(core), x, y) % UInt32
"Move what the scene `number` shows by `x` pixels to the right and `y` pixels down, before Makie does. `step` is the number of this step: see `move.jl`."
viewer_shift(core::Address, step::UInt32, number::UInt32, x::Float64, y::Float64) = shift_scene!(At{Core}(core), step % Int, number % Int, x, y)
"How long the contents of the scene `number` move on after a finger lifts, in seconds, or 0 if they are no contents that scroll."
viewer_coast_time(core::Address, number::UInt32) = coast_time(At{Core}(core), number % Int)
"Show `x_step` times the width and `y_step` times the height of the scene `number`, before Makie does. The point at (`x`, `y`) stays where it is."
viewer_zoom(core::Address, step::UInt32, number::UInt32, x_step::Float64, y_step::Float64, x::Float64, y::Float64) =
    zoom_scene!(At{Core}(core), step % Int, number % Int, x_step, y_step, x, y)

"The parts of the code that the figure `state` needs, each as a bit: see `find_parts!`."
viewer_parts(core::Address, state::UInt32) = find_parts!(At{Core}(core), state % Int)

# The functions with the types of their arguments, for the compiler. These are for every figure:
const SAVED_LIBRARY = [
    (viewer_open, (UInt32, UInt32, UInt32, UInt32)), (viewer_close, (Address,)), (viewer_reserve_memory, (Address, UInt32)), (viewer_read, (Address, UInt32, UInt32)), (viewer_ready, (Address,)), (viewer_wants_points, (Address, UInt32, UInt32)), (viewer_read_points, (Address, UInt32, UInt32, UInt32, UInt32)), (viewer_find_unread, (Address,)), (viewer_read_unread, (Address, UInt32, UInt32, UInt32)), (viewer_drop_frame, (Address, UInt32)),
    (viewer_draw, (Address, Float64, UInt32, UInt32, Float32, UInt32, UInt32)), (viewer_array, (Address, UInt32, UInt32)),
    (viewer_share, (Address, UInt32, UInt32, UInt32, UInt32)), (viewer_limits, (Address, UInt32, UInt32, Float32, Float32, UInt32, UInt32)),
]
# These are only for a figure that a running Julia keeps up to date:
const LIVE_LIBRARY = [
    (viewer_draw_now, (Address, Float64, UInt32, UInt32, Float32)),
    (viewer_movable, (Address, Float64, Float64)), (viewer_shift, (Address, UInt32, UInt32, Float64, Float64)),
    (viewer_coast_time, (Address, UInt32)),
    (viewer_zoom, (Address, UInt32, UInt32, Float64, Float64, Float64, Float64)),
]
# A browser never asks for the numbers of the pieces or for the parts of a figure, so its cores lack these functions.
const LIBRARY = [SAVED_LIBRARY; LIVE_LIBRARY; (viewer_parts, (Address, UInt32)); (viewer_draw_numbers, (Address, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32))]
