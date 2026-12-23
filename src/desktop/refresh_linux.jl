# # The refresh of a screen on Linux
#
# With X11, each window has a connection of its own to X11, which tells about the refreshes of its screen and whether other
# windows cover it. With Wayland, the program asks before it shows a frame to be told when the next one is due. Wayland tells
# nothing while the user can't see the window, so a frame then waits until they can.

using FileWatching: poll_fd

abstract type ScreenClock end
function ScreenClock(handle::GLFW.Window, rate)
    GLFW.GetPlatform() == GLFW.PLATFORM_WAYLAND && return WaylandClock(GLFW.GetWaylandWindow(handle), rate, Base.Event(true), false, false)
    return X11Clock(GLFW.GetX11Window(handle), rate)
end

# ## X11

const XCB, XCB_PRESENT = "libxcb.so.1", "libxcb-present.so.0"
mutable struct X11Clock <: ScreenClock
    const window::UInt32
    const rate::Int
    # The connection, and its queue for the events of the extension Present. Both are null if X11 lacks the extension.
    const connection::Ptr{Cvoid}
    const refreshes::Ptr{Cvoid}
    const socket::RawFD
    seen::Bool
end

# Changes of what covers the window, and of the window itself: whether it is there at all.
const COMPLETED, VISIBILITY_CHANGES, WINDOW_CHANGES = 0x02, 0x00010000, 0x00020000
const EVENT_MASK = 0x0800
function X11Clock(window::Integer, rate)
    without = X11Clock(window, rate, C_NULL, C_NULL, RawFD(-1), true)
    present = Libdl.dlopen(XCB_PRESENT; throw_error = false)
    isnothing(present) && return without
    connection = @ccall XCB.xcb_connect(C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    extension = @ccall XCB.xcb_get_extension_data(connection::Ptr{Cvoid}, Libdl.dlsym(present, :xcb_present_id)::Ptr{Cvoid})::Ptr{UInt8}
    ## The byte after the length of the answer says whether X11 has the extension.
    if extension == C_NULL || unsafe_load(extension, 9) == 0
        @ccall XCB.xcb_disconnect(connection::Ptr{Cvoid})::Cvoid
        return without
    end
    listener = @ccall XCB.xcb_generate_id(connection::Ptr{Cvoid})::UInt32
    @ccall XCB_PRESENT.xcb_present_select_input(connection::Ptr{Cvoid}, listener::UInt32, window::UInt32, COMPLETED::UInt32)::Cuint
    refreshes = @ccall XCB.xcb_register_for_special_xge(connection::Ptr{Cvoid}, Libdl.dlsym(present, :xcb_present_id)::Ptr{Cvoid}, listener::UInt32, C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    @ccall XCB.xcb_change_window_attributes(connection::Ptr{Cvoid}, window::UInt32, EVENT_MASK::UInt32, Ref(VISIBILITY_CHANGES | WINDOW_CHANGES)::Ref{UInt32})::Cuint
    @ccall XCB.xcb_flush(connection::Ptr{Cvoid})::Cint
    socket = RawFD(@ccall XCB.xcb_get_file_descriptor(connection::Ptr{Cvoid})::Cint)
    return X11Clock(window, rate, connection, refreshes, socket, true)
end

function wait_for_refresh(clock::X11Clock)
    clock.connection == C_NULL && return sleep(1 / clock.rate)
    ## Ask for the next refresh, whatever its number.
    @ccall XCB_PRESENT.xcb_present_notify_msc(clock.connection::Ptr{Cvoid}, clock.window::UInt32, 0::UInt32, 0::UInt64, 1::UInt64, 0::UInt64)::Cuint
    @ccall XCB.xcb_flush(clock.connection::Ptr{Cvoid})::Cint
    ## A screen that is switched off may never refresh.
    last = time() + LONGEST_WAIT
    while time() < last
        event = @ccall XCB.xcb_poll_for_special_event(clock.connection::Ptr{Cvoid}, clock.refreshes::Ptr{Cvoid})::Ptr{UInt8}
        event == C_NULL || return Libc.free(event)
        poll_fd(clock.socket, LONGEST_WAIT; readable = true)
    end
    return
end
const LONGEST_WAIT = 0.1

const VISIBILITY_CHANGED, HIDDEN, COVERED = 15, 18, 2
function is_seen(clock::X11Clock)
    clock.connection == C_NULL && return true
    while true
        event = @ccall XCB.xcb_poll_for_event(clock.connection::Ptr{Cvoid})::Ptr{UInt8}
        event == C_NULL && return clock.seen
        ## The first byte is the kind of the event, and the ninth how much of the window the user sees.
        kind = unsafe_load(event) & 0x7f
        kind == VISIBILITY_CHANGED && (clock.seen = unsafe_load(event, 9) != COVERED)
        kind == HIDDEN && (clock.seen = false)
        Libc.free(event)
    end
end
function Base.close(clock::X11Clock)
    clock.connection == C_NULL && return
    @ccall XCB.xcb_unregister_for_special_event(clock.connection::Ptr{Cvoid}, clock.refreshes::Ptr{Cvoid})::Cvoid
    @ccall XCB.xcb_disconnect(clock.connection::Ptr{Cvoid})::Cvoid
    return
end

# ## Wayland

mutable struct WaylandClock <: ScreenClock
    const surface::Ptr{Cvoid}
    const rate::Int
    # Wayland has told that the next frame is due.
    const due::Base.Event
    # Whether it still has to tell, and whether the window has closed.
    waits::Bool
    stopped::Bool
end
# The clocks by the number that Wayland gives a request.
const WAITING_CLOCKS = Dict{Ptr{Cvoid}, WaylandClock}()

# Wayland tells that the next frame is due.
function frame_is_due(_, request, _)::Cvoid
    clock = pop!(WAITING_CLOCKS, request)
    @ccall WAYLAND.wl_proxy_destroy(request::Ptr{Cvoid})::Cvoid
    clock.waits = false
    notify(clock.due)
    return
end

# Ask Wayland to tell when the frame after the one that `wgpuSurfacePresent` is about to show is due.
function expect_frame!(clock::WaylandClock)
    clock.waits && return
    request = @ccall WAYLAND.wl_proxy_marshal_flags(clock.surface::Ptr{Cvoid}, SURFACE_FRAME::UInt32, interface(:wl_callback_interface)::Ptr{Cvoid}, version(clock.surface)::UInt32, 0::UInt32;
        C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    isempty(CALLBACK_EVENTS) && push!(CALLBACK_EVENTS, @cfunction(frame_is_due, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32)))
    WAITING_CLOCKS[request] = clock
    clock.waits = true
    listen!(request, CALLBACK_EVENTS)
    return
end
const SURFACE_FRAME = UInt32(3)
const CALLBACK_EVENTS = Ptr{Cvoid}[]

# While nothing changes, the window shows no frame, and Wayland has nothing to tell.
function wait_for_refresh(clock::WaylandClock)
    clock.waits || sleep(1 / clock.rate)
    while clock.waits && !clock.stopped
        wait(clock.due)
    end
    return
end
is_seen(::WaylandClock) = true
stop!(clock::WaylandClock) = (clock.stopped = true; notify(clock.due); nothing)
Base.close(::WaylandClock) = nothing
