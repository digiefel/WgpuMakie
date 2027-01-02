# # Windows
#
# GLFW calls a function here for each thing that the user does. It writes numbers into the list of events of the window, which the
# program empties when it has time:
#
#     user ──▶ GLFW ──▶ note!(window, Event(MOVED, …)) ──▶ window.events ──▶ take_events!, on the program's thread
#
# All functions here run on the thread that the windows belong to, except where they say otherwise: see `thread.jl`.

# What an event tells. `code`, `x`, `y` and `text` have these meanings:
#
#     kind       code                                  x, y
#     ─────────  ────────────────────────────────────  ────────────────────────────────────────────────────────────────
#     RESIZED                                          the new size in pixels
#     MOVED                                            the place of the pointer in pixels from the upper left corner
#     BUTTON     the button of the mouse, as in GLFW   x is 1 if it is down now, and 0 if it is up
#     KEY        the key, as in GLFW                   x is 1 if it is down now, 0 if it is up, and 2 while the user holds it
#     TYPED      the character
#     ENTERED    1 if the pointer is over the window
#     FOCUSED    1 if the window has the keyboard
#     DROPPED    how many bytes `text` has             `text` is the address of the paths of files, with a 0 after each one
#     SCROLLED   the phase of the scroll               how far to the left and up: points with a touchpad, steps with a wheel
#     PINCHED                                          two fingers moved apart, so the picture should grow by the factor 1 + x
@enum EventKind::Int RESIZED = 1 MOVED BUTTON KEY TYPED ENTERED FOCUSED DROPPED SCROLLED PINCHED
# A wheel, or the fingers on a touchpad: they started to scroll, moved, or left the touchpad.
@enum Phase::Int WHEEL = 0 STARTED CONTINUED ENDED
struct Event
    kind::EventKind
    code::Int
    x::Float64
    y::Float64
    text::Address
end
Event(kind, code::Integer, x = 0.0, y = 0.0) = Event(kind, code % Int, x, y, Address(0))
Event(kind, phase::Phase, x = 0.0, y = 0.0) = Event(kind, reinterpret(Int, phase), x, y, Address(0))

"A window that shows one figure."
struct Window <: Record
    app::At{App}
    handle::Handle
    screen::At{Screen}
    # The figure that the window shows, or 0.
    figure::At{Figure}
    # The lock of the app guards the events and the region.
    region::Region
    events::Items{Event}
    # The pixels of a unit of the figure.
    scale::Float64
    is_open::Bool
    # Whether the system asks for the frame again, for example after another window covered this one.
    uncovered::Bool
    minimized::Bool
    hovered::Bool
    # Whether the window has a new size since the program last asked.
    has_new_size::Bool
    # Only for macOS: whether the main thread draws the window at a new size, so that the thread of the library leaves it alone.
    resizes::Bool
    # The request to Wayland to tell when the next frame is due, or null: see `wayland.jl`.
    next_frame::Ptr{Cvoid}
    # How many frames it has shown.
    frames::Int
end

function note!(window::At{Window}, event::Event)
    app = window.app
    lock!(app.lock)
    events = window.events
    last = length(events)
    ## Only the last of several places of the pointer counts, so a busy program finds one.
    if event.kind == MOVED && last > 0 && events[last].kind == MOVED
        events[last] = event
    else
        push!(events, event)
    end
    unlock!(app.lock)
    ## One call is enough for all events that the program has not taken yet.
    last == 0 && tell_program(app)
    return nothing
end
"Move up to `room` events to the address `to`. Returns how many. Any thread can call this."
function take_events!(window::At{Window}, to::Address, room::Int)
    app = window.app
    lock!(app.lock)
    events = window.events
    count = min(length(events), room)
    if count > 0
        copy_bytes!(to, place_of(events, 1), count * sizeof(Event))
        for i in (count + 1):length(events)
            events[i - count] = events[i]
        end
        set_length!(events, length(events) - count)
    end
    unlock!(app.lock)
    return count
end

# ## Opening a window

"Open a window with a part to draw on of `width` x `height` points. `title` is the address of a text of C. Returns 0 if that fails, and `faults` of the card says why."
function open_window!(app::At{App}, width::Int, height::Int, title::Address, visible::Bool)
    card = app.card
    hint(name, value) = @glfw app.glfw.glfwWindowHint(name::Cint, value::Cint)::Cvoid
    ## wgpu draws in the window, and OpenGL doesn't.
    hint(CLIENT_API, NO_API)
    hint(VISIBLE, visible ? Cint(1) : Cint(0))
    hint(SCALE_TO_MONITOR, Cint(1))
    handle = @glfw app.glfw.glfwCreateWindow((width % Cint)::Cint, (height % Cint)::Cint, title::Address, C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Handle
    @glfw app.glfw.glfwDefaultWindowHints()::Cvoid
    if handle == C_NULL
        glfw_fault!(app, t"GLFW opened no window: ")
        return At{Window}(0)
    end
    size = frame_size(app, handle)
    lock!(card.lock)
    screen = open_native_surface(app, handle, size[1] % Int, size[2] % Int)
    unlock!(card.lock)
    window = At{Window}(take(sizeof(Window)))
    address(window) == 0 && fault()
    store!(address(window.region), Region())
    hovered = (@glfw app.glfw.glfwGetWindowAttrib(handle::Handle, HOVERED::Cint)::Cint) == Cint(1)
    store!(address(window), Window(app, handle, screen, At{Figure}(0), Region(), Items{Event}(window.region), window_scale(app, handle), true, false, false, hovered, false, false, C_NULL, 0))
    lock!(app.frames)
    push!(app.windows, address(window))
    unlock!(app.frames)
    if has_fault(card)
        close_window!(window)
        return At{Window}(0)
    end
    listen_to_window!(app.glfw, handle)
    app.on_wayland && listen_to_wayland!(app)
    return window
end

# What GLFW said about its last fault.
function glfw_fault!(app::At{App}, text::Letters)
    card, place = app.card, given!(app.own, Address(0))
    @glfw app.glfw.glfwGetError(place::Ptr{Address})::Cint
    letter = unsafe_load(place)
    lock!(card.faults_lock)
    text!(card.faults, text)
    while letter != 0 && load(UInt8, letter) != 0x00
        push!(card.faults, load(UInt8, letter))
        letter = after(letter, 1)
    end
    unlock!(card.faults_lock)
    return nothing
end

# The surface of a window, from what the system calls it.
function open_native_surface(app::At{App}, handle::Handle, width::Int, height::Int)
    source(value) = (place = given!(app.own, value); open_surface(app.card, Ptr{C.WGPUChainedStruct}(place), width, height))
    @static if Sys.isapple()
        layer = ccall(there(app.layer), Ptr{Cvoid}, (Ptr{Cvoid},), native_window(app, handle))
        return source(C.WGPUSurfaceSourceMetalLayer(C.WGPUChainedStruct(C_NULL, C.WGPUSType_SurfaceSourceMetalLayer), layer))
    elseif Sys.iswindows()
        instance = @ccall kernel32.GetModuleHandleW(C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
        return source(C.WGPUSurfaceSourceWindowsHWND(C.WGPUChainedStruct(C_NULL, C.WGPUSType_SurfaceSourceWindowsHWND), instance, native_window(app, handle)))
    else
        if app.on_wayland
            display = @glfw app.glfw.glfwGetWaylandDisplay()::Ptr{Cvoid}
            return source(C.WGPUSurfaceSourceWaylandSurface(C.WGPUChainedStruct(C_NULL, C.WGPUSType_SurfaceSourceWaylandSurface), display, native_window(app, handle)))
        end
        app.x11 == C_NULL && (app.x11 = connect_to_x11(app))
        return source(C.WGPUSurfaceSourceXCBWindow(C.WGPUChainedStruct(C_NULL, C.WGPUSType_SurfaceSourceXCBWindow), app.x11, Address(native_window(app, handle)) % UInt32))
    end
end
# X11 sends all events of a connection through one socket. wgpu has a thread that reads it too, to learn when a frame has been shown. If
# both used the connection of GLFW, that thread could take an event for GLFW from the socket while GLFW sleeps there, and GLFW would
# sleep on. So wgpu gets a connection of its own.
function connect_to_x11(app::At{App})
    @static if Sys.islinux()
        library = @ccall libdl.dlopen(Ptr{Cvoid}(place_of(t"libxcb.so.1\0"))::Ptr{Cvoid}, Cint(2)::Cint)::Ptr{Cvoid}
        library == C_NULL && return C_NULL
        connect = find_function(library, t"xcb_connect\0")
        connect == C_NULL && return C_NULL
        return ccall(connect, Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}), C_NULL, C_NULL)
    else
        return C_NULL
    end
end
"What the system calls a window: an address, or a number in X11."
function native_window(app::At{App}, handle::Handle)
    @static if Sys.isapple()
        return @glfw app.glfw.glfwGetCocoaWindow(handle::Handle)::Ptr{Cvoid}
    elseif Sys.iswindows()
        return @glfw app.glfw.glfwGetWin32Window(handle::Handle)::Ptr{Cvoid}
    else
        app.on_wayland && return @glfw app.glfw.glfwGetWaylandWindow(handle::Handle)::Ptr{Cvoid}
        return Ptr{Cvoid}(@glfw app.glfw.glfwGetX11Window(handle::Handle)::Culong)
    end
end

"Close the window. The figure stays."
function close_window!(window::At{Window})
    app, card = window.app, window.app.card
    window.is_open = false
    forget_frame!(window)
    lock!(app.frames)
    count = 0
    for i in 1:length(app.windows)
        app.windows[i] == address(window) && continue
        count += 1
        app.windows[count] = app.windows[i]
    end
    set_length!(app.windows, count)
    unlock!(app.frames)
    lock!(card.lock)
    close_screen!(window.screen)
    unlock!(card.lock)
    @glfw app.glfw.glfwDestroyWindow(window.handle::Handle)::Cvoid
    for event in window.events
        event.text == 0 || let_go(event.text)
    end
    let_go!(window.region)
    let_go(address(window))
    return nothing
end

# ## Drawing in a window

"The time in seconds since the start of GLFW. Any thread can ask."
now(app::At{App}) = @glfw app.glfw.glfwGetTime()::Cdouble

"Whether the window doesn't show its figure as the core knows it."
function needs_frame(window::At{Window})
    figure, screen = window.figure, window.screen
    address(figure) == 0 && return false
    (figure.failed || (figure.drawn && !window.uncovered)) && return false
    ## Wayland tells when the next frame of a figure that moves is due.
    window.next_frame != C_NULL && plays(window) && return false
    ## A window that the user put aside has no size.
    return min(screen.width, screen.height) > 0
end

# Whether a transition or an animation runs in the window.
plays(window::At{Window}) = address(window.figure) != 0 && !window.figure.failed && is_moving(window.figure.core)

"Draw the figure of a window if it changed. Returns false if the window has to try again, because it gives no texture to draw on now."
function draw_window!(window::At{Window})
    figure, screen = window.figure, window.screen
    needs_frame(window) || return true
    has_texture!(screen, true) || return false
    lock_for!(figure)
    ## The program has told nothing about the figure so far.
    if !isempty(figure.core.states)
        expect_frame!(window)
        run!(figure, screen, draw_now!(figure.core, now(window.app), screen.width, screen.height, Float32(window.scale)).items)
        ## While a transition or an animation runs, the next frame is another one.
        figure.drawn, window.uncovered = !is_moving(figure.core), false
        window.frames += 1
        ## The program may wait until the window shows the figure, and no longer look at the window: a frame can take longer than the second
        ## after which a window rests, for example if the graphics card first compiles shaders.
        (figure.failed || figure.drawn) && tell_program(window.app)
    end
    unlock_for!(figure)
    return true
end

# The user drags the edge of the window. The window shows the figure at the new size at once, still laid out for the old size, and once more
# when the program has laid it out for the new one:
#
#     system          draws the new size
#     ──────────────  ────────────────────────────────────────────────────────────────────────────────────────────────────────
#     X11, Wayland    in `draw_windows!`, when GLFW has given all events that wait, so several new sizes need one frame
#     Windows         here, because `glfwWaitEvents` returns only when the user lets go of the edge
#     macOS           here for the same reason. This is the main thread, so the program lays out the figure first: see `App`. The thread of
#                     the library can't draw this frame, because macOS shows a frame together with the new size only from the main thread
function changed_size(window::At{Window}, width::Int, height::Int)
    app, screen = window.app, window.screen
    window.scale = window_scale(app, window.handle)
    figure = window.figure
    main_draws = app.resized != C_NULL && min(width, height) > 0 && address(figure) != 0
    WINDOWS_HAVE_THREAD || lock!(app.frames)
    window.resizes = main_draws
    lock!(app.card.lock)
    resize_screen!(screen, width, height)
    address(figure) == 0 || (figure.drawn = false)
    unlock!(app.card.lock)
    WINDOWS_HAVE_THREAD || unlock!(app.frames)
    note!(window, Event(RESIZED, 0, Float64(width), Float64(height)))
    window.has_new_size = true
    if main_draws
        ccall(there(app.resized), Cvoid, (Address,), address(window))
        window.resizes = false
        return nothing
    end
    if Sys.iswindows()
        lock!(app.frames)
        draw_window!(window)
        unlock!(app.frames)
    end
    return tell_program(app)
end

# ## What GLFW calls
#
# GLFW calls these with the numbers of the event, and `window_of` finds the window.

function listen_to_window!(glfw::At{Glfw}, handle::Handle)
    listen(set, reaction) = (ccall(there(set), Ptr{Cvoid}, (Handle, Ptr{Cvoid}), handle, reaction); nothing)
    listen(glfw.glfwSetFramebufferSizeCallback, @exported(viewer_on_size))
    listen(glfw.glfwSetWindowRefreshCallback, @exported(viewer_on_uncovered))
    listen(glfw.glfwSetWindowIconifyCallback, @exported(viewer_on_minimized))
    listen(glfw.glfwSetWindowCloseCallback, @exported(viewer_on_close))
    listen(glfw.glfwSetCursorPosCallback, @exported(viewer_on_pointer))
    listen(glfw.glfwSetMouseButtonCallback, @exported(viewer_on_button))
    listen(glfw.glfwSetKeyCallback, @exported(viewer_on_key))
    listen(glfw.glfwSetCharCallback, @exported(viewer_on_character))
    listen(glfw.glfwSetCursorEnterCallback, @exported(viewer_on_enter))
    listen(glfw.glfwSetWindowFocusCallback, @exported(viewer_on_focus))
    listen(glfw.glfwSetDropCallback, @exported(viewer_on_drop))
    listen(glfw.glfwSetScrollCallback, @exported(viewer_on_wheel))
    return nothing
end

function window_of(handle::Handle)
    for window in the_app().windows
        At{Window}(window).handle == handle && return At{Window}(window)
    end
    return At{Window}(0)
end
exists(window::At{Window}) = address(window) != 0

viewer_on_size(handle::Handle, width::Cint, height::Cint) =
    (window = window_of(handle); exists(window) && changed_size(window, width % Int, height % Int); nothing)
viewer_on_uncovered(handle::Handle) = (window = window_of(handle); exists(window) && (window.uncovered = true); nothing)
viewer_on_minimized(handle::Handle, now::Cint) = (window = window_of(handle); exists(window) && (window.minimized = now == Cint(1)); nothing)
# The window vanishes at once, and the program learns of it when it has time.
function viewer_on_close(handle::Handle)
    window = window_of(handle)
    exists(window) || return nothing
    app = window.app
    @glfw app.glfw.glfwHideWindow(handle::Handle)::Cvoid
    window.is_open = false
    return tell_program(app)
end
function viewer_on_pointer(handle::Handle, x::Cdouble, y::Cdouble)
    window = window_of(handle)
    exists(window) || return nothing
    pixels = pixels_per_step(window)
    return note!(window, Event(MOVED, 0, x * pixels, y * pixels))
end
viewer_on_button(handle::Handle, button::Cint, action::Cint, held::Cint) = note!(handle, Event(BUTTON, button, Float64(action == PRESS)))
viewer_on_key(handle::Handle, key::Cint, code::Cint, action::Cint, held::Cint) = note!(handle, Event(KEY, key, Float64(action)))
viewer_on_character(handle::Handle, character::Cuint) = note!(handle, Event(TYPED, character))
function viewer_on_enter(handle::Handle, inside::Cint)
    window = window_of(handle)
    exists(window) && (window.hovered = inside == Cint(1))
    return note!(handle, Event(ENTERED, inside))
end
viewer_on_focus(handle::Handle, focused::Cint) = note!(handle, Event(FOCUSED, focused))
# GLFW's paths are gone after this call, so the event has a copy.
function viewer_on_drop(handle::Handle, count::Cint, paths::Ptr{Address})
    bytes = 0
    for i in 1:(count % Int)
        bytes += count_letters(unsafe_load(paths, i)) + 1
    end
    text = take(max(bytes, 1))
    text == 0 && return nothing
    at = text
    for i in 1:(count % Int)
        size = count_letters(unsafe_load(paths, i)) + 1
        copy_bytes!(at, unsafe_load(paths, i), size)
        at = after(at, size)
    end
    exists(window_of(handle)) || return let_go(text)
    return note!(window_of(handle), Event(DROPPED, bytes, 0.0, 0.0, text))
end
function count_letters(text::Address)
    count = 0
    while load(UInt8, after(text, count)) != 0x00
        count += 1
    end
    return count
end
# GLFW gives steps of a wheel, or fractions of a step on Windows. On other systems the scrolls can come around GLFW: see `scrolling.jl`
# of the package.
viewer_on_wheel(handle::Handle, x::Cdouble, y::Cdouble) = the_app().reads_scrolls ? nothing : note!(handle, Event(SCROLLED, WHEEL, x, y))
note!(handle::Handle, event::Event) = (window = window_of(handle); exists(window) && note!(window, event); nothing)

# On macOS, the program follows the refreshes of the screen with this function, a callback of Core Video, because only the program's main thread
# gets the user's input, and only when it asks. While a window rests, the program needs to ask only if macOS has counted new input that can be
# for the window. macOS counts the input for all programs together:
#
#     new input is counted ──▶ the window has the keyboard ────────────────────────────────┐
#                          ──▶ the pointer is over the window, or was at the last input ───┼──▶ wake the program
#                          ──▶ Shift, Cmd or another such key, as Cmd+Tab ends with one ───┘
#                          ──▶ anything else is for another program
struct InputWatch <: Record
    # `send(signal)` wakes the program.
    send::Ptr{Cvoid}
    signal::Ptr{Cvoid}
    # Functions of macOS: `CGEventSourceCounterForEventType`, `CGEventCreate`, `CGEventGetLocation` and `CFRelease`.
    count::Ptr{Cvoid}
    event::Ptr{Cvoid}
    pointer::Ptr{Cvoid}
    release::Ptr{Cvoid}
    # The refreshes in a second, and 1 if the window rests. The program writes these.
    rate::UInt32
    rests::UInt32
    # Where the window is on the screen, in points, and 1 if it has the keyboard. `viewer_place_of` writes these.
    left::Float64
    top::Float64
    right::Float64
    bottom::Float64
    is_focused::UInt32
    # 1 if the pointer was over the window at the last input.
    is_over::UInt32
    # What macOS had counted at the last refresh, and the refreshes since the program was last woken and since the last input for the window.
    counted::UInt32
    counted_modifiers::UInt32
    looks::UInt32
    quiet::UInt32
end
struct ScreenPoint
    x::Float64
    y::Float64
end
# For how many refreshes after an input the program asks, because macOS can count an input before the program can have it.
const ASKS_AFTER_INPUT = UInt32(4)
# macOS lets the user resize a window from a few points outside of it.
const EDGE = 8.0
const EVERY_KIND, MODIFIER_KEYS = typemax(UInt32), UInt32(12)
"Write where the window is, for `viewer_on_refresh`. Another thread reads it meanwhile: at worst, one input wakes the program too often or a second late."
function viewer_place_of(address::Address, place::Address)
    watch, window = At{InputWatch}(place), At{Window}(address)
    app, handle = window.app, window.handle
    corner = two((x, y) -> (@glfw app.glfw.glfwGetWindowPos(handle::Handle, x::Ptr{Cint}, y::Ptr{Cint})::Cvoid), app.own, Cint)
    size, title = window_size(app, handle), title_height(app, handle)
    watch.left, watch.top = Float64(corner[1]) - EDGE, Float64(corner[2]) - title - EDGE
    watch.right, watch.bottom = Float64(corner[1]) + Float64(size[1]) + EDGE, Float64(corner[2]) + Float64(size[2]) + EDGE
    watch.is_focused = ((@glfw app.glfw.glfwGetWindowAttrib(handle::Handle, HAS_KEYBOARD::Cint)::Cint) == Cint(1)) % UInt32
    return nothing
end
# Only macOS uses the place of the pointer here, and it counts from the top left corner of the main screen, as GLFW does.
function is_over_window(watch::At{InputWatch})
    event = ccall(there(watch.event), Address, (Ptr{Cvoid},), C_NULL)
    ## Without an event, macOS doesn't tell where the pointer is.
    event == 0 && return true
    at = ccall(there(watch.pointer), ScreenPoint, (Address,), event)
    ccall(there(watch.release), Cvoid, (Address,), event)
    return watch.left <= at.x && at.x <= watch.right && watch.top <= at.y && at.y <= watch.bottom
end
function is_for_window!(watch::At{InputWatch})
    session = Int32(0)
    counted = ccall(there(watch.count), UInt32, (Int32, UInt32), session, EVERY_KIND)
    counted == watch.counted && return false
    watch.counted = counted
    modifiers = ccall(there(watch.count), UInt32, (Int32, UInt32), session, MODIFIER_KEYS)
    has_modifier, was_over = modifiers != watch.counted_modifiers, watch.is_over != 0
    watch.counted_modifiers = modifiers
    is_over = is_over_window(watch)
    watch.is_over = is_over % UInt32
    return watch.is_focused != 0 || is_over || was_over || has_modifier
end
function viewer_on_refresh(link::Ptr{Cvoid}, now::Ptr{Cvoid}, shown::Ptr{Cvoid}, flags::UInt64, answer::Ptr{UInt64}, place::Address)
    watch = At{InputWatch}(place)
    watch.quiet = is_for_window!(watch) ? UInt32(0) : watch.quiet + UInt32(1)
    watch.looks += UInt32(1)
    app = the_app()
    lock!(app.lock)
    app.refreshes += UInt64(1)
    signal!(app.work)
    unlock!(app.lock)
    ## Once a second in any case, for what isn't input, such as a new size that another program gives the window.
    asks = watch.rests == 0 || watch.quiet < ASKS_AFTER_INPUT || watch.looks >= watch.rate
    asks && (watch.looks = UInt32(0))
    asks && ccall(there(watch.send), Cint, (Ptr{Cvoid},), watch.signal)
    return Cint(0)
end

const CALLED_BY_GLFW = [
    (viewer_on_size, (Handle, Cint, Cint)), (viewer_on_uncovered, (Handle,)), (viewer_on_minimized, (Handle, Cint)), (viewer_on_close, (Handle,)),
    (viewer_on_pointer, (Handle, Cdouble, Cdouble)), (viewer_on_button, (Handle, Cint, Cint, Cint)), (viewer_on_key, (Handle, Cint, Cint, Cint, Cint)),
    (viewer_on_character, (Handle, Cuint)), (viewer_on_enter, (Handle, Cint)), (viewer_on_focus, (Handle, Cint)), (viewer_on_drop, (Handle, Cint, Ptr{Address})),
    (viewer_on_wheel, (Handle, Cdouble, Cdouble)), (viewer_on_refresh, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, UInt64, Ptr{UInt64}, Address)),
]

# ## Changing a window

# macOS counts the size of a window and the place of the pointer in points, and the other systems in pixels.
function pixels_per_step(window::At{Window})
    points, pixels = window_size(window.app, window.handle), frame_size(window.app, window.handle)
    return points[1] == Cint(0) ? 1.0 : Float64(pixels[1]) / Float64(points[1])
end
"Give the window a new size in points. An event tells when it has it."
function resize_window!(window::At{Window}, width::Int, height::Int)
    app = window.app
    steps = window.scale / pixels_per_step(window)
    whole(count) = unsafe_trunc(Cint, count * steps + 0.5)
    return @glfw app.glfw.glfwSetWindowSize(window.handle::Handle, whole(width)::Cint, whole(height)::Cint)::Cvoid
end

"The pixels of a point on the main screen, or 1 on a computer without one."
function main_scale(app::At{App})
    monitor = @glfw app.glfw.glfwGetPrimaryMonitor()::Ptr{Cvoid}
    monitor == C_NULL && return 1.0
    scale = two((x, y) -> (@glfw app.glfw.glfwGetMonitorContentScale(monitor::Ptr{Cvoid}, x::Ptr{Cfloat}, y::Ptr{Cfloat})::Cvoid), app.own, Cfloat)
    return Float64(scale[1])
end
"How many frames the main screen shows in a second."
function main_rate(app::At{App})
    monitor = @glfw app.glfw.glfwGetPrimaryMonitor()::Ptr{Cvoid}
    monitor == C_NULL && return 60
    ## The rate is the last of the six numbers of the struct `GLFWvidmode`.
    mode = @glfw app.glfw.glfwGetVideoMode(monitor::Ptr{Cvoid})::Ptr{Cint}
    rate = mode == C_NULL ? Cint(0) : unsafe_load(mode, 6)
    ## A display that doesn't tell its rate gives 0.
    return rate == Cint(0) ? 60 : clamp(rate % Int, 30, 240)
end
