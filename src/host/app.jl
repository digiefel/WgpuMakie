# # The app
#
# The app has what all windows share: the graphics card, the functions of GLFW, and the thread that the windows belong to. A process has
# at most one, because a copy of GLFW works for one.

struct App <: Record
    card::At{Card}
    glfw::Glfw
    # The addresses of the `Window`s. `frames` guards them.
    windows::Items{Address}
    # Memory for that thread alone.
    own::Region
    # Guards the events of the windows, the tasks, and the memory for them. A thread holds it only while it reads or writes these.
    lock::Lock
    region::Region
    # What other threads ask of the thread of the windows, as addresses of `Task`s, the one that it does now or 0, and the signal that it
    # has done one.
    tasks::Items{Address}
    task::Address
    done::Signal
    thread::Address
    # The address of `viewer_go_on`, for `escape_fault`.
    go_on::Ptr{Cvoid}
    # The thread of the library holds this lock while it draws the windows. On macOS, the main thread takes it to open or close a window, and to
    # change its size or its figure. Whoever needs the lock of the card too takes that one second.
    frames::Lock
    # Only for macOS: whether a window may need a new frame, and the signal for it.
    work::Signal
    has_work::Bool
    # Whether GLFW runs, and whether it could not start.
    runs::Bool
    failed::Bool
    stops::Bool
    on_wayland::Bool
    # Whether GLFW is not the one that tells about scrolls.
    reads_scrolls::Bool
    # The connection to X11 that wgpu draws through, or null: see `open_native_surface`.
    x11::Ptr{Cvoid}
    # The address of the `Wayland` record, or 0.
    wayland::Address
    # `tell(listener)` is a C function of the program, for the moments when the program has something to look at.
    tell::Ptr{Cvoid}
    listener::Ptr{Cvoid}
    # C functions for macOS, where the program itself works on the thread of the windows. `resized(window)` lays out the figure for a new
    # size and draws it, and `layer(window)` makes the layer that Metal draws on, for the `NSWindow` of the system. Null elsewhere.
    resized::Ptr{Cvoid}
    layer::Ptr{Cvoid}
    # Trial, only for macOS: how often the screen has refreshed, and that number when the last frame of an animation was due.
    refreshes::UInt64
    frame_at::UInt64
end

# Where the library keeps the address of the app, because GLFW calls the viewer without it.
the_app() = At{App}(load(Address, Address(@exported(viewer_app_address))))

"Tell the program to look at its windows. Any thread can call this."
function tell_program(app::At{App})
    app.tell == C_NULL || ccall(app.tell, Cint, (Ptr{Cvoid},), app.listener)
    return nothing
end
