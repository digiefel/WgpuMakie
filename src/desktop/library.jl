# # The host for programs without Julia
#
# `gen/core/build.jl` compiles these functions, those of the core and wgpu to one library. `library.jl` of the core has the
# first ones that a program needs. This is the way of a picture from there to the graphics card:
#
#     program                                         library
#        │ viewer_card() ──────────────────────────────▶ │     connect to the graphics card, and return its address
#        │ viewer_window(card, source, 800, 600) ──────▶ │     return the address of a screen: a window, or a picture
#        │ viewer_host(card, screen) ──────────────────▶ │     return the address of a host
#        │                                               │
#        │ list = viewer_read(core, …)                   │     the commands that fill buffers from two arrays
#        │ viewer_run(host, screen, list, arrays, 2) ──▶ │     run them
#        │ list = viewer_draw(core, …)                   │     the commands for a picture
#        │ viewer_run(host, screen, list, 0, 0) ───────▶ │     run them, and show the picture
#
# If something does not work, `viewer_faults` says why. Only one thread at a time may use a card, and all that draws with it.

"Connect to the best graphics card. Returns its address, by which the other functions know it. If there is none, `viewer_faults` says so."
viewer_card() = address(open_card())

"""
What wgpu said about faults since the last call of `viewer_forget_faults`. Returns the address of two numbers of 64 bits: the address
of the text, and the number of its bytes, which is 0 if there was no fault.
"""
viewer_faults(card::Address) = address(At{Card}(card).faults.items)
"Forget the faults so far. While there are any, nothing is drawn."
viewer_forget_faults(card::Address) = (empty!(At{Card}(card).faults); nothing)

"Make a picture of `width` x `height` pixels in the memory of the graphics card, for a host to draw on. Returns the address of the screen."
viewer_picture(card::Address, width::UInt32, height::UInt32) = address(open_picture(At{Card}(card), width % Int, height % Int))
"""
Let a host draw in a window of the program, on `width` x `height` pixels. `source` is the address of the struct of wgpu that says what
the system calls the window, such as `WGPUSurfaceSourceMetalLayer`. Returns the address of the screen.
"""
viewer_window(card::Address, source::Address, width::UInt32, height::UInt32) =
    address(open_surface(At{Card}(card), Ptr{C.WGPUChainedStruct}(source), width % Int, height % Int))
"The window has a new size."
viewer_resize(screen::Address, width::UInt32, height::UInt32) = resize_screen!(At{Screen}(screen), width % Int, height % Int)
"Returns 1 if the window can show a picture now, and 0 if not. This waits until the window has shown an earlier one."
viewer_is_ready(screen::Address) = has_texture!(At{Screen}(screen)) % UInt32
"Give the screen back. No host may draw on it any more."
viewer_close_screen(screen::Address) = close_screen!(At{Screen}(screen))

"Make a host, which has what one figure needs on the graphics card. The host draws on `screen`, or on others with the same format."
viewer_host(card::Address, screen::Address) = address(open_runner(At{Card}(card), At{Screen}(screen)))
"Give back all that the host has."
viewer_close_host(host::Address) = close_runner!(At{Runner}(host))

"""
Run the commands at the address `list`, as `viewer_read` and `viewer_draw` return it. What they draw goes to `screen`. `arrays` is the
address of `count` structs, one for each array of the figure that the commands fill a buffer from: see [`GivenArray`](@ref). Returns
1 if it worked, and 0 if there was a fault.
"""
function viewer_run(host::Address, screen::Address, list::Address, arrays::Address, count::UInt32)
    runner = At{Runner}(host)
    runner.screen, runner.arrays, runner.array_count = At{Screen}(screen), arrays, count % Int
    return run!(runner, load(Address, list), load(Int, list + 8)) % UInt32
end

"""
Copy the colors of a picture in the rectangle from `x` and `y` on to the address `to`, row by row from the top: 8 bits for each of red,
green, blue and opacity. Returns 1 if it worked, and 0 if there was a fault.
"""
viewer_pixels(card::Address, screen::Address, x::UInt32, y::UInt32, width::UInt32, height::UInt32, to::Address) =
    read_pixels!(At{Card}(card), At{Screen}(screen).texture, 4, x % Int, y % Int, width % Int, height % Int, to) % UInt32

# The functions with the types of their arguments, for the compiler.
const LIBRARY = [
    (viewer_card, ()), (viewer_faults, (Address,)), (viewer_forget_faults, (Address,)),
    (viewer_picture, (Address, UInt32, UInt32)), (viewer_window, (Address, Address, UInt32, UInt32)), (viewer_resize, (Address, UInt32, UInt32)),
    (viewer_is_ready, (Address,)), (viewer_close_screen, (Address,)), (viewer_host, (Address, Address)), (viewer_close_host, (Address,)),
    (viewer_run, (Address, Address, Address, Address, UInt32)), (viewer_pixels, (Address, Address, UInt32, UInt32, UInt32, UInt32, Address)),
]
