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
# If a system tells nothing, for example on a computer without a real screen, a timer takes the place of the signal.
#
# `follow_screen` is a task for each window. A `ScreenClock` has what it needs from the system, with these functions:
#
#     wait_for_refresh(clock)    returns when the screen refreshes
#     is_seen(clock)             whether the user can see some of the window
#     close(clock)

# Tells Julia's main thread that a window has something to look at.
const LOOK = Base.Event(true)
# How often to look whether the user can see a window again, in seconds.
const UNSEEN_PAUSE = 0.1
# How long to wait for a refresh, in seconds. A screen that is switched off may never refresh.
const LONGEST_WAIT = 0.1

# On macOS, only the main thread may ask about a window, and this task runs there.
function follow_screen(window)
    clock = window.clock
    try
        while window.open
            window.seen = !window.minimized && is_seen(clock)
            window.seen ? wait_for_refresh(clock) : sleep(UNSEEN_PAUSE)
            window.refreshed = window.seen
            notify(LOOK)
        end
    catch error
        report("A window can't follow its screen", CapturedException(error, catch_backtrace()))
        window.seen = true
        while window.open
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

# Called on the viewer's thread just before the window shows a frame. Only Wayland needs to know.
expect_frame!(clock) = nothing
# Called when the window closes, for a clock that waits without an end.
stop!(clock) = nothing

@static if Sys.isapple()
    # The user moves a window to another screen, so the clock looks at each refresh which one it is.
    mutable struct ScreenClock
        const window::Ptr{Cvoid}
        const rate::Int
        const signal::Base.AsyncCondition
        screen::Ptr{Cvoid}
        link::Ptr{Cvoid}
    end
    ScreenClock(handle, rate) = ScreenClock(GLFW.GetCocoaWindow(handle), rate, Base.AsyncCondition(), C_NULL, C_NULL)

    const CORE_VIDEO = "/System/Library/Frameworks/CoreVideo.framework/CoreVideo"
    # Core Video calls this on a thread of its own, so it only wakes the task.
    function refreshed_screen(_, _, _, _, _, signal)::Cint
        @ccall uv_async_send(signal::Ptr{Cvoid})::Cint
        return 0
    end

    function wait_for_refresh(clock::ScreenClock)
        screen = send(Ptr{Cvoid}, clock.window, "screen")
        screen == clock.screen || follow!(clock, screen)
        clock.link == C_NULL && return sleep(1 / clock.rate)
        @ccall(CORE_VIDEO.CVDisplayLinkIsRunning(clock.link::Ptr{Cvoid})::Bool) || @ccall CORE_VIDEO.CVDisplayLinkStart(clock.link::Ptr{Cvoid})::Cint
        ## The timer's function can still run after `close(late)`, and by then the clock may be closed.
        late = Timer(LONGEST_WAIT) do _
            isopen(clock.signal) && refreshed_screen(C_NULL, C_NULL, C_NULL, 0, C_NULL, clock.signal.handle)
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
        react = @cfunction(refreshed_screen, Cint, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, UInt64, Ptr{UInt64}, Ptr{Cvoid}))
        @ccall CORE_VIDEO.CVDisplayLinkSetOutputCallback(clock.link::Ptr{Cvoid}, react::Ptr{Cvoid}, clock.signal.handle::Ptr{Cvoid})::Cint
        return
    end
    const SCREEN_NUMBER = "NSScreenNumber"
    # After `CVDisplayLinkStop`, Core Video calls nothing any more.
    function pause!(clock)
        clock.link == C_NULL || @ccall gc_safe = true CORE_VIDEO.CVDisplayLinkStop(clock.link::Ptr{Cvoid})::Cint
        return
    end
    function release_link!(clock)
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
