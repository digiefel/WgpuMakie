# # Scrolling with Wayland
#
# Wayland, the newer window system of Linux, tells what a scroll comes from and when the fingers leave the touchpad, but
# GLFW leaves both out. So a second pointer, on the connection that GLFW has opened, reads the scrolls:
#
#     fingers move on the touchpad ──▶ axis 12, frame      ──▶ `Scrolled(0, -12, :started)`, then `:moved`
#     fingers leave the touchpad   ──▶ axis_stop, frame    ──▶ `Scrolled(0, 0, :ended)`
#     one step of a wheel          ──▶ axis_discrete, frame ──▶ `Scrolled(0, -1, :wheel)`
#
# Wayland sends the parts of an event one by one, and then a *frame*, which says that the event is complete. Unlike macOS, it
# doesn't go on after a flick, so a program lets the contents glide on by itself.

# What the pointer has reported since the last frame, and the surface of the window that it is over.
mutable struct WaylandScrolls
    pointer::Ptr{Cvoid}
    surface::Ptr{Cvoid}
    fingers::Bool
    moved::NTuple{2, Float64}
    steps::NTuple{2, Float64}
    stopped::Bool
    # Whether the fingers have started a scroll that has not ended.
    scrolling::Bool
end
const WAYLAND_SCROLLS = WaylandScrolls(C_NULL, C_NULL, false, (0, 0), (0, 0), false, false)

# A connection to Wayland offers objects by name. A program asks for the list of names, called the registry, then for the
# *seat*, which is one user's pointer and keyboard, and then for the pointer of the seat. Each of these objects gets a table
# of functions, one for each kind of event, in the order of Wayland's protocol. `GLFW.PollEvents` calls them.
const WAYLAND = "libwayland-client.so.0"
interface(name) = Libdl.dlsym(Libdl.dlopen(WAYLAND), name)
listen!(object, functions) = @ccall WAYLAND.wl_proxy_add_listener(object::Ptr{Cvoid}, functions::Ptr{Ptr{Cvoid}}, C_NULL::Ptr{Cvoid})::Cint
version(object) = @ccall WAYLAND.wl_proxy_get_version(object::Ptr{Cvoid})::UInt32

# Version 5 of the seat has the events above; later versions replace the steps of a wheel.
const SEAT_VERSION = UInt32(5)
const GET_REGISTRY, BIND, GET_POINTER, RELEASE = UInt32(1), UInt32(0), UInt32(0), UInt32(1)
# Whether to free an object after its last request.
const DESTROY = UInt32(1)
const HAS_POINTER = 0x1
const FROM_FINGERS = 1

function found_object(_, registry, name, kind, offered)
    unsafe_string(kind) == "wl_seat" && offered >= SEAT_VERSION || return
    seat = @ccall WAYLAND.wl_proxy_marshal_flags(registry::Ptr{Cvoid}, BIND::UInt32, interface(:wl_seat_interface)::Ptr{Cvoid}, SEAT_VERSION::UInt32, 0::UInt32;
        name::UInt32, kind::Ptr{UInt8}, SEAT_VERSION::UInt32, C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    listen!(seat, SEAT_EVENTS)
    return
end
lost_object(_, registry, name) = nothing
function changed_seat(_, seat, has)
    ## A pointer works until its last device is taken away, so a device that comes back needs a new one.
    if has & HAS_POINTER == 0
        WAYLAND_SCROLLS.pointer == C_NULL || @ccall WAYLAND.wl_proxy_marshal_flags(WAYLAND_SCROLLS.pointer::Ptr{Cvoid}, RELEASE::UInt32, C_NULL::Ptr{Cvoid}, SEAT_VERSION::UInt32, DESTROY::UInt32)::Ptr{Cvoid}
        WAYLAND_SCROLLS.pointer, WAYLAND_SCROLLS.surface, WAYLAND_SCROLLS.scrolling = C_NULL, C_NULL, false
        return
    end
    WAYLAND_SCROLLS.pointer == C_NULL || return
    WAYLAND_SCROLLS.pointer = @ccall WAYLAND.wl_proxy_marshal_flags(seat::Ptr{Cvoid}, GET_POINTER::UInt32, interface(:wl_pointer_interface)::Ptr{Cvoid}, version(seat)::UInt32, 0::UInt32;
        C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    listen!(WAYLAND_SCROLLS.pointer, POINTER_EVENTS)
    return
end
named_seat(_, seat, name) = nothing

entered(_, pointer, serial, surface, x, y) = (WAYLAND_SCROLLS.surface = surface; nothing)
left(_, pointer, serial, surface) = (WAYLAND_SCROLLS.surface = C_NULL; nothing)
moved(_, pointer, time, x, y) = nothing
pressed(_, pointer, serial, time, button, state) = nothing
# Axis 0 counts down and axis 1 to the right, in 256ths of a point.
along(axis, amount) = axis == 0 ? (0.0, -Float64(amount)) : (-Float64(amount), 0.0)
scrolled(_, pointer, time, axis, amount) = (WAYLAND_SCROLLS.moved = WAYLAND_SCROLLS.moved .+ along(axis, amount / 256); nothing)
stepped(_, pointer, axis, steps) = (WAYLAND_SCROLLS.steps = WAYLAND_SCROLLS.steps .+ along(axis, steps); nothing)
came_from(_, pointer, source) = (WAYLAND_SCROLLS.fingers = source == FROM_FINGERS; nothing)
stopped(_, pointer, time, axis) = (WAYLAND_SCROLLS.stopped = true; nothing)
function completed(_, pointer)
    (; surface, fingers, moved, steps, stopped, scrolling) = WAYLAND_SCROLLS
    window = nothing
    for candidate in values(WINDOWS)
        (@ccall libglfw.glfwGetWaylandWindow(candidate.handle::GLFW.Window)::Ptr{Cvoid}) == surface && (window = candidate)
    end
    if !isnothing(window)
        if moved != (0, 0)
            ## A device other than fingers and a wheel gives no steps: 10 points count as one, as in GLFW.
            fingers ? push!(window.events, Scrolled(moved..., scrolling ? :moved : :started)) :
                push!(window.events, Scrolled((steps == (0, 0) ? moved ./ 10 : steps)..., :wheel))
            fingers && (WAYLAND_SCROLLS.scrolling = true)
        end
        if stopped && WAYLAND_SCROLLS.scrolling
            push!(window.events, Scrolled(0, 0, :ended))
        end
    end
    stopped && (WAYLAND_SCROLLS.scrolling = false)
    WAYLAND_SCROLLS.fingers, WAYLAND_SCROLLS.moved, WAYLAND_SCROLLS.steps, WAYLAND_SCROLLS.stopped = false, (0, 0), (0, 0), false
    return
end

# The tables of functions. Their pointers are valid only in the running Julia, so `listen_to_wayland!` fills them.
const REGISTRY_EVENTS, SEAT_EVENTS, POINTER_EVENTS = Ptr{Cvoid}[], Ptr{Cvoid}[], Ptr{Cvoid}[]

function listen_to_wayland!()
    isempty(REGISTRY_EVENTS) || return
    append!(REGISTRY_EVENTS, (@cfunction(found_object, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Ptr{UInt8}, UInt32)), @cfunction(lost_object, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32))))
    append!(SEAT_EVENTS, (@cfunction(changed_seat, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32)), @cfunction(named_seat, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{UInt8}))))
    append!(POINTER_EVENTS, (
        @cfunction(entered, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Ptr{Cvoid}, Int32, Int32)),
        @cfunction(left, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Ptr{Cvoid})),
        @cfunction(moved, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Int32, Int32)),
        @cfunction(pressed, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32, UInt32, UInt32)),
        @cfunction(scrolled, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32, Int32)),
        @cfunction(completed, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid})),
        @cfunction(came_from, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32)),
        @cfunction(stopped, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32)),
        @cfunction(stepped, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Int32)),
    ))
    display = @ccall libglfw.glfwGetWaylandDisplay()::Ptr{Cvoid}
    registry = @ccall WAYLAND.wl_proxy_marshal_flags(display::Ptr{Cvoid}, GET_REGISTRY::UInt32, interface(:wl_registry_interface)::Ptr{Cvoid}, version(display)::UInt32, 0::UInt32;
        C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    listen!(registry, REGISTRY_EVENTS)
    return
end
