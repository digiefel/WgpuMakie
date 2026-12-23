# # Wayland
#
# Wayland, the newer window system of Linux, tells what a scroll comes from and when the fingers leave the touchpad, but
# GLFW leaves both out. So a second pointer, on the connection that GLFW has opened, reads the scrolls:
#
#     fingers move on the touchpad ──▶ axis 12, frame      ──▶ an event `SCROLLED` by 0, -12 that has `STARTED`, then `CONTINUED`
#     fingers leave the touchpad   ──▶ axis_stop, frame    ──▶ an event `SCROLLED` by 0, 0 that has `ENDED`
#     one step of a wheel          ──▶ axis_discrete, frame ──▶ an event `SCROLLED` by 0, -1 of a `WHEEL`
#
# Wayland sends the parts of an event one by one, and then a *frame*, which says that the event is complete. Unlike macOS, it
# doesn't go on after a flick, so a program lets the contents glide on by itself.
#
# Wayland also tells when the frame after the last one is due, if the program asks before it shows a frame.

@static if Sys.islinux()

@functions(WaylandFunctions, wl_proxy_add_listener, wl_proxy_get_version, wl_proxy_marshal_flags, wl_proxy_destroy,
    wl_registry_interface, wl_seat_interface, wl_pointer_interface, wl_callback_interface)

struct Wayland <: Record
    functions::WaylandFunctions
    # The second pointer, and what it has reported since the last frame.
    pointer::Ptr{Cvoid}
    # What Wayland calls the window that it is over.
    surface::Ptr{Cvoid}
    fingers::Bool
    x::Float64
    y::Float64
    steps_x::Float64
    steps_y::Float64
    stopped::Bool
    # Whether the fingers have started a scroll that has not ended.
    scrolling::Bool
    # A connection to Wayland offers objects by name. A program asks for the list of names, called the registry, then for the
    # *seat*, which is one user's pointer and keyboard, and then for the pointer of the seat. Each of these objects gets a table
    # of functions, one for each kind of event, in the order of Wayland's protocol. GLFW calls them while it waits for events.
    of_registry::NTuple{2, Ptr{Cvoid}}
    of_seat::NTuple{2, Ptr{Cvoid}}
    of_pointer::NTuple{9, Ptr{Cvoid}}
    of_frame::NTuple{1, Ptr{Cvoid}}
end
Wayland() = Wayland(WaylandFunctions(), C_NULL, C_NULL, false, 0, 0, 0, 0, false, false, (C_NULL, C_NULL), (C_NULL, C_NULL), ntuple(_ -> C_NULL, Val(9)), (C_NULL,))

wayland_of(app::At{App}) = At{Wayland}(app.wayland)
# `table` is the address of one of the tables.
listen!(functions::At{WaylandFunctions}, object::Ptr{Cvoid}, table::Address) =
    (ccall(there(functions.wl_proxy_add_listener), Cint, (Ptr{Cvoid}, Address, Ptr{Cvoid}), object, table, C_NULL); nothing)
version(functions::At{WaylandFunctions}, object::Ptr{Cvoid}) = ccall(there(functions.wl_proxy_get_version), UInt32, (Ptr{Cvoid},), object)
const OF_REGISTRY, OF_SEAT, OF_POINTER, OF_FRAME = (Int(fieldoffset(Wayland, Base.fieldindex(Wayland, name))) for name in (:of_registry, :of_seat, :of_pointer, :of_frame))

# Version 5 of the seat has the events above; later versions replace the steps of a wheel.
const SEAT_VERSION = UInt32(5)
# The numbers of requests in Wayland's protocol.
const GET_REGISTRY, BIND, GET_POINTER, RELEASE, SURFACE_FRAME = UInt32(1), UInt32(0), UInt32(0), UInt32(1), UInt32(3)
# Whether to free an object after its last request.
const DESTROY = UInt32(1)
const HAS_POINTER = 0x00000001
const FROM_FINGERS = 0x00000001

# Get the objects above, once.
function listen_to_wayland!(app::At{App})
    app.wayland == 0 || return nothing
    library = @ccall libdl.dlopen(Ptr{Cvoid}(place_of(t"libwayland-client.so.0\0"))::Ptr{Cvoid}, Cint(2)::Cint)::Ptr{Cvoid}
    library == C_NULL && return nothing
    wayland = new!(app.own, Wayland())
    app.wayland, functions = address(wayland), wayland.functions
    load_functions!(functions, library)
    wayland.of_registry = (@exported(viewer_on_object), @exported(viewer_on_lost_object))
    wayland.of_seat = (@exported(viewer_on_seat), @exported(viewer_on_seat_name))
    wayland.of_pointer = (@exported(viewer_on_scroll_enter), @exported(viewer_on_scroll_leave), @exported(viewer_on_scroll_move), @exported(viewer_on_scroll_button),
        @exported(viewer_on_scroll), @exported(viewer_on_scroll_complete), @exported(viewer_on_scroll_source), @exported(viewer_on_scroll_stop), @exported(viewer_on_scroll_step))
    wayland.of_frame = (@exported(viewer_on_frame),)
    app.reads_scrolls = true
    display = @glfw app.glfw.glfwGetWaylandDisplay()::Ptr{Cvoid}
    registry = @ccall $(there(functions.wl_proxy_marshal_flags))(display::Ptr{Cvoid}, GET_REGISTRY::UInt32, functions.wl_registry_interface::Ptr{Cvoid},
        version(functions, display)::UInt32, 0x00000000::UInt32; C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    listen!(functions, registry, after(address(wayland), OF_REGISTRY))
    return nothing
end

function viewer_on_object(_::Ptr{Cvoid}, registry::Ptr{Cvoid}, name::UInt32, kind::Address, offered::UInt32)
    wayland = wayland_of(the_app())
    is_text(kind, t"wl_seat\0") && offered >= SEAT_VERSION || return nothing
    functions = wayland.functions
    seat = @ccall $(there(functions.wl_proxy_marshal_flags))(registry::Ptr{Cvoid}, BIND::UInt32, functions.wl_seat_interface::Ptr{Cvoid}, SEAT_VERSION::UInt32, 0x00000000::UInt32;
        name::UInt32, kind::Address, SEAT_VERSION::UInt32, C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    return listen!(functions, seat, after(address(wayland), OF_SEAT))
end
function is_text(place::Address, ::Letters{Bytes}) where {Bytes}
    for i in 1:length(Bytes)
        load(UInt8, after(place, i - 1)) == Bytes[i] || return false
    end
    return true
end
viewer_on_lost_object(_::Ptr{Cvoid}, registry::Ptr{Cvoid}, name::UInt32) = nothing
function viewer_on_seat(_::Ptr{Cvoid}, seat::Ptr{Cvoid}, has::UInt32)
    wayland = wayland_of(the_app())
    functions = wayland.functions
    ## A pointer works until its last device is taken away, so a device that comes back needs a new one.
    if has & HAS_POINTER == 0
        wayland.pointer == C_NULL || @ccall $(there(functions.wl_proxy_marshal_flags))(wayland.pointer::Ptr{Cvoid}, RELEASE::UInt32, C_NULL::Ptr{Cvoid}, SEAT_VERSION::UInt32, DESTROY::UInt32)::Ptr{Cvoid}
        wayland.pointer, wayland.surface, wayland.scrolling = C_NULL, C_NULL, false
        return nothing
    end
    wayland.pointer == C_NULL || return nothing
    wayland.pointer = @ccall $(there(functions.wl_proxy_marshal_flags))(seat::Ptr{Cvoid}, GET_POINTER::UInt32, functions.wl_pointer_interface::Ptr{Cvoid}, version(functions, seat)::UInt32, 0x00000000::UInt32;
        C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    return listen!(functions, wayland.pointer, after(address(wayland), OF_POINTER))
end
viewer_on_seat_name(_::Ptr{Cvoid}, seat::Ptr{Cvoid}, name::Address) = nothing

viewer_on_scroll_enter(_::Ptr{Cvoid}, pointer::Ptr{Cvoid}, serial::UInt32, surface::Ptr{Cvoid}, x::Int32, y::Int32) = (wayland_of(the_app()).surface = surface; nothing)
viewer_on_scroll_leave(_::Ptr{Cvoid}, pointer::Ptr{Cvoid}, serial::UInt32, surface::Ptr{Cvoid}) = (wayland_of(the_app()).surface = C_NULL; nothing)
viewer_on_scroll_move(_::Ptr{Cvoid}, pointer::Ptr{Cvoid}, time::UInt32, x::Int32, y::Int32) = nothing
viewer_on_scroll_button(_::Ptr{Cvoid}, pointer::Ptr{Cvoid}, serial::UInt32, time::UInt32, button::UInt32, state::UInt32) = nothing
# Axis 0 counts down and axis 1 to the right, in 256ths of a point.
function viewer_on_scroll(_::Ptr{Cvoid}, pointer::Ptr{Cvoid}, time::UInt32, axis::UInt32, amount::Int32)
    wayland = wayland_of(the_app())
    axis == 0x00000000 ? (wayland.y -= amount / 256) : (wayland.x -= amount / 256)
    return nothing
end
function viewer_on_scroll_step(_::Ptr{Cvoid}, pointer::Ptr{Cvoid}, axis::UInt32, steps::Int32)
    wayland = wayland_of(the_app())
    axis == 0x00000000 ? (wayland.steps_y -= Float64(steps)) : (wayland.steps_x -= Float64(steps))
    return nothing
end
viewer_on_scroll_source(_::Ptr{Cvoid}, pointer::Ptr{Cvoid}, source::UInt32) = (wayland_of(the_app()).fingers = source == FROM_FINGERS; nothing)
viewer_on_scroll_stop(_::Ptr{Cvoid}, pointer::Ptr{Cvoid}, time::UInt32, axis::UInt32) = (wayland_of(the_app()).stopped = true; nothing)
function viewer_on_scroll_complete(_::Ptr{Cvoid}, pointer::Ptr{Cvoid})
    app = the_app()
    wayland = wayland_of(app)
    for place in app.windows
        window = At{Window}(place)
        native_window(app, window.handle) == wayland.surface || continue
        if wayland.x != 0 || wayland.y != 0
            if wayland.fingers
                note!(window, Event(SCROLLED, wayland.scrolling ? CONTINUED : STARTED, wayland.x, wayland.y))
                wayland.scrolling = true
            elseif wayland.steps_x == 0 && wayland.steps_y == 0
                ## A device other than fingers and a wheel gives no steps: 10 points count as one, as in GLFW.
                note!(window, Event(SCROLLED, WHEEL, wayland.x / 10, wayland.y / 10))
            else
                note!(window, Event(SCROLLED, WHEEL, wayland.steps_x, wayland.steps_y))
            end
        end
        wayland.stopped && wayland.scrolling && note!(window, Event(SCROLLED, ENDED))
    end
    wayland.stopped && (wayland.scrolling = false)
    wayland.fingers, wayland.stopped = false, false
    wayland.x, wayland.y, wayland.steps_x, wayland.steps_y = 0.0, 0.0, 0.0, 0.0
    return nothing
end

# Ask Wayland to tell when the frame after the one that the window is about to show is due.
function expect_frame!(window::At{Window})
    app = window.app
    (app.wayland != 0 && window.next_frame == C_NULL) || return nothing
    functions = wayland_of(app).functions
    surface = native_window(app, window.handle)
    window.next_frame = @ccall $(there(functions.wl_proxy_marshal_flags))(surface::Ptr{Cvoid}, SURFACE_FRAME::UInt32, functions.wl_callback_interface::Ptr{Cvoid}, version(functions, surface)::UInt32, 0x00000000::UInt32;
        C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    return listen!(functions, window.next_frame, after(app.wayland, OF_FRAME))
end
function viewer_on_frame(_::Ptr{Cvoid}, request::Ptr{Cvoid}, time::UInt32)
    app = the_app()
    for window in app.windows
        At{Window}(window).next_frame == request && forget_frame!(At{Window}(window))
    end
    return tell_program(app)
end
function forget_frame!(window::At{Window})
    request = window.next_frame
    request == C_NULL && return nothing
    functions = wayland_of(window.app).functions
    window.next_frame = C_NULL
    ccall(there(functions.wl_proxy_destroy), Cvoid, (Ptr{Cvoid},), request)
    return nothing
end

const CALLED_BY_WAYLAND = [
    (viewer_on_object, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Address, UInt32)), (viewer_on_lost_object, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32)),
    (viewer_on_seat, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32)), (viewer_on_seat_name, (Ptr{Cvoid}, Ptr{Cvoid}, Address)),
    (viewer_on_scroll_enter, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Ptr{Cvoid}, Int32, Int32)), (viewer_on_scroll_leave, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Ptr{Cvoid})),
    (viewer_on_scroll_move, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Int32, Int32)), (viewer_on_scroll_button, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32, UInt32, UInt32)),
    (viewer_on_scroll, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32, Int32)), (viewer_on_scroll_complete, (Ptr{Cvoid}, Ptr{Cvoid})),
    (viewer_on_scroll_source, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32)), (viewer_on_scroll_stop, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32)),
    (viewer_on_scroll_step, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Int32)), (viewer_on_frame, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32)),
]

else
    ## Other systems need none of it.
    listen_to_wayland!(::At{App}) = nothing
    expect_frame!(::At{Window}) = nothing
    forget_frame!(::At{Window}) = nothing
    const CALLED_BY_WAYLAND = []
end
