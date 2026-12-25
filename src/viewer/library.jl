# # The core for programs without Julia
#
# `gen/core/build.jl` compiles these functions to a library for programs in other languages, and to WebAssembly for web pages. The
# library also has the host for the desktop, whose functions are in `library.jl` there. A page has a host of its own, in JavaScript.
# Both share the memory of the core with the program that uses it, so that no command is copied:
#
#     program                                      core
#        │ viewer_open() ──────────────────────────▶ │     make a core, and return its address
#        │ viewer_allow(core, 1000000000) ─────────▶ │     buffers can have as many bytes on this graphics card
#        │ viewer_room(core, 5000) ────────────────▶ │     return an address with room for a message of 5000 bytes
#        │ write the message there                   │
#        │ viewer_read(core, 5000, 1) ─────────────▶ │     read it, and return the address of commands
#        │ run them, which fills buffers with arrays │
#        │ viewer_draw(core, 0, 1, 1, 0, 800, 600, 2)▶│     return the address of the commands for a picture
#        │ run them                                  │
#        │ viewer_close(core) ─────────────────────▶ │     give the memory back
#
# A program can have many cores, for example one for each figure of a web page. If a message is not a figure description, the core
# ends the program, or the page's core.

"Make a core for one figure, or for several between which it moves. Returns the address by which the other functions know it."
viewer_open() = address(open_core(EVERY_CARD_ALLOWS))
"The graphics card allows `largest_buffer` bytes in a buffer. Without this call, the core uses the 128 MB that every card allows."
viewer_allow(core::Address, largest_buffer::UInt32) = (At{Core}(core).largest_buffer = Int(largest_buffer); nothing)

"Give the memory of the core back."
viewer_close(core::Address) = close_core!(At{Core}(core))

"Returns the address of a place with room for a message of `bytes` bytes. The next call of this function takes the place back."
viewer_room(core::Address, bytes::UInt32) = place_of(set_length!(At{Core}(core).message, bytes % Int), 1)

"""
Read the message of `bytes` bytes that the program wrote to the address from `viewer_room`. It is about the figure `state`, a number
from 1 on. Returns the address of two numbers of 64 bits: the address of the commands that fill buffers from the arrays of the
message, and the number of their 32-bit words. The commands stay there until the next call with this core.
"""
function viewer_read(core::Address, bytes::UInt32, state::UInt32)
    message = At{Core}(core).message
    bytes % Int <= length(message) || fault()
    return address(read!(At{Core}(core), place_of(message, 1), bytes % Int, state % Int).items)
end

"The host has compiled a shader, so the next picture draws again what had to wait for it."
viewer_ready(core::Address) = shader_ready!(At{Core}(core))

"""
Write the commands for a picture of `width` x `height` pixels, with `px` pixels for a unit of the figure. It shows a moment between
two states: `first` at 0, and `second` at 1. Their animations go on to the time `now`: see `viewer_draw_now`. Returns the same as `viewer_read`.
"""
function viewer_draw(core::Address, now::Float64, first::UInt32, second::UInt32, moment::Float32, width::UInt32, height::UInt32, px::Float32)
    list = draw_between!(At{Core}(core), now, first % Int, second % Int, moment, width % Int, height % Int, px)
    return address(list.items)
end

"""
Write the commands for the picture at the time `now`, in seconds from any start. After a message `play`, that is a moment of the transition. An
animation goes on to this time, so let the time stand still while `viewer_ready` has yet to come for a shader. `viewer_plays` tells whether the next
picture is another one. Returns the same as `viewer_read`.
"""
function viewer_draw_now(core::Address, now::Float64, width::UInt32, height::UInt32, px::Float32)
    return address(draw_now!(At{Core}(core), now, width % Int, height % Int, px).items)
end
"Returns 1 while a transition plays, 2 if the figure otherwise moves because of an animation, and else 0."
viewer_plays(core::Address) = is_playing(At{Core}(core)) ? UInt32(1) : is_animated(At{Core}(core)) ? UInt32(2) : UInt32(0)
"Change a parameter of an animation: see `set_parameter!`."
viewer_set(core::Address, animation::UInt32, place::UInt32, value::Float32) = set_parameter!(At{Core}(core), animation % Int, place % Int, value)

"""
Write the commands for a picture whose pixels are the numbers of the plots and of their pieces, within a rectangle of the picture:
see `draw_numbers!`. Returns the same as `viewer_read`.
"""
function viewer_draw_numbers(core::Address, state::UInt32, width::UInt32, height::UInt32, px::Float32, x::UInt32, y::UInt32, columns::UInt32, rows::UInt32)
    area = (x % Int, y % Int, columns % Int, rows % Int)
    return address(draw_numbers!(At{Core}(core), width % Int, height % Int, px, area, state % Int).items)
end

"""
Write the commands that find the box around the part of a plot between two values of x, in the units of its positions: see `find_limits!`. `plot` is its number
in the figure `state`. The host then reads `LIMITS_WORDS` words from the buffer `LIMITS_FOUND`. Returns the same as `viewer_read`.
"""
function viewer_limits(core::Address, state::UInt32, plot::UInt32, left::Float32, right::Float32, width::UInt32, height::UInt32, px::Float32)
    return address(find_limits!(At{Core}(core), state % Int, plot % Int, left, right, width % Int, height % Int, px).items)
end

# The functions with the types of their arguments, for the compiler.
const LIBRARY = [
    (viewer_open, ()), (viewer_allow, (Address, UInt32)), (viewer_close, (Address,)), (viewer_room, (Address, UInt32)), (viewer_read, (Address, UInt32, UInt32)),
    (viewer_ready, (Address,)), (viewer_draw, (Address, Float64, UInt32, UInt32, Float32, UInt32, UInt32, Float32)),
    (viewer_draw_now, (Address, Float64, UInt32, UInt32, Float32)), (viewer_plays, (Address,)), (viewer_set, (Address, UInt32, UInt32, Float32)),
    (viewer_draw_numbers, (Address, UInt32, UInt32, UInt32, Float32, UInt32, UInt32, UInt32, UInt32)),
    (viewer_limits, (Address, UInt32, UInt32, Float32, Float32, UInt32, UInt32, Float32)),
]
