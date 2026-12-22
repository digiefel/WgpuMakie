# How a screen exchanges messages with its viewer, which draws the figure. A viewer is the Rust
# library that Julia loads into its own process, or runs in a client.

abstract type Viewer end

# The functions of the viewer library, `libwgpu_makie_viewer`, which the first figure loads. Each
# one only puts a message into a queue or takes one out: the viewer's own thread draws and handles
# the windows, so Julia may call them from any thread. See `crates/wgpu-makie-library`.
mutable struct ViewerLibrary
    start::Ptr{Cvoid}
    pump::Ptr{Cvoid}
    open::Ptr{Cvoid}
    send::Ptr{Cvoid}
    next_length::Ptr{Cvoid}
    take::Ptr{Cvoid}
    close::Ptr{Cvoid}
    take_released::Ptr{Cvoid}
    # On macOS, the task on the main thread that hands the window's events to the viewer.
    pump_task::Union{Nothing, Task}
    # The task that lets go of the arrays that the viewer no longer reads, and its wake.
    release_task::Union{Nothing, Task}
end

const VIEWER_LIBRARY = Ref{Union{Nothing, ViewerLibrary}}(nothing)
const VIEWER_LIBRARY_LOCK = ReentrantLock()

function viewer_library()
    @lock VIEWER_LIBRARY_LOCK begin
        isnothing(VIEWER_LIBRARY[]) || return VIEWER_LIBRARY[]
        handle = Libdl.dlopen(viewer_library_path())
        f(name) = Libdl.dlsym(handle, name)
        lib = ViewerLibrary(f(:wm_start), f(:wm_pump), f(:wm_open), f(:wm_send), f(:wm_next_length), f(:wm_take), f(:wm_close), f(:wm_take_released), nothing, nothing)
        code = _start_viewer_library(lib)
        code == 0 || error("The viewer library failed to start (code $code)")
        _start_releasing!(lib, f(:wm_set_release_wake))
        VIEWER_LIBRARY[] = lib
        return lib
    end
end

# The windows that the viewer library has open, and the time at which the last one closed. On macOS,
# the task that hands the window events to the viewer runs only while a window is open, and for a
# second after the last one closed, so that the viewer can close it; otherwise it waits on
# `PUMP_WAKE`, and Julia's main thread stays idle.
const OPEN_WINDOWS = Threads.Atomic{Int}(0)
const LAST_WINDOW_CLOSED = Threads.Atomic{Float64}(0.0)
const PUMP_WAKE = Threads.Condition()

function _window_opens()
    Threads.atomic_add!(OPEN_WINDOWS, 1)
    @lock PUMP_WAKE notify(PUMP_WAKE)
    return nothing
end

function _window_closed()
    LAST_WINDOW_CLOSED[] = time()
    Threads.atomic_sub!(OPEN_WINDOWS, 1)
    return nothing
end

# Whether the viewer has no window to handle events for: none is open, and the last one closed more
# than a second ago.
_pump_idle() = OPEN_WINDOWS[] == 0 && time() - LAST_WINDOW_CLOSED[] > 1.0

# `wm_pump` returns once in each frame of the screen, and keeps the main thread busy until then if
# Julia calls it sooner. The tasks that answer the viewer run on the same thread, so they would wait
# too. The pause between two calls therefore adapts to the screen, so that a call takes about a
# millisecond:
#
#     frames of the screen   │               │               │
#     pause of 2 ms          pp█████████████pp█████████████pp   █ wm_pump: Julia's tasks wait
#     adapted pause          pppppppppppppp█pppppppppppppp█pp   p pause: Julia's tasks run
#
# A pause that ends just after a frame loses the next one, because the call then lasts until the frame
# after it. While the user acts, for example scrolls, each lost frame shows. The pause then stays short,
# so that a call always waits for the next frame, and another thread answers the viewer during the call:
#
#     frames of the screen   │               │               │
#     adapted pause          ppppppppppppppppp██████████████pp   the scroll moves in every second frame
#     pause of 2 ms          pp█████████████pp█████████████pp   the scroll moves in every frame
#     other thread             answers         answers
#
# `took` is how long the last call took, in seconds.
const SHORTEST_PAUSE = 0.002
const LONGEST_PAUSE = 0.02
# How long after a scroll, a press, a move of the pointer or a new size the user counts as acting, in
# seconds.
const ACTING_TIME = 0.2
next_pause(pause, took) = clamp(took > 0.001 ? pause + took / 2 : pause - 0.0005, SHORTEST_PAUSE, LONGEST_PAUSE)

# macOS allows windows only on the main thread: there the event loop starts on it, and a task on it
# hands the waiting events to the viewer once in each frame while a window is open, as GLMakie does
# for GLFW. Elsewhere the event loop runs on a thread of the viewer.
#
# While the user drags the edge of a window, macOS keeps the main thread until the user lets go. The
# tasks of the main thread wait for all that time, so another thread answers the viewer:
#
#     main thread    │ pump │ pump: the user drags the edge ─────────────────────────│ pump │
#     other thread   │      │      │ new size: compute the layout, send it │ new size │      │
#
# See `_answer_for_main!`. Julia needs a thread besides the main one for it, which it has unless the
# user starts it with `-t 1`.
function _start_viewer_library(lib::ViewerLibrary)
    Sys.isapple() || return @ccall $(lib.start)()::Cint
    ## By default the main thread also runs Julia's event loop, which wakes the tasks that wait for
    ## the viewer.
    Threads.nthreads(:default) + Threads.nthreads(:interactive) > 1 && Base.Experimental.make_io_thread()
    started = Channel{Cint}(1)
    task = @task begin
        put!(started, @ccall $(lib.start)()::Cint)
        last_event, last_act, pause = time(), 0.0, SHORTEST_PAUSE
        while true
            called = time()
            handled = _hold_main_thread() do
                @ccall gc_safe = true $(lib.pump)(0::UInt32)::Cint
            end
            handled > 0 && (last_event = time())
            handled == 2 && (last_act = time())
            acts = time() - last_act < ACTING_TIME
            acts || (pause = next_pause(pause, time() - called))
            if _pump_idle()
                @lock PUMP_WAKE (_pump_idle() && wait(PUMP_WAKE))
            else
                ## Once the user has done nothing for a second, longer pauses save power.
                sleep(acts ? SHORTEST_PAUSE : time() - last_event < 1 ? pause : LONGEST_PAUSE)
            end
        end
    end
    on_main_thread!(task)
    lib.pump_task = task
    return take!(started)
end

# Start `task` on the main thread.
function on_main_thread!(task::Task)
    task.sticky = true
    ccall(:jl_set_task_tid, Cint, (Any, Cint), task, 0)
    return schedule(task)
end

# When the main thread went into the viewer, by `time()`, or `Inf` while it runs Julia code.
const MAIN_THREAD_HELD = Threads.Atomic{Float64}(Inf)
# Another thread holds this lock while it answers the viewer in place of the main thread. The task that
# hands the main thread to the viewer takes the lock before it goes on, because Makie doesn't allow two
# threads to change a figure at the same time.
const IN_PLACE_OF_MAIN = ReentrantLock()

# Run `f`, which keeps the main thread without running Julia code.
function _hold_main_thread(f)
    MAIN_THREAD_HELD[] = time()
    try
        f()
    finally
        @lock IN_PLACE_OF_MAIN MAIN_THREAD_HELD[] = Inf
    end
end

# How long the main thread stays in the viewer, in seconds, before another thread answers for it. While
# the user does nothing, the main thread is back sooner.
const ANSWER_AFTER = 0.001

# Handle the messages of `vp` that arrive while the viewer keeps the main thread, such as during a drag.
function _answer_for_main!(vp)
    while vp.open[]
        try
            wait(vp.wake)
        catch e
            e isa EOFError && return
            rethrow()
        end
        MAIN_THREAD_HELD[] < Inf || continue
        time() - MAIN_THREAD_HELD[] < ANSWER_AFTER && sleep(ANSWER_AFTER)
        @lock IN_PLACE_OF_MAIN begin
            if time() - MAIN_THREAD_HELD[] >= ANSWER_AFTER
                _handle_messages!(vp)
                _handle_events!(vp.screen)
                ## Send the changes before the main thread, which may change the figure too, goes on.
                flush_updates!(vp.screen)
            end
        end
    end
end

# The viewer calls `wake` each time it stops reading arrays that Julia shares; the task then takes
# their shares and lets the arrays go.
function _start_releasing!(lib::ViewerLibrary, set_wake::Ptr{Cvoid})
    wake = Base.AsyncCondition()
    @ccall $set_wake(cglobal(:uv_async_send)::Ptr{Cvoid}, wake.handle::Ptr{Cvoid})::Cint
    lib.release_task = Threads.@spawn begin
        shares = Vector{UInt64}(undef, 1024)
        while true
            taken = @ccall $(lib.take_released)(shares::Ptr{UInt64}, length(shares)::Csize_t)::Int64
            taken > 0 ? release_shares!(view(shares, 1:taken)) : wait(wake)
        end
    end
    return nothing
end

# A figure that the viewer library draws, in a window or offscreen: Julia sends it messages and
# reads its replies, which wait in a queue of the viewer until `wake` signals Julia.
mutable struct NativeViewer <: Viewer
    lib::ViewerLibrary
    id::UInt64
    wake::Base.AsyncCondition
    write_lock::ReentrantLock
    req_lock::ReentrantLock
    # The channel that waits for the reply to each request, by its id.
    pending_replies::Dict{UInt64, Channel{Any}}
    next_req_id::Threads.Atomic{UInt64}
    # The `ready` message of the viewer, or closed with an error when the viewer closes first.
    ready::Channel{Any}
    reader_task::Union{Nothing, Task}
    open::Threads.Atomic{Bool}
    # The `Screen` of the figure, which gets the events of the user.
    screen::Any
    # The pixels per point of the screen of the viewer: of its window, or of the main monitor.
    px_per_unit::Float32
    # Whether the figure has a window, which `OPEN_WINDOWS` counts, or draws offscreen.
    window::Bool
end

function start_viewer!(screen; headless::Bool = false)
    lib = viewer_library()
    wake = Base.AsyncCondition()
    headless || _window_opens()
    id = @ccall $(lib.open)(UInt8(headless)::UInt8, cglobal(:uv_async_send)::Ptr{Cvoid}, wake.handle::Ptr{Cvoid})::UInt64
    if id == 0
        close(wake)
        headless || _window_closed()
        error("The viewer library failed to open a figure")
    end
    vp = NativeViewer(
        lib,
        id,
        wake,
        ReentrantLock(),
        ReentrantLock(),
        Dict{UInt64, Channel{Any}}(),
        Threads.Atomic{UInt64}(1),
        Channel{Any}(1),
        nothing,
        Threads.Atomic{Bool}(true),
        screen,
        1.0f0,
        !headless,
    )
    vp.reader_task = @async _viewer_reader_loop!(vp)
    !headless && Sys.isapple() && errormonitor(Threads.@spawn _answer_for_main!(vp))
    timer = Timer(_ -> close(vp.ready, ErrorException("Timed out waiting for the viewer to be ready")), 15.0)
    ready = try
        take!(vp.ready)
    catch
        close_viewer!(vp)
        rethrow()
    finally
        close(timer)
    end
    vp.px_per_unit = Float32(ready["px_per_unit"])
    return vp
end

# Take the next frame that waits in the viewer's queue, or `nothing`.
function _take_frame(vp::NativeViewer)
    length = @ccall $(vp.lib.next_length)(vp.id::UInt64)::Int64
    length < 0 && return nothing
    frame = Vector{UInt8}(undef, length)
    taken = @ccall $(vp.lib.take)(vp.id::UInt64, frame::Ptr{UInt8}, length::Csize_t)::Int64
    taken == length || return nothing
    return read_frame(IOBuffer(frame))
end

# Handle the messages of the viewer that wait. Returns whether the figure still has its viewer.
function _handle_messages!(vp::NativeViewer)
    while vp.open[]
        msg = _take_frame(vp)
        isnothing(msg) && return true
        op = get(msg, "op", "")
        if op == "ready"
            isopen(vp.ready) && !isready(vp.ready) && put!(vp.ready, msg)
        elseif haskey(msg, "request_id")
            rid = UInt64(msg["request_id"])
            ch = @lock vp.req_lock pop!(vp.pending_replies, rid, nothing)
            !isnothing(ch) && put!(ch, msg)
        else
            try
                _enqueue_viewer_event!(vp.screen, msg)
            catch e
                @warn "Error handling viewer event $op" exception = (e, catch_backtrace())
            end
            ## The user closed the window: the viewer has forgotten the figure.
            op == "window_closed" && return false
        end
    end
    return false
end

function _viewer_reader_loop!(vp::NativeViewer)
    try
        while _handle_messages!(vp)
            wait(vp.wake)
        end
    catch e
        vp.open[] && !(e isa EOFError) && @warn "The viewer reader stopped" exception = (e, catch_backtrace())
    finally
        was_open = Threads.atomic_xchg!(vp.open, false)
        @lock vp.req_lock begin
            for ch in values(vp.pending_replies)
                isready(ch) || put!(ch, ErrorException("Viewer disconnected"))
            end
            empty!(vp.pending_replies)
        end
        close(vp.ready, ErrorException("The viewer closed before it was ready"))
        @ccall $(vp.lib.close)(vp.id::UInt64)::Cint
        vp.window && _window_closed()
        close(vp.wake)
    end
    return nothing
end

# The frame of `msg`: its length in 4 bytes, then the message in MessagePack, as the viewer reads it.
# Inside `with(SHARES => shares)`, its large arrays go as shares.
function _frame(msg)
    buffer = IOBuffer(sizehint = _binary_size(msg) + 4096)
    write(buffer, UInt32(0))
    MsgPack.pack(buffer, msg)
    frame = take!(buffer)
    frame[1:4] .= reinterpret(UInt8, [htol(UInt32(length(frame) - 4))])
    return frame
end

function send_msg!(vp::NativeViewer, msg)
    vp.open[] || return nothing
    shares = UInt64[]
    frame = Base.ScopedValues.with(() -> _frame(msg), SHARES => shares)
    code = @lock vp.write_lock begin
        @ccall $(vp.lib.send)(vp.id::UInt64, frame::Ptr{UInt8}, length(frame)::Csize_t)::Cint
    end
    ## A message that the viewer refused shares nothing.
    code < 0 && release_shares!(shares)
    return nothing
end

function send_msg!(vp::NativeViewer, batch::Batch)
    vp.open[] || return nothing
    bytes = frame(batch)
    code = @lock vp.write_lock begin
        GC.@preserve batch @ccall $(vp.lib.send)(vp.id::UInt64, pointer(bytes)::Ptr{UInt8}, length(bytes)::Csize_t)::Cint
    end
    ## A batch lets go of its shares, unless the viewer has them now.
    code < 0 || empty!(batch.shares)
    return nothing
end

# A viewer that runs in a client. `send` gets each message as the bytes of one frame.
struct ClientViewer <: Viewer
    send::Any
    lock::ReentrantLock
    open::Threads.Atomic{Bool}
    # The number of messages sent, and how many of them the client has applied.
    sent::Threads.Atomic{Int}
    applied::Threads.Atomic{Int}
end
ClientViewer(send) = ClientViewer(send, ReentrantLock(), Threads.Atomic{Bool}(true), Threads.Atomic{Int}(0), Threads.Atomic{Int}(0))

# Whether the next update can go to the viewer.
ready(::Viewer) = true
ready(viewer::ClientViewer) = viewer.applied[] >= viewer.sent[]

function send_msg!(viewer::ClientViewer, msg)
    frame = IOBuffer()
    write_frame(frame, msg)
    @lock viewer.lock if viewer.open[]
        ## Counted first, as the client can apply the message before `send` returns.
        Threads.atomic_add!(viewer.sent, 1)
        viewer.send(take!(frame))
    end
    return nothing
end

close_viewer!(viewer::ClientViewer) = (viewer.open[] = false; nothing)

# TODO: ask the client for an image or an SVG of the figure, and for the plots at a point.
request_colorbuffer(::ClientViewer, width::Integer, height::Integer, px_per_unit::Real) =
    error("A figure shown in a client gives no image yet")
request_pick(::ClientViewer, x::Integer, y::Integer, range::Integer, sorted::Bool) = Tuple{UInt64, UInt32}[]
request_svg(::ClientViewer, duration::Real, interpolate::Bool) = error("A figure shown in a client gives no SVG yet")

"""
    request(vp::NativeViewer, msg; timeout = 30.0)

Send `msg` to the viewer with a new request id, and wait for the reply with that id.
"""
function request(vp::NativeViewer, msg::Dict{String, Any}; timeout::Real = 30.0)
    vp.open[] || error("Viewer is closed")
    rid = Threads.atomic_add!(vp.next_req_id, UInt64(1))
    ch = Channel{Any}(1)
    @lock vp.req_lock vp.pending_replies[rid] = ch
    ## The reader puts the reply, or an error once the viewer closes; it closed before this request
    ## was registered when `open` is already false.
    if !vp.open[]
        @lock vp.req_lock pop!(vp.pending_replies, rid, nothing)
        error("Viewer closed while waiting for $(msg["op"])")
    end
    msg["request_id"] = rid
    send_msg!(vp, msg)
    ## A request that the reader has not taken out of `pending_replies` times out.
    timer = Timer(timeout) do _
        @lock vp.req_lock pop!(vp.pending_replies, rid, nothing) === nothing ||
            close(ch, ErrorException("Timed out waiting for the viewer to reply to $(msg["op"])"))
    end
    res = try
        take!(ch)
    finally
        close(timer)
    end
    res isa Exception && throw(res)
    return res
end

request_colorbuffer(vp::NativeViewer, width::Integer, height::Integer, px_per_unit::Real) =
    request(vp, Dict{String, Any}(
        "op" => "request_color_buffer",
        "width" => UInt32(max(1, Int(width))),
        "height" => UInt32(max(1, Int(height))),
        "px_per_unit" => Float32(px_per_unit),
    ))

request_svg(vp::NativeViewer, duration::Real, interpolate::Bool) = request(vp, Dict{String, Any}(
    "op" => "request_svg", "duration" => Float64(duration), "interpolate" => interpolate))["svg"]

function request_pick(vp::NativeViewer, x::Integer, y::Integer, range::Integer, sorted::Bool)
    vp.open[] || return Tuple{UInt64, UInt32}[]
    res = request(vp, Dict{String, Any}(
        "op" => "request_pick",
        "x" => Int32(x),
        "y" => Int32(y),
        "range" => Int32(max(0, Int(range))),
        "sorted" => sorted,
    ); timeout = 10.0)
    return Tuple{UInt64, UInt32}[(UInt64(h[1]), UInt32(h[2])) for h in get(res, "hits", Any[])]
end

function close_viewer!(vp::NativeViewer)
    vp.open[] || return nothing
    send_msg!(vp, Dict{String, Any}("op" => "close"))
    vp.open[] = false
    ## The reader wakes, sees the viewer closed, and forgets the figure in the library.
    isopen(vp.wake) && ccall(:uv_async_send, Cint, (Ptr{Cvoid},), vp.wake.handle)
    return nothing
end
