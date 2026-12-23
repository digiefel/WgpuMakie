# # The refresh of a screen on Windows
#
# Windows calls the time between two frames of a screen its vertical blank. A function of the graphics driver waits for the next
# one of a screen. Meanwhile Julia runs other tasks, because `@threadcall` lets the function wait on a thread of its own.

# The structs of `d3dkmthk.h`: a screen of the driver, and a wait for its next vertical blank.
struct DriverScreen
    context::Ptr{Cvoid}
    adapter::UInt32
    card_low::UInt32
    card_high::Int32
    source::UInt32
end
struct VerticalBlank
    adapter::UInt32
    device::UInt32
    source::UInt32
end

mutable struct ScreenClock
    const window::Ptr{Cvoid}
    const rate::Int
    # The screen that the window is on, and what the driver calls it, or nothing if the driver can't wait for it.
    monitor::Ptr{Cvoid}
    driver::Union{Nothing, Base.RefValue{VerticalBlank}}
    # The time of the last look at the windows above this one, and what it found.
    looked::Float64
    seen::Bool
end
ScreenClock(handle, rate) = ScreenClock(GLFW.GetWin32Window(handle), rate, C_NULL, nothing, 0.0, true)

function wait_for_refresh(clock::ScreenClock)
    nearest = 2
    monitor = @ccall "user32".MonitorFromWindow(clock.window::Ptr{Cvoid}, nearest::UInt32)::Ptr{Cvoid}
    monitor == clock.monitor || follow!(clock, monitor)
    if !isnothing(clock.driver)
        blank = clock.driver
        answer = GC.@preserve blank @threadcall((:D3DKMTWaitForVerticalBlankEvent, "gdi32"), Cint, (Ptr{VerticalBlank},), Base.unsafe_convert(Ptr{VerticalBlank}, blank))
        answer == 0 && return
        release_driver!(clock)
    end
    sleep(1 / clock.rate)
    return
end
function follow!(clock, monitor)
    release_driver!(clock)
    clock.monitor = monitor
    ## The screen's name, such as \\.\DISPLAY1, is 32 characters from byte 40.
    info = zeros(UInt8, 104)
    GC.@preserve info begin
        unsafe_store!(Ptr{UInt32}(pointer(info)), length(info))
        @ccall("user32".GetMonitorInfoW(monitor::Ptr{Cvoid}, pointer(info)::Ptr{Cvoid})::Cint) == 0 && return
        name = Ptr{Cvoid}(pointer(info) + 40)
        context = @ccall "gdi32".CreateDCW(name::Ptr{Cvoid}, name::Ptr{Cvoid}, C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
    end
    context == C_NULL && return
    opened = Ref(DriverScreen(context, 0, 0, 0, 0))
    answer = @ccall "gdi32".D3DKMTOpenAdapterFromHdc(opened::Ref{DriverScreen})::Cint
    @ccall "gdi32".DeleteDC(context::Ptr{Cvoid})::Cint
    answer == 0 && (clock.driver = Ref(VerticalBlank(opened[].adapter, 0, opened[].source)))
    return
end
function release_driver!(clock)
    isnothing(clock.driver) || @ccall "gdi32".D3DKMTCloseAdapter(Ref(clock.driver[].adapter)::Ref{UInt32})::Cint
    clock.driver = nothing
    return
end
Base.close(clock::ScreenClock) = release_driver!(clock)

# ## Whether the user can see a window
#
# Windows doesn't tell whether other windows cover one. So take away from its rectangle those of the windows above it, and look
# whether something is left:
#
#     ┌───────────┐
#     │ this   ┌──┴─────┐
#     │ window │ another│       this ∖ another ≠ ∅, so the user sees it
#     └────────┤ window │
#              └────────┘

# A window that lets others shine through covers nothing. A cloaked one is there, but Windows shows it nowhere, for example because
# it is on another virtual desktop.
const SEE_THROUGH, PASSES_CLICKS = 0x00080000, 0x00000020
const LOOK_AGAIN = 0.25

function is_seen(clock::ScreenClock)
    time() - clock.looked < LOOK_AGAIN && return clock.seen
    clock.looked = time()
    clock.seen = !is_cloaked(clock.window) && !is_covered(clock.window)
    return clock.seen
end
function is_cloaked(window)
    cloaked, attribute = Ref{UInt32}(0), 14
    @ccall "dwmapi".DwmGetWindowAttribute(window::Ptr{Cvoid}, attribute::UInt32, cloaked::Ref{UInt32}, 4::UInt32)::Cint
    return cloaked[] != 0
end
function rectangle(window)
    rect = Ref(ntuple(_ -> Cint(0), 4))
    @ccall "user32".GetWindowRect(window::Ptr{Cvoid}, rect::Ptr{Cvoid})::Cint
    return rect[]
end
function is_covered(window)
    region(rect) = @ccall "gdi32".CreateRectRgn(rect[1]::Cint, rect[2]::Cint, rect[3]::Cint, rect[4]::Cint)::Ptr{Cvoid}
    free(region) = @ccall "gdi32".DeleteObject(region::Ptr{Cvoid})::Cint
    above, difference, extended_style, nothing_left = 3, 4, -20, 1
    left = region(rectangle(window))
    kind = 2
    other = window
    while kind != nothing_left
        other = @ccall "user32".GetWindow(other::Ptr{Cvoid}, above::UInt32)::Ptr{Cvoid}
        other == C_NULL && break
        @ccall("user32".IsWindowVisible(other::Ptr{Cvoid})::Cint) == 0 && continue
        @ccall("user32".IsIconic(other::Ptr{Cvoid})::Cint) == 0 || continue
        @ccall("user32".GetWindowLongW(other::Ptr{Cvoid}, extended_style::Cint)::UInt32) & (SEE_THROUGH | PASSES_CLICKS) == 0 || continue
        is_cloaked(other) && continue
        cover = region(rectangle(other))
        kind = @ccall "gdi32".CombineRgn(left::Ptr{Cvoid}, left::Ptr{Cvoid}, cover::Ptr{Cvoid}, difference::Cint)::Cint
        free(cover)
    end
    free(left)
    return kind == nothing_left
end
