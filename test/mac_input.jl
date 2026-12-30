# What the user does with a window on macOS, from macOS to the figure. The other tests give the viewer its own events, such as `Pinched`.
# Here, macOS makes the events of the mouse, the touchpad and the keyboard, and they take the way of real ones:
#
#     event ──▶ queue of the program ──▶ AppKit ──▶ `scrolling.jl` or GLFW ──▶ viewer ──▶ Makie
#
# An event goes only into the queue of this program. So the pointer of the user stays where it is, and macOS asks for no permission.
module MacInput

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
const LEFT_DOWN, LEFT_UP, MOVED, LEFT_DRAGGED, KEY_DOWN, KEY_UP, MODIFIER = 1, 2, 5, 6, 10, 11, 12
const HOLDS_CMD, HOLDS_OPTION = 1 << 20, 1 << 19
const CMD_KEY, A_KEY, E_KEY, ENTER_KEY = 55, 0, 14, 36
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

# The pointer moves to the middle of the axis. After a window opens, macOS may send the place of the user's real pointer at any moment, and the
# figure then has that one. So the test moves the pointer again right before each gesture.
to_axis(window) = mouse(window, MOVED, 200, 150)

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

@testset "What the user does with a window on macOS reaches the figure" begin
    WgpuMakie.activate!()
    fig = Figure(size = (400, 300))
    ax = Axis(fig[1, 1])
    lines!(ax, 1:10)
    screen = display(WgpuMakie.Screen(), fig)
    window = screen.window
    @test eventually(() -> window.is_drawn)
    start = ax.finallimits[]
    width() = widths(ax.finallimits[])[1]
    @test eventually(() -> (post(to_axis(window)); events(fig).mouseposition[] == (200, 150)))

    @testset "a scroll zooms, and runs out after the fingers leave" begin
        phases = Symbol[]
        watch = on(_ -> push!(phases, screen.services.fingers().phase), events(fig).scroll; priority = 100)
        post(to_axis(window), (scroll(window, 5, phases...) for phases in ((1, 0), (2, 0), (4, 0), (0, 1), (0, 2), (0, 3)))...)
        @test eventually(() -> length(phases) == 6)
        @test phases == [:started, :moved, :ended, :started, :moved, :ended]
        @test width() < widths(start)[1]
        off(watch)
    end

    @testset "two fingers that move apart zoom in" begin
        before = width()
        post(to_axis(window), pinch(window, 0.25, 1), pinch(window, 0.25, 2), pinch(window, 0.0, 4))
        @test eventually(() -> width() < 0.8 * before)
    end

    @testset "a click with Cmd shows the whole axis again" begin
        post(to_axis(window), key(window, MODIFIER, CMD_KEY; holds = HOLDS_CMD), mouse(window, LEFT_DOWN, 200, 150; holds = HOLDS_CMD),
            mouse(window, LEFT_UP, 200, 150; holds = HOLDS_CMD), key(window, MODIFIER, CMD_KEY))
        @test eventually(() -> ax.finallimits[] == start)
        @test eventually(() -> isempty(events(fig).keyboardstate))
    end

    @testset "a key types its letter" begin
        typed = Char[]
        watch = on(letter -> push!(typed, letter), events(fig).unicode_input)
        post(key(window, KEY_DOWN, A_KEY, "a"), key(window, KEY_UP, A_KEY, "a"))
        @test eventually(() -> typed == ['a'])
        off(watch)
    end

    @testset "a text field takes a letter of two keys, and the list of the system opens at its cursor" begin
        field = Figure(size = (400, 300))
        box = Textbox(field[1, 1]; width = 200)
        display(screen, field)
        @test eventually(() -> (post(mouse(window, MOVED, 150, 150), to_axis(window), mouse(window, LEFT_DOWN, 200, 150), mouse(window, LEFT_UP, 200, 150)); sleep(0.1); !isnothing(window.cursor)))
        view = send(Object, window.native, "contentView")
        app = send(Object, class("NSApplication"), "sharedApplication")
        text_of(object) = object == C_NULL ? "null" : unsafe_string(Ptr{UInt8}(send(Object, send(Object, object, "description"), "UTF8String")))
        function state(label)
            context = send(Object, view, "inputContext")
            println("STATE ", label, ": active ", send(Bool, app, "isActive"), " key ", send(Bool, window.native, "isKeyWindow"), " first responder is view ", send(Object, window.native, "firstResponder") == view,
                " context ", context != C_NULL, " source ", text_of(context == C_NULL ? C_NULL : send(Object, context, "selectedKeyboardInputSource")), " marked ", send(Bool, view, "hasMarkedText"),
                " cursor ", window.cursor, " composed ", repr(window.composed), " shown ", isnothing(screen.composition) ? nothing : repr(screen.composition.text),
                " typed ", repr(box.displayed_string[]), " focused ", box.focused[], " mouse ", events(field).mouseposition[], " list ", list())
        end
        ## AppKit asks this for the place of its list.
        list() = ccall(:objc_msgSend, Desktop.NativeRect, (Object, Object, Desktop.NativeRange, Object), view, selector("firstRectForCharacterRange:actualRange:"), Desktop.NativeRange(0, 0), C_NULL)
        state("clicked")
        letters_of(event) = text_of(send(Object, event, "characters"))
        ## Events that macOS makes from the key alone, with the letters of the layout.
        function made(kind, code, flags)
            event = @ccall CORE_GRAPHICS.CGEventCreateKeyboardEvent(C_NULL::Object, code::UInt16, (kind == KEY_DOWN)::Bool)::Object
            @ccall CORE_GRAPHICS.CGEventSetFlags(event::Object, flags::UInt64)::Cvoid
            return touch(window, event)
        end
        empty() = (for _ in 1:6; post(key(window, KEY_DOWN, 51, "\x7f"), key(window, KEY_UP, 51, "\x7f")); end; sleep(1))
        for name in ("made by macOS", "with letters")
            press(code, letters; holds = 0) = for kind in (KEY_DOWN, KEY_UP)
                event = name == "with letters" ? key(window, kind, code, letters; holds) : made(kind, code, holds)
                kind == KEY_DOWN && println("STATE   key ", code, " has letters ", repr(letters_of(event)))
                post(event)
                sleep(0.5)
            end
            press(E_KEY, ""; holds = HOLDS_OPTION); state("$name: option+e")
            press(E_KEY, "é"); state("$name: e")
            press(E_KEY, ""; holds = HOLDS_OPTION); state("$name: option+e again")
            press(ENTER_KEY, "\r"); state("$name: enter")
            box.focused[] || (Makie.focus!(box); sleep(0.5)); empty(); state("$name: deleted")
        end
        before = list()
        post(key(window, KEY_DOWN, E_KEY; holds = HOLDS_OPTION), key(window, KEY_UP, E_KEY; holds = HOLDS_OPTION))
        @test eventually(() -> !isnothing(screen.composition) && screen.composition.text == "´")
        post(key(window, KEY_DOWN, E_KEY, "é"), key(window, KEY_UP, E_KEY, "é"))
        @test eventually(() -> box.displayed_string[] == "é" && isempty(screen.composition.text))
        @test list().x > before.x > 0
        ## Enter takes the word that the user composes, and leaves the text field open.
        post(key(window, KEY_DOWN, E_KEY; holds = HOLDS_OPTION), key(window, KEY_UP, E_KEY; holds = HOLDS_OPTION), key(window, KEY_DOWN, ENTER_KEY, "\r"), key(window, KEY_UP, ENTER_KEY, "\r"))
        @test eventually(() -> startswith(box.displayed_string[], "é´") && isempty(screen.composition.text))
        @test box.focused[]
        display(screen, fig)
    end

    @testset "the figure follows the edge of the window while the user drags it" begin
        ## AppKit keeps Julia's main thread until the user lets go, so a timer of macOS moves the mouse meanwhile.
        sizes, resized = Set{NTuple{2, Int}}(), window.resized
        window.resized = () -> (push!(sizes, size(window)); resized())
        post(mouse(window, LEFT_DOWN, 399, 100))
        moves = every(0.05, [(() -> mouse(window, LEFT_DRAGGED, x, 100) for x in 409:10:499)..., () -> mouse(window, LEFT_UP, 499, 100)])
        @test eventually(() -> size(fig.scene) == (500, 300) && window.is_drawn)
        @test length(sizes) > 5
        stop(moves)
        window.resized = resized
    end
    close(screen)
end

end
