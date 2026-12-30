# # When a window draws
#
# A screen shows a new frame many times a second, for example 120, and each time is a *refresh*. A window draws at most once
# for each refresh of the screen that it is on, and only if something changed:
#
#     screen refreshes ──▶ `follow_screen` ──▶ Julia's main thread: input, then what changed in the figure
#                                                      │ something changed
#                                                      ▼
#                                              viewer's thread: draws the frame for the next refresh
#
# Two windows on two screens each follow their own. If a window is minimized or covered by others, it follows no screen, and
# its figure waits until the user can see it again. Meanwhile Makie gives the figure no ticks, so an animation that runs on
# `events(fig).tick` pauses.
#
# Each system tells in its own way when a screen refreshes and whether the user sees a window:
#
#     system   refresh                                         the user can't see the window
#     ───────  ──────────────────────────────────────────────  ─────────────────────────────────────────────────────
#     macOS    a display link of Core Video                    the window's occlusion state
#     Windows  D3DKMTWaitForVerticalBlankEvent                 cloaked, or other windows cover all of it
#     X11      the extension Present                           it is fully obscured, which X11 knows only on a desktop
#                                                              without a compositor, the program that blends windows
#     Wayland  the callback for the frame drawn last           the callback doesn't come
#
# While nothing changes, the window *rests*: it stops following the screen until `end_rest!`, which an input of the user and a change of the
# figure call. `screen.jl` decides when a window rests.
#
# If a system tells nothing, for example on a computer without a real screen, a timer takes the place of the signal.
#
# `follow_screen` is a task for each window. A `ScreenClock` has what it needs from the system, with these functions:
#
#     wait_for_refresh(clock, window)    returns when the screen refreshes
#     is_seen(clock)                     whether the user can see some of the window
#     close(clock)

# How often to look whether the user can see a window again, in seconds.
const UNSEEN_PAUSE = 0.1
# How long to wait for a refresh, in seconds. A screen that is switched off may never refresh.
const LONGEST_WAIT = 0.1

# On macOS, only the main thread may ask about a window, and this task runs there.
function follow_screen(window)
    clock = window.clock
    try
        while isopen(window)
            window.seen = sees(clock, window)
            if @atomic window.rests
                rest(clock, window)
                window.rested = true
                ## The user may not see the window any more. If they do, what ended the rest shows at once, without the wait for a refresh.
                window.seen = isopen(window) && sees(clock, window)
            elseif window.seen
                wait_for_refresh(clock, window)
            else
                sleep(UNSEEN_PAUSE)
            end
            window.refreshed = window.seen
            notify(LOOK)
        end
    catch error
        @error "A window can't follow its screen" exception = (error, catch_backtrace())
        window.seen = true
        while isopen(window)
            sleep(1 / clock.rate)
            window.refreshed = true
            notify(LOOK)
        end
    finally
        close(clock)
        notify(LOOK)
    end
    return
end

sees(clock, window) = !window.is_minimized && is_seen(clock)

# Wait until something happens. The library says when the user does something.
rest(clock, window) = wait(window.woken)
# For a clock that waits for something else.
wake!(clock) = nothing
# For a clock that the system doesn't call on a thread of its own.
release_link!(clock) = nothing
"Follow the screen again, because something happened. Any thread can call it, at each change."
function end_rest!(window)
    (@atomicswap window.rests = false) || return
    notify(window.woken)
    wake!(window.clock)
    return
end

# Called when the library has news of the window, for a clock that waits for it.
notify_clock(clock) = nothing

# What `viewer_on_refresh` in `src/host/window.jl` keeps between two refreshes. macOS gives a program the user's input only when its main
# thread asks. So the library looks at each refresh whether macOS has counted new input, and wakes Julia if this input can be for the window.
struct InputWatch
    send::Ptr{Cvoid}
    signal::Ptr{Cvoid}
    count::Ptr{Cvoid}
    event::Ptr{Cvoid}
    pointer::Ptr{Cvoid}
    release::Ptr{Cvoid}
    rate::UInt32
    rests::UInt32
    left::Float64
    top::Float64
    right::Float64
    bottom::Float64
    is_focused::UInt32
    is_over::UInt32
    counted::UInt32
    counted_modifiers::UInt32
    looks::UInt32
    quiet::UInt32
end
InputWatch(send, signal, functions, rate) = InputWatch(send, signal, functions..., rate, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)

@static if Sys.isapple()
    function InputWatch(signal, rate)
        graphics = Libdl.dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
        names = (:CGEventSourceCounterForEventType, :CGEventCreate, :CGEventGetLocation)
        ## `dlsym` also finds the functions of the libraries that Core Graphics loads, such as `CFRelease`.
        functions = map(name -> Libdl.dlsym(graphics, name), (names..., :CFRelease))
        return InputWatch(cglobal(:uv_async_send), signal.handle, functions, rate)
    end
    # The user moves a window to another screen, so the clock looks at each refresh which one it is.
    mutable struct ScreenClock
        const window::Ptr{Cvoid}
        const rate::Int
        const signal::Base.AsyncCondition
        const watch::Base.RefValue{InputWatch}
        screen::Ptr{Cvoid}
        link::Ptr{Cvoid}
    end
    ScreenClock(native, rate) = (signal = Base.AsyncCondition(); ScreenClock(native, rate, signal, Ref(InputWatch(signal, rate)), C_NULL, C_NULL))
    wake!(clock::ScreenClock) = (isopen(clock.signal) && @ccall uv_async_send(clock.signal.handle::Ptr{Cvoid})::Cint; nothing)
    # The other thread reads `rests` while Julia writes it. If it sees the old value, it wakes Julia once too often.
    function set_rests!(clock, rests)
        place = Base.unsafe_convert(Ptr{InputWatch}, clock.watch) + fieldoffset(InputWatch, Base.fieldindex(InputWatch, :rests))
        GC.@preserve clock unsafe_store!(Ptr{UInt32}(place), rests % UInt32)
        return
    end
    # Tell the library where the window is and whether it has the keyboard. Only the main thread may ask macOS for that.
    function tell_place!(clock, window)
        address = window.window
        address == C_NULL || GC.@preserve clock @viewer viewer_place_of(address::Address, clock.watch::Ptr{InputWatch})::Cvoid
        return
    end
    function rest(clock::ScreenClock, window)
        if clock.link == C_NULL
            ## Without a signal, nothing tells of an input, so Julia looks for it all the time.
            wait_for_refresh(clock, window)
            notify(LOOK)
            return
        end
        tell_place!(clock, window)
        set_rests!(clock, true)
        ## A cover or a minimized window can have stopped the signal.
        start!(clock)
        while (@atomic window.rests) && isopen(window)
            wait(clock.signal)
            tell_place!(clock, window)
            notify(LOOK)
        end
        set_rests!(clock, false)
        return
    end
    start!(clock) = @ccall(CORE_VIDEO.CVDisplayLinkIsRunning(clock.link::Ptr{Cvoid})::Bool) || @ccall CORE_VIDEO.CVDisplayLinkStart(clock.link::Ptr{Cvoid})::Cint

    const CORE_VIDEO = "/System/Library/Frameworks/CoreVideo.framework/CoreVideo"

    function wait_for_refresh(clock::ScreenClock, _)
        screen = send(Ptr{Cvoid}, clock.window, "screen")
        screen == clock.screen || follow!(clock, screen)
        clock.link == C_NULL && return sleep(1 / clock.rate)
        start!(clock)
        ## The timer's function can still run after `close(late)`, and by then the clock may be closed.
        late = Timer(LONGEST_WAIT) do _
            wake!(clock)
        end
        try
            wait(clock.signal)
        finally
            close(late)
        end
        return
    end
    function follow!(clock, screen)
        release_link!(clock)
        clock.screen = screen
        screen == C_NULL && return
        pool = @ccall objc_autoreleasePoolPush()::Ptr{Cvoid}
        key = GC.@preserve SCREEN_NUMBER send(Ptr{Cvoid}, class("NSString"), "stringWithUTF8String:", Ptr{Cvoid}(pointer(SCREEN_NUMBER)))
        display = send(Culong, send(Ptr{Cvoid}, send(Ptr{Cvoid}, screen, "deviceDescription"), "objectForKey:", key), "unsignedLongValue")
        @ccall objc_autoreleasePoolPop(pool::Ptr{Cvoid})::Cvoid
        link = Ref{Ptr{Cvoid}}(C_NULL)
        @ccall(CORE_VIDEO.CVDisplayLinkCreateWithCGDisplay(display::UInt32, link::Ref{Ptr{Cvoid}})::Cint) == 0 || return
        clock.link = link[]
        ## Core Video calls it on a thread of its own, which Julia doesn't know.
        react = Libdl.dlsym(LIBRARY(), :viewer_on_refresh)
        @ccall CORE_VIDEO.CVDisplayLinkSetOutputCallback(clock.link::Ptr{Cvoid}, react::Ptr{Cvoid}, clock.watch::Ptr{InputWatch})::Cint
        return
    end
    const SCREEN_NUMBER = "NSScreenNumber"
    # After `CVDisplayLinkStop`, Core Video calls nothing any more.
    function pause!(clock)
        clock.link == C_NULL || @ccall gc_safe = true CORE_VIDEO.CVDisplayLinkStop(clock.link::Ptr{Cvoid})::Cint
        return
    end
    function release_link!(clock::ScreenClock)
        clock.link == C_NULL && return
        pause!(clock)
        @ccall CORE_VIDEO.CVDisplayLinkRelease(clock.link::Ptr{Cvoid})::Cvoid
        clock.link = C_NULL
        return
    end

    const IS_VISIBLE = 1 << 1
    function is_seen(clock::ScreenClock)
        seen = send(Culong, clock.window, "occlusionState") & IS_VISIBLE != 0
        seen || pause!(clock)
        return seen
    end
    Base.close(clock::ScreenClock) = (release_link!(clock); close(clock.signal))
elseif Sys.iswindows()
    include("refresh_windows.jl")
else
    include("refresh_linux.jl")
end
