# # Scrolling with X11
#
# X11, the older window system of Linux, knows a scroll in two forms: as a press of the buttons 4 to 7, one for each whole step
# of a wheel, and as a movement along an axis of the device, in fractions of a step. GLFW reads only the buttons. So a second
# connection to X11 listens to the axes, and to the buttons of devices without such axes:
#
#     touchpad ──▶ moves 0.07 steps along its axis ──▶ `Scrolled(0, 0.07, :wheel)`
#              └─▶ presses button 4 after each whole step, marked as emulated ──▶ left out
#     old mouse ──▶ presses button 4 ──▶ `Scrolled(0, 1, :wheel)`
#
# X11 doesn't tell when the fingers leave the touchpad.

# An axis along which a device scrolls: its number, its direction, and how far a step of a wheel moves it.
struct ScrollAxis
    number::Int
    vertical::Bool
    step::Float64
end
struct X11Scrolls
    display::Ptr{Cvoid}
    # The number of the extension of X11 for devices, which marks its events.
    extension::Cint
    axes::Dict{Cint, Vector{ScrollAxis}}
    # Tells that Julia has read the events so far.
    read::Base.Event
end
# The connection, or nothing if this X11 has no such extension.
const X11_SCROLLS = Ref{Union{Nothing, X11Scrolls}}(nothing)

# The structs and numbers of `XInput2.h`.
struct XDevice
    id::Cint
    name::Ptr{UInt8}
    use::Cint
    attachment::Cint
    enabled::Cint
    class_count::Cint
    classes::Ptr{Ptr{Cint}}
end
struct XScrollClass
    type::Cint
    source::Cint
    number::Cint
    direction::Cint
    step::Cdouble
    flags::Cint
end
struct XEventMask
    device::Cint
    length::Cint
    mask::Ptr{UInt8}
end
struct XCookie
    type::Cint
    serial::Culong
    sent::Cint
    display::Ptr{Cvoid}
    extension::Cint
    event::Cint
    cookie::Cuint
    data::Ptr{Cvoid}
end
struct XRawEvent
    type::Cint
    serial::Culong
    sent::Cint
    display::Ptr{Cvoid}
    extension::Cint
    event::Cint
    time::Culong
    device::Cint
    source::Cint
    detail::Cint
    flags::Cint
    mask_length::Cint
    mask::Ptr{UInt8}
    values::Ptr{Cdouble}
    raw_values::Ptr{Cdouble}
end
const EVERY_DEVICE, SCROLL_CLASS, VERTICAL, EMULATED = Cint(0), 3, 1, 1 << 16
const DEVICES_CHANGED, RAW_BUTTON, RAW_MOTION = 11, 15, 17
const GENERIC_EVENT = 35

function X11Scrolls()
    display = @ccall "libX11.so.6".XOpenDisplay(C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    display == C_NULL && return nothing
    extension, first_event, first_error = Ref{Cint}(), Ref{Cint}(), Ref{Cint}()
    found = @ccall "libX11.so.6".XQueryExtension(display::Ptr{Cvoid}, "XInputExtension"::Cstring, extension::Ref{Cint}, first_event::Ref{Cint}, first_error::Ref{Cint})::Cint
    major, minor = Ref{Cint}(2), Ref{Cint}(1)
    if found == 0 || @ccall("libXi.so.6".XIQueryVersion(display::Ptr{Cvoid}, major::Ref{Cint}, minor::Ref{Cint})::Cint) != 0
        @ccall "libX11.so.6".XCloseDisplay(display::Ptr{Cvoid})::Cint
        return nothing
    end
    ## Any program can listen to the raw events of all devices, whichever window they go to.
    mask = zeros(UInt8, 3)
    foreach(event -> mask[event >> 3 + 1] |= 1 << (event & 7), (DEVICES_CHANGED, RAW_BUTTON, RAW_MOTION))
    GC.@preserve mask begin
        root = @ccall "libX11.so.6".XDefaultRootWindow(display::Ptr{Cvoid})::Culong
        @ccall "libXi.so.6".XISelectEvents(display::Ptr{Cvoid}, root::Culong, Ref(XEventMask(EVERY_DEVICE, length(mask), pointer(mask)))::Ref{XEventMask}, 1::Cint)::Cint
        @ccall "libX11.so.6".XFlush(display::Ptr{Cvoid})::Cint
    end
    scrolls = X11Scrolls(display, extension[], Dict{Cint, Vector{ScrollAxis}}(), Base.Event(true))
    find_axes!(scrolls)
    errormonitor(Threads.@spawn wake_at_events(scrolls))
    return scrolls
end

# Every event comes from a device and again from the pointer that it moves, so only the devices count.
const POINTER_DEVICES = (3, 5)
function find_axes!(scrolls::X11Scrolls)
    empty!(scrolls.axes)
    count = Ref{Cint}()
    devices = @ccall "libXi.so.6".XIQueryDevice(scrolls.display::Ptr{Cvoid}, EVERY_DEVICE::Cint, count::Ref{Cint})::Ptr{XDevice}
    devices == C_NULL && return
    for i in 1:count[]
        device = unsafe_load(devices, i)
        device.use in POINTER_DEVICES || continue
        classes = [unsafe_load(device.classes, k) for k in 1:device.class_count]
        scrolling = [unsafe_load(Ptr{XScrollClass}(class)) for class in classes if unsafe_load(class) == SCROLL_CLASS]
        scrolls.axes[device.id] = [ScrollAxis(class.number, class.direction == VERTICAL, class.step) for class in scrolling]
    end
    @ccall "libXi.so.6".XIFreeDeviceInfo(devices::Ptr{XDevice})::Cvoid
    return
end

# A window at rest takes no input until Julia looks.
function wake_at_events(scrolls::X11Scrolls)
    socket = RawFD(@ccall "libX11.so.6".XConnectionNumber(scrolls.display::Ptr{Cvoid})::Cint)
    while true
        poll_fd(socket; readable = true)
        notify(LOOK)
        wait(scrolls.read)
    end
end

# Give the scrolls since the last call to the window under the pointer.
function read_scrolls!(scrolls::X11Scrolls)
    event = zeros(Culong, 24)
    x, y = 0.0, 0.0
    GC.@preserve event while @ccall("libX11.so.6".XPending(scrolls.display::Ptr{Cvoid})::Cint) > 0
        @ccall "libX11.so.6".XNextEvent(scrolls.display::Ptr{Cvoid}, pointer(event)::Ptr{Cvoid})::Cint
        cookie = Ptr{XCookie}(pointer(event))
        (unsafe_load(cookie).type == GENERIC_EVENT && unsafe_load(cookie).extension == scrolls.extension) || continue
        @ccall("libX11.so.6".XGetEventData(scrolls.display::Ptr{Cvoid}, cookie::Ptr{XCookie})::Cint) == 0 && continue
        (; data) = unsafe_load(cookie)
        if unsafe_load(cookie).event == DEVICES_CHANGED
            find_axes!(scrolls)
        else
            (x, y) = (x, y) .+ steps(scrolls, unsafe_load(Ptr{XRawEvent}(data)))
        end
        @ccall "libX11.so.6".XFreeEventData(scrolls.display::Ptr{Cvoid}, cookie::Ptr{XCookie})::Cvoid
    end
    notify(scrolls.read)
    (x, y) == (0, 0) && return
    for window in values(WINDOWS)
        window.is_hovered && note!(window, Scrolled(x, y, :wheel))
    end
    return
end

# How many steps to the left and up an event scrolls. The axes count to the right and down.
function steps(scrolls::X11Scrolls, event::XRawEvent)
    haskey(scrolls.axes, event.device) || return (0.0, 0.0)
    if event.event == RAW_BUTTON
        event.flags & EMULATED == 0 || return (0.0, 0.0)
        return event.detail == 4 ? (0.0, 1.0) : event.detail == 5 ? (0.0, -1.0) : event.detail == 6 ? (1.0, 0.0) : event.detail == 7 ? (-1.0, 0.0) : (0.0, 0.0)
    end
    x, y, place = 0.0, 0.0, 0
    ## `values` has a number only for each axis whose bit in `mask` is set.
    for number in 0:(8event.mask_length - 1)
        unsafe_load(event.mask, number >> 3 + 1) >> (number & 7) & 1 == 1 || continue
        place += 1
        for axis in scrolls.axes[event.device]
            axis.number == number || continue
            moved = unsafe_load(event.values, place) / axis.step
            axis.vertical ? (y -= moved) : (x -= moved)
        end
    end
    return (x, y)
end
