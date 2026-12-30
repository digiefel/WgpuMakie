# # Scrolling
#
# An area whose contents glide on after a flick, and spring back past their end, has to know when the fingers touch
# the touchpad and when they leave it: see `ScrollArea`. GLFW reports only how far each scroll goes, and leaves out
# the event that ends a gesture, because it moves nothing. It doesn't report a pinch either. So on macOS, the events
# of the touchpad come from AppKit, the library of macOS for windows, before GLFW gets them:
#
#     touchpad ──▶ AppKit ──▶ monitor ──▶ `Scrolled` with its phase, and `Pinched`
#                                │
#                                └──────▶ GLFW, for every other event
#
# On Linux with X11, a second connection to X11 reads the small steps of a touchpad: see `x11.jl`.
# With Wayland, a second pointer reads when the fingers touch and leave the touchpad: see `src/host/wayland.jl`.

@static if Sys.isapple()
    # ## AppKit
    #
    # A method of an object of Objective-C is called by a C function that gets the object, the name of the method and its
    # arguments.
    selector(name) = ccall(:sel_registerName, Ptr{Cvoid}, (Cstring,), name)
    class(name) = ccall(:objc_getClass, Ptr{Cvoid}, (Cstring,), name)
    # `ccall` needs the types of the result and of the argument when Julia compiles the method.
    for T in (Cvoid, Ptr{Cvoid}, Culong, Cdouble, Bool)
        @eval send(::Type{$T}, object, method) = ccall(:objc_msgSend, $T, (Ptr{Cvoid}, Ptr{Cvoid}), object, selector(method))
        for A in (Ptr{Cvoid}, Cdouble, Bool)
            @eval send(::Type{$T}, object, method, argument::$A) =
                ccall(:objc_msgSend, $T, (Ptr{Cvoid}, Ptr{Cvoid}, $A), object, selector(method), argument)
        end
    end

    # The layer of a window that Metal draws on, the graphics interface of macOS. The view of the window gets one.
    function metal_layer(window)::Ptr{Cvoid}
        dlopen_framework("QuartzCore")
        view = send(Ptr{Cvoid}, window, "contentView")
        layer = send(Ptr{Cvoid}, class("CAMetalLayer"), "layer")
        send(Cvoid, layer, "setContentsScale:", send(Cdouble, window, "backingScaleFactor"))
        send(Cvoid, view, "setLayer:", layer)
        send(Cvoid, view, "setWantsLayer:", true)
        return layer
    end
    # Let `draw()` draw the frame for the new size of the window, and show it together with that size.
    #
    # Without this, macOS shows the last frame until the next one is ready, stretched to the new size, so everything in it
    # moves while the user drags the edge of the window. If a frame comes late, the last one stays at the upper left:
    #
    #     last frame    default            here
    #     ┌──────┐      ┌─────────┐        ┌──────┬──┐
    #     │ text │      │         │        │ text │  │
    #     └──────┘      │  text   │        ├──────┘  │
    #                   └─────────┘        └─────────┘
    function draw_with_new_size(draw, window)
        layer = send(Ptr{Cvoid}, send(Ptr{Cvoid}, window, "contentView"), "layer")
        ## Core Animation calls the edge with the larger y the top, and a flipped layer counts y down.
        corner = send(Bool, layer, "contentsAreFlipped") ? "kCAGravityBottomLeft" : "kCAGravityTopLeft"
        send(Cvoid, layer, "setContentsGravity:", unsafe_load(Ptr{Ptr{Cvoid}}(Libdl.dlsym(dlopen_framework("QuartzCore"), corner))))
        send(Cvoid, layer, "setPresentsWithTransaction:", true)
        try
            return draw()
        finally
            send(Cvoid, layer, "setPresentsWithTransaction:", false)
        end
    end
    # The library calls this when a window has a new size.
    function resized_window(address)::Cvoid
        haskey(WINDOWS, address) || return
        window = look_up!(WINDOWS[address])
        try
            draw_with_new_size(window.native) do
                Base.invokelatest(window.resized)
                @viewer viewer_draw_window(address::Address)::Cvoid
            end
        catch error
            @error "Failed to change the size of a window" exception = (error, catch_backtrace())
        end
        return
    end
    # What the library calls on the main thread: see `App` in `src/host/app.jl`.
    functions_for_library() = (@cfunction(resized_window, Cvoid, (Address,)), @cfunction(metal_layer, Ptr{Cvoid}, (Ptr{Cvoid},)))
    dlopen_framework(name) = ccall(:dlopen, Ptr{Cvoid}, (Cstring, Cint), "/System/Library/Frameworks/$name.framework/$name", 1)

    # A block, a function of Objective-C as an object. AppKit calls `invoke` for each event.
    struct BlockDescription
        reserved::Culong
        size::Culong
    end
    mutable struct Block
        isa::Ptr{Cvoid}
        flags::Cint
        reserved::Cint
        invoke::Ptr{Cvoid}
        description::Ptr{BlockDescription}
    end
    const GLOBAL_BLOCK = Cint(1 << 28)
    const DESCRIPTION = Ref(BlockDescription(0, sizeof(Block)))
    # AppKit keeps the block as long as Julia runs.
    const MONITOR = Ref{Union{Nothing, Block}}(nothing)
    const KEY_DOWN, SCROLL_WHEEL, MAGNIFY = Culong(10), Culong(22), Culong(30)

    # Returns the event for AppKit to pass on, or nothing if it goes no further.
    function watch_event(_, event::Ptr{Cvoid})::Ptr{Cvoid}
        native = send(Ptr{Cvoid}, event, "window")
        for window in values(WINDOWS)
            window.native == native || continue
            send(Culong, event, "type") == KEY_DOWN && return takes_key(window, event) ? C_NULL : event
            note!(window, touch_event(event))
            return C_NULL
        end
        return event
    end
    function touch_event(event)
        send(Culong, event, "type") == MAGNIFY && return Pinched(send(Cdouble, event, "magnification"))
        x, y = send(Cdouble, event, "scrollingDeltaX"), send(Cdouble, event, "scrollingDeltaY")
        send(Bool, event, "hasPreciseScrollingDeltas") || return Scrolled(x, y, :wheel)
        return Scrolled(x, y, phase(send(Culong, event, "phase"), send(Culong, event, "momentumPhase")))
    end
    # AppKit gives the phase of the fingers, and that of the movement after them, as one bit each.
    const BEGAN, ENDED, CANCELLED, MAY_BEGIN = 0x01, 0x08, 0x10, 0x20
    function phase(fingers, momentum)
        now = momentum == 0 ? fingers : momentum
        return now & (BEGAN | MAY_BEGIN) != 0 ? :started : now & (ENDED | CANCELLED) != 0 ? :ended : :moved
    end

    function listen_to_scrolls!()
        isnothing(MONITOR[]) || return
        isa = cglobal(:_NSConcreteGlobalBlock)
        invoke = @cfunction(watch_event, Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}))
        block = MONITOR[] = Block(isa, GLOBAL_BLOCK, 0, invoke, Base.unsafe_convert(Ptr{BlockDescription}, DESCRIPTION))
        ccall(:objc_msgSend, Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}, Culong, Ptr{Cvoid}), class("NSEvent"),
            selector("addLocalMonitorForEventsMatchingMask:handler:"), 1 << KEY_DOWN | 1 << SCROLL_WHEEL | 1 << MAGNIFY, pointer_from_objref(block))
        return
    end
elseif Sys.islinux()
    include("x11.jl")
    "Whether the windows belong to Wayland. If not, they belong to X11."
    on_wayland() = (app = Desktop.app().app; @viewer(viewer_is_on_wayland(app::Address)::UInt32) == 1)
    function listen_to_scrolls!()
        (on_wayland() || !isnothing(X11_SCROLLS[])) && return
        X11_SCROLLS[] = X11Scrolls()
        ## Otherwise GLFW would report the steps of a wheel a second time.
        app = Desktop.app().app
        isnothing(X11_SCROLLS[]) || @viewer viewer_reads_scrolls(app::Address)::Cvoid
        return
    end
    # Take the scrolls that come around GLFW.
    read_scrolls!() = isnothing(X11_SCROLLS[]) || read_scrolls!(X11_SCROLLS[])
else
    listen_to_scrolls!() = nothing
end
Sys.islinux() || (read_scrolls!() = nothing)
Sys.isapple() || (functions_for_library() = (C_NULL, C_NULL))
