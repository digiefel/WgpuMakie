# # The viewer as a library
#
# `gen/core/build.jl` compiles these functions, those of the core and wgpu to one library, which needs no Julia. WgpuMakie draws with it,
# and so can programs in other languages. This is the way of a figure into a window:
#
#     program                                         library
#        │ viewer_card(on_fault) ──────────────────────▶ │     connect to the graphics card, and return its address
#        │ viewer_app(card, glfw, …) ──────────────────▶ │     start the thread of the windows
#        │ viewer_open_window(app, 800, 600, title, 1) ▶ │     return the address of a window
#        │ viewer_figure(card, screen of the window) ──▶ │     return the address of a figure
#        │ viewer_tell(figure, message, …) ────────────▶ │     read what the figure looks like
#        │ viewer_show(window, figure) ────────────────▶ │     from now on, the thread draws the figure in the window
#        │                                               │
#        │ viewer_tell(figure, message, …) ────────────▶ │     read what changed. The thread draws it
#        │ viewer_events(window, …) ───────────────────▶ │     return what the user did
#
# `viewer_picture` and `viewer_draw_figure` draw without a window. If a function returns 0 for something that did not work, `viewer_faults` says
# why. Any thread can call these functions. `library.jl` of the core has the ones for a program with its own host.

"""
Connect to the best graphics card. Returns its address, by which the other functions know it. If there is none, `viewer_faults` says so.
`on_fault()` is a C function that leaves the call of the library in which a message turned out to be wrong, for example with `longjmp`. If it
is null, such a message ends the program.
"""
viewer_card(on_fault::Ptr{Cvoid}) = (card = open_card(); card.on_fault = on_fault; address(card))

"""
Move what went wrong with a card, or with a figure, to the address `to`, a text of at most `room` bytes. Returns the number of its
bytes, which is 0 if nothing went wrong with the card, or if the figure failed because the core has read outside of a list or a message: see
`escape_fault`. Give 0 for the figure to ask about the card.
"""
function viewer_faults(card::Address, figure::Address, to::Address, room::UInt32)
    lock = At{Card}(card).faults_lock
    lock!(lock)
    faults = figure == 0 ? At{Card}(card).faults : At{Figure}(figure).faults
    count = min(length(faults), room % Int)
    copy_bytes!(to, faults.items.first, count)
    empty!(faults)
    unlock!(lock)
    return count % UInt32
end

"""
What the graphics card and the interface of the system to it are called: `viewer_describe_card` writes a text of at most `room` bytes to the
address `to`, and returns the number of its bytes. The interface is a number of `WGPUBackendType` as one digit at the end.
"""
function viewer_describe_card(card::Address, to::Address, room::UInt32)
    region = At{Card}(card).region
    lock!(At{Card}(card).lock)
    info = given!(region, zeroed(C.WGPUAdapterInfo))
    C.wgpuAdapterGetInfo(At{Card}(card).adapter, info)
    name = unsafe_load(info).device
    count = name.data == C_NULL ? 0 : min(name.length % Int, room % Int - 1)
    copy_bytes!(to, Address(name.data), count)
    store!(after(to, count), 0x30 + reinterpret(UInt32, unsafe_load(info).backendType) % UInt8)
    C.wgpuAdapterInfoFreeMembers(unsafe_load(info))
    give_back!(region, info)
    unlock!(At{Card}(card).lock)
    return (count + 1) % UInt32
end

# ## Pictures

"""
Make a picture of `width` x `height` pixels in the memory of the graphics card, to draw on. `is_bgra` is 1 for a picture with the
colors in the order blue, green, red. Returns the address of the screen, or 0.
"""
function viewer_picture(card::Address, width::UInt32, height::UInt32, is_bgra::UInt32)
    lock!(At{Card}(card).lock)
    screen = open_picture(At{Card}(card), width % Int, height % Int, is_bgra == 0 ? RGBA : BGRA)
    works = !has_fault(At{Card}(card))
    works || close_screen!(screen)
    unlock!(At{Card}(card).lock)
    return works ? address(screen) : Address(0)
end
"Give the picture back. No figure may draw on it any more."
function viewer_close_picture(card::Address, screen::Address)
    lock!(At{Card}(card).lock)
    close_screen!(At{Screen}(screen))
    unlock!(At{Card}(card).lock)
    return nothing
end
"""
Copy the colors of a picture to the address `to`, row by row from the top: 8 bits for each of red, green, blue and opacity, or in the
order of the picture. Returns 1 if it worked, and 0 if there was a fault.
"""
function viewer_pixels(card::Address, screen::Address, to::Address)
    picture = At{Screen}(screen)
    lock!(At{Card}(card).lock)
    works = read_pixels!(At{Card}(card), picture.texture, 4, 0, 0, picture.width, picture.height, to)
    unlock!(At{Card}(card).lock)
    return works % UInt32
end

"Which of the `count` formats at the address `formats` the viewer takes for a window: see `plain_format`. Both are numbers of `WGPUTextureFormat`."
viewer_plain_format(formats::Ptr{C.WGPUTextureFormat}, count::UInt32) = reinterpret(UInt32, plain_format(formats, count % Int))

# ## Figures

"Make a figure without anything in it. It draws on `screen`, and on others with the same format. Returns its address."
viewer_figure(card::Address, screen::Address) = address(open_figure(At{Card}(card), At{Screen}(screen)))
"Give back all that the figure has. No window may show it any more."
viewer_close_figure(figure::Address) = close_figure!(At{Figure}(figure))

"""
Read a message about the figure, of `bytes` bytes at the address `message`. `arrays` is the address of `count` structs, one for each array
of the figure that the message mentions: see [`GivenArray`](@ref). `state` is 1, or the number of one of several figures between which
`viewer_draw_figure` moves. Returns 1 if it worked.
"""
viewer_tell(figure::Address, state::UInt32, message::Address, bytes::UInt32, arrays::Address, count::UInt32) =
    tell!(At{Figure}(figure), state % Int, message, bytes % Int, arrays, count % Int) % UInt32

"Give back the textures of the figure, because nothing changes in it for now. The next frame makes them again."
viewer_rest(figure::Address) = rest!(At{Figure}(figure))

"""
Draw plots of `pieces` pieces or more without the hidden ones, or from a number on that suits the graphics card if `pieces` is 0. This is for
tests, which use small plots.
"""
viewer_fewest_pieces(figure::Address, pieces::UInt32) = ViewerCore.set_fewest_pieces!(At{Figure}(figure).core, pieces % Int)

"""
Draw the figure on a screen, with `px` pixels for a unit of the figure. It shows a moment between two states: `first` at 0, and
`second` at 1. Returns 1 if it worked.
"""
viewer_draw_figure(figure::Address, screen::Address, first::UInt32, second::UInt32, moment::Float32, px::Float32) =
    draw!(At{Figure}(figure), At{Screen}(screen), first % Int, second % Int, moment, px) % UInt32

"""
Draw the figure on a screen as it is at the time `now`, in seconds from any start, so that its transition and its animations go on. Returns 1 if
it worked.
"""
viewer_draw_at(figure::Address, screen::Address, now::Float64, px::Float32) = draw_now!(At{Figure}(figure), At{Screen}(screen), now, px) % UInt32

"""
Say what lies in a rectangle of the figure, which is `width` x `height` pixels large. For each pixel, row by row from the top, two
numbers of 32 bits go to the address `to`: that of the plot, or 0, and that of its piece, counted from 0. Returns 1 if it worked.
"""
viewer_numbers(figure::Address, width::UInt32, height::UInt32, px::Float32, x::UInt32, y::UInt32, columns::UInt32, rows::UInt32, to::Address) =
    copy_numbers!(At{Figure}(figure), width % Int, height % Int, px, (x % Int, y % Int, columns % Int, rows % Int), to) % UInt32

"""
Find the box around the part of a plot between two values of x, in the units of its positions. `plot` is its number, and the last frame shows it.
`LIMITS_WORDS` numbers of 32 bits go to the address `to`: see `find_limits!`. Returns 1 if it worked.
"""
viewer_find_limits(figure::Address, plot::UInt32, left::Float32, right::Float32, to::Address) = copy_limits!(At{Figure}(figure), plot % Int, left, right, to) % UInt32

"""
Run the commands of a program that has its own core: `count` words at the address `words`. What they draw goes to `screen`. The arrays are
as in `viewer_tell`. Returns 1 if it worked.
"""
viewer_run(figure::Address, screen::Address, words::Address, count::UInt32, arrays::Address, array_count::UInt32) =
    run_words!(At{Figure}(figure), At{Screen}(screen), words, count % Int, arrays, array_count % Int) % UInt32

# ## Windows

"""
Start the thread of the windows. `glfw` is GLFW as the system has loaded it, for example what `dlopen` returns. The thread calls the C
function `tell(listener)` when the program has something to look at: a new size, a closed window, or a fault. The last two arguments are
C functions for macOS, where the program works on the thread of the windows itself: see `App`. Returns the address of the app, or 0.
"""
viewer_app(card::Address, glfw::Ptr{Cvoid}, tell::Ptr{Cvoid}, listener::Ptr{Cvoid}, resized::Ptr{Cvoid}, layer::Ptr{Cvoid}) =
    address(open_app(At{Card}(card), glfw, tell, listener, resized, layer))
"End the thread, before the process ends."
viewer_stop(app::Address) = stop!(At{App}(app))
"Give the windows the events that wait, and let the thread draw those that changed. Only for macOS, on the main thread."
viewer_poll(app::Address) = poll!(At{App}(app))
"Let the thread look whether a figure changed."
viewer_wake(app::Address) = wake(At{App}(app))
"Returns 1 if the windows belong to Wayland, and 0 for X11 and other systems."
viewer_is_on_wayland(app::Address) = At{App}(app).on_wayland % UInt32
"Leave out the scrolls that GLFW reports, because the program reads them itself."
viewer_reads_scrolls(app::Address) = (At{App}(app).reads_scrolls = true; nothing)
"The pixels of a point on the main screen."
viewer_main_scale(app::Address) = reinterpret(Float64, ask!(At{App}(app), Task(SCALE)))
"How many frames the main screen shows in a second."
viewer_main_rate(app::Address) = ask!(At{App}(app), Task(RATE)) % UInt32

"Open a window with a part to draw on of `width` x `height` points. `title` is a text of C. Returns the address of the window, or 0."
viewer_open_window(app::Address, width::UInt32, height::UInt32, title::Address, is_visible::UInt32) =
    ask!(At{App}(app), Task(OPEN; a = width % Int, b = height % Int, text = title, is_visible = is_visible != 0))
"Do what happens when the user closes the window: it vanishes, and `viewer_look` tells that it is not open any more."
viewer_ask_to_close(app::Address, window::Address) = (ask!(At{App}(app), Task(HIDE; window)); nothing)
"Give back all that the window has. The figure stays."
viewer_close_window(app::Address, window::Address) = (ask!(At{App}(app), Task(CLOSE; window)); nothing)
"Show a figure in the window, or none if `figure` is 0. When this returns, the window has let go of the one before."
viewer_show(app::Address, window::Address, figure::Address) = (ask!(At{App}(app), Task(SHOW; window, figure)); nothing)
"Give the window a new size in points. An event tells when it has it."
viewer_resize_window(app::Address, window::Address, width::UInt32, height::UInt32) = (ask!(At{App}(app), Task(SIZE; window, a = width % Int, b = height % Int)); nothing)
"Move the window to a place on the screen, where the system allows it."
viewer_place_window(app::Address, window::Address, x::Int32, y::Int32) = (ask!(At{App}(app), Task(PLACE; window, a = x % Int, b = y % Int)); nothing)
"Give the window another title, a text of C."
viewer_title(app::Address, window::Address, title::Address) = (ask!(At{App}(app), Task(TITLE; window, text = title)); nothing)

"""
Move up to `room` events to the address `to`: what the user did since the last call. Returns how many. The text of an event belongs to the
program, which gives it back with `viewer_let_go`.
"""
viewer_events(window::Address, to::Address, room::UInt32) = take_events!(At{Window}(window), to, room % Int) % UInt32
viewer_let_go(text::Address) = let_go(text)
"Draw the window now if its figure changed. Only for the thread of the windows."
viewer_draw_window(window::Address) = (draw_window!(At{Window}(window)); nothing)

# What `viewer_look` tells about a window.
struct WindowState
    # What the system calls the window, and the address of its screen.
    native::Ptr{Cvoid}
    screen::Address
    # The size in pixels, and the pixels of a unit of the figure.
    width::Int
    height::Int
    scale::Float64
    # Each is 1 or 0. `is_drawn` says whether the window shows its figure as the library knows it, `has_failed` that drawing it failed,
    # `has_new_size` that the size changed since the last call, `has_events` that the program has not taken all input of the user yet, and
    # `waits` that Wayland still has to tell when the next frame is due.
    is_open::UInt32
    is_minimized::UInt32
    is_hovered::UInt32
    is_drawn::UInt32
    has_failed::UInt32
    has_new_size::UInt32
    has_events::UInt32
    waits::UInt32
    is_bgra::UInt32
    # How many frames the window has shown so far.
    frames::Int
end
"Write a `WindowState` to the address `to`."
function viewer_look(address::Address, to::Ptr{WindowState})
    window, screen = At{Window}(address), At{Window}(address).screen
    figure, has_new_size = window.figure, window.has_new_size
    has_new_size && (window.has_new_size = false)
    shows = ViewerCore.address(figure) != 0
    unsafe_store!(to, WindowState(native_window(window.app, window.handle), ViewerCore.address(screen), screen.width, screen.height, window.scale, window.is_open, window.minimized, window.hovered,
        shows && figure.drawn, shows && figure.failed, has_new_size, !isempty(window.events), window.next_frame != C_NULL, screen.format == BGRA, window.frames))
    return nothing
end

# The functions with the types of their arguments, for the compiler, and the ones that GLFW, wgpu and the system call.
const LIBRARY = [
    (viewer_card, (Ptr{Cvoid},)), (viewer_faults, (Address, Address, Address, UInt32)), (viewer_describe_card, (Address, Address, UInt32)),
    (viewer_picture, (Address, UInt32, UInt32, UInt32)), (viewer_close_picture, (Address, Address)), (viewer_pixels, (Address, Address, Address)),
    (viewer_plain_format, (Ptr{C.WGPUTextureFormat}, UInt32)), (viewer_figure, (Address, Address)), (viewer_close_figure, (Address,)), (viewer_tell, (Address, UInt32, Address, UInt32, Address, UInt32)),
    (viewer_rest, (Address,)), (viewer_fewest_pieces, (Address, UInt32)), (viewer_draw_figure, (Address, Address, UInt32, UInt32, Float32, Float32)), (viewer_numbers, (Address, UInt32, UInt32, Float32, UInt32, UInt32, UInt32, UInt32, Address)),
    (viewer_find_limits, (Address, UInt32, Float32, Float32, Address)), (viewer_run, (Address, Address, Address, UInt32, Address, UInt32)), (viewer_draw_at, (Address, Address, Float64, Float32)),
    (viewer_app, (Address, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid})), (viewer_stop, (Address,)), (viewer_poll, (Address,)), (viewer_wake, (Address,)),
    (viewer_is_on_wayland, (Address,)), (viewer_reads_scrolls, (Address,)), (viewer_main_scale, (Address,)), (viewer_main_rate, (Address,)), (viewer_open_window, (Address, UInt32, UInt32, Address, UInt32)),
    (viewer_ask_to_close, (Address, Address)), (viewer_close_window, (Address, Address)), (viewer_show, (Address, Address, Address)), (viewer_resize_window, (Address, Address, UInt32, UInt32)),
    (viewer_place_window, (Address, Address, Int32, Int32)), (viewer_title, (Address, Address, Address)), (viewer_events, (Address, Address, UInt32)),
    (viewer_let_go, (Address,)), (viewer_draw_window, (Address,)), (viewer_look, (Address, Ptr{WindowState})), (viewer_place_of, (Address, Address)),
    (viewer_live, (Address,)), (viewer_go_on, (Address,)), CALLED_BY_WGPU..., CALLED_BY_GLFW..., CALLED_BY_WAYLAND...,
]
