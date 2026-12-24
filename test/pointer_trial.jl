# What the user does with a window on macOS, from macOS to the figure. The other tests give the viewer its own events, such as `Pinched`.
# Here, macOS makes the events of the mouse, the touchpad and the keyboard, and they take the way of real ones:
#
#     event ──▶ queue of the program ──▶ AppKit ──▶ `scrolling.jl` or GLFW ──▶ viewer ──▶ Makie
#
# An event goes only into the queue of this program. So the pointer of the user stays where it is, and macOS asks for no permission.


using Test
using WgpuMakie
using WgpuMakie: Desktop
using WgpuMakie.Desktop: send, class, selector

const CORE_GRAPHICS = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
const Object = Ptr{Cvoid}
struct Place
    x::Float64
    y::Float64
end

# The numbers of AppKit for the kinds of events, and for a key that the user holds.
const LEFT_DOWN, LEFT_UP, LEFT_DRAGGED, KEY_DOWN, KEY_UP, MODIFIER = 1, 2, 6, 10, 11, 12
const HOLDS_CMD = 1 << 20
const CMD_KEY, A_KEY = 55, 0
# A number that an event has for each of these: its window, whether a scroll counts points, the phase of the fingers and of the movement
# after them, and for a pinch its kind, how much it grows, and its phase.
const WINDOW, IN_POINTS, FINGERS, MOVEMENT, GESTURE, GROWTH, GESTURE_PHASE = 51, 88, 99, 123, 110, 113, 132
const GESTURE_EVENT, ZOOM = 29, 8

eventually(condition) = timedwait(() -> condition()::Bool, 20; pollint = 0.02) === :ok
window_number(window) = send(Culong, window.native, "windowNumber") % Int
seconds() = @ccall(clock_gettime_nsec_np(8::Cint)::UInt64) / 1.0e9

# Put events in the queue of the program.
function post(events...)
    app = send(Object, class("NSApplication"), "sharedApplication")
    for event in events
        ccall(:objc_msgSend, Cvoid, (Object, Object, Object, Bool), app, selector("postEvent:atStart:"), event, false)
    end
    return
end

# Put one event after the other in the queue, `wait` seconds apart. Each event comes from a function, so that it is made when its turn comes. A timer of macOS does it, which also runs while AppKit follows the mouse.
const WAITING = Function[]
post_next(timer, _) = isempty(WAITING) ? stop(timer) : post(popfirst!(WAITING)())
stop(timer) = @ccall CFRunLoopTimerInvalidate(timer::Object)::Cvoid
function every(wait, events)
    append!(WAITING, events)
    timer = @ccall CFRunLoopTimerCreate(C_NULL::Object, (@ccall(CFAbsoluteTimeGetCurrent()::Float64) + wait)::Float64, wait::Float64, 0::Culong, 0::Clong,
        @cfunction(post_next, Cvoid, (Object, Object))::Object, C_NULL::Object)::Object
    modes = unsafe_load(cglobal(:kCFRunLoopCommonModes, Object))
    @ccall CFRunLoopAddTimer(@ccall(CFRunLoopGetMain()::Object)::Object, timer::Object, modes::Object)::Cvoid
    return timer
end

# The mouse at a place of the window, in points from its lower left corner.
mouse(window, kind, x, y; holds = 0) = ccall(:objc_msgSend, Object, (Object, Object, Culong, Place, Culong, Cdouble, Clong, Object, Clong, Clong, Cfloat), class("NSEvent"),
    selector("mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:"),
    kind, Place(x, y), holds, seconds(), window_number(window), C_NULL, 0, 1, 1)

function key(window, kind, code, letters = ""; holds = 0)
    text = ccall(:objc_msgSend, Object, (Object, Object, Cstring), class("NSString"), selector("stringWithUTF8String:"), letters)
    return ccall(:objc_msgSend, Object, (Object, Object, Culong, Place, Culong, Cdouble, Clong, Object, Object, Object, Bool, UInt16), class("NSEvent"),
        selector("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:"),
        kind, Place(0, 0), holds, seconds(), window_number(window), C_NULL, text, text, false, code)
end

# An event of the touchpad, which only Core Graphics can make.
function touch(window, event, numbers...)
    for (field, number) in (WINDOW => window_number(window), numbers...)
        number isa Integer ? (@ccall CORE_GRAPHICS.CGEventSetIntegerValueField(event::Object, field::UInt32, number::Int64)::Cvoid) :
            (@ccall CORE_GRAPHICS.CGEventSetDoubleValueField(event::Object, field::UInt32, number::Float64)::Cvoid)
    end
    made = send(Object, class("NSEvent"), "eventWithCGEvent:", event)
    @ccall CORE_GRAPHICS.CFRelease(event::Object)::Cvoid
    return made
end
scroll(window, points, fingers, movement) =
    touch(window, @ccall(CORE_GRAPHICS.CGEventCreateScrollWheelEvent2(C_NULL::Object, 0::UInt32, 1::UInt32, points::Int32, 0::Int32, 0::Int32)::Object),
        IN_POINTS => 1, FINGERS => fingers, MOVEMENT => movement)
function pinch(window, growth, phase)
    event = @ccall CORE_GRAPHICS.CGEventCreate(C_NULL::Object)::Object
    @ccall CORE_GRAPHICS.CGEventSetType(event::Object, GESTURE_EVENT::UInt32)::Cvoid
    return touch(window, event, GESTURE => ZOOM, GROWTH => growth, GESTURE_PHASE => phase)
end

app() = send(Object, class("NSApplication"), "sharedApplication")
state(window) = (key = send(Bool, window.native, "isKeyWindow"), active = send(Bool, app(), "isActive"))
WgpuMakie.activate!(; viewer = :julia)
function open_window()
    fig = Figure(size = (400, 300)); ax = Axis(fig[1, 1]); lines!(ax, 1:10)
    screen = display(WgpuMakie.Screen(), fig)
    seen = Any[]; t0 = time()
    note(name) = x -> push!(seen, (round(time() - t0; digits = 3), name, x))
    on(note(:at), events(fig).mouseposition; priority = 1000)
    on(note(:inside), events(fig).entered_window); on(note(:focus), events(fig).hasfocus)
    return fig, screen, seen, note
end
function attempt(name, fig, screen, seen, note; ready = () -> true)
    window = screen.window
    eventually(() -> window.is_drawn); timedwait(ready, 5; pollint = 0.01)
    before = state(window); empty!(seen); note(:post)(before)
    post(mouse(window, 5, 200, 150))
    sleep(1.0)
    came = any(s -> s[2] === :at && s[3] == (200, 150), seen)
    println("TRIAL ", ARGS[1], " ", name, " came=", came, " last=", events(fig).mouseposition[], " before=", before, " after=", state(window), " ", seen)
end
a = open_window(); attempt("first", a...)
b = open_window(); attempt("second", b...)
attempt("behind", a...)
attempt("again", b...)
close(a[2]); close(b[2])
c = open_window(); attempt("key", c...; ready = () -> state(c[2].window).key)
close(c[2])
