# How a screen exchanges messages with its viewer, the program that draws the figure. A viewer is
# the process `wgpu-makie-viewer`, reached through a Unix socket, or runs in a client.

abstract type Viewer end

function find_viewer_binary()
    env_bin = get(ENV, "WGPU_MAKIE_VIEWER", "")
    if !isempty(env_bin) && isfile(env_bin)
        return env_bin
    end
    crate_root = joinpath(@__DIR__, "..", "crates", "target")
    for profile in ("release", "debug")
        cand = joinpath(crate_root, profile, "wgpu-makie-viewer")
        isfile(cand) && return cand
    end
    error(
        "Could not find `wgpu-makie-viewer` binary under $crate_root. " *
        "Build it with `cargo build --release --bin wgpu-makie-viewer` in the folder `crates` of WgpuMakie."
    )
end

mutable struct ViewerProcess <: Viewer
    socket_path::String
    server::Sockets.PipeServer
    conn::Union{Nothing, Sockets.PipeEndpoint}
    proc::Base.Process
    write_lock::ReentrantLock
    req_lock::ReentrantLock
    # The channel that waits for the reply to each request, by its id.
    pending_replies::Dict{UInt64, Channel{Any}}
    next_req_id::Threads.Atomic{UInt64}
    ready::Channel{Any}
    reader_task::Union{Nothing, Task}
    open::Threads.Atomic{Bool}
    on_event::Function
    # The pixels per point of the screen of the viewer: of its window, or of the main monitor.
    px_per_unit::Float32
end

const _SOCKET_COUNTER = Threads.Atomic{UInt64}(0)

function start_viewer!(on_event::Function; headless::Bool = false)
    bin = find_viewer_binary()
    seq = Threads.atomic_add!(_SOCKET_COUNTER, UInt64(1))
    socket_path = joinpath(
        "/tmp",
        "wm-$(getpid())-$(seq).sock",
    )
    ispath(socket_path) && rm(socket_path; force = true)
    server = Sockets.listen(socket_path)

    args = String["--socket", socket_path]
    headless && push!(args, "--headless")
    cmd = Cmd(`$bin $args`; detach = false)
    proc = open(cmd, "r") # stderr goes to terminal; stdout unused

    # Accept connection with bounded wait
    accept_ch = Channel{Any}(1)
    @async try
        put!(accept_ch, Sockets.accept(server))
    catch e
        put!(accept_ch, e)
    end
    t0 = time()
    while !isready(accept_ch) && (time() - t0) < 15.0
        if !process_running(proc)
            close(server)
            ispath(socket_path) && rm(socket_path; force = true)
            error("wgpu-makie-viewer exited prematurely (exit code $(proc.exitcode))")
        end
        sleep(0.002)
    end
    if !isready(accept_ch)
        close(server)
        kill(proc)
        ispath(socket_path) && rm(socket_path; force = true)
        error("Timed out waiting for wgpu-makie-viewer to connect on $socket_path")
    end
    conn = take!(accept_ch)
    conn isa Exception && throw(conn)

    vp = ViewerProcess(
        socket_path,
        server,
        conn,
        proc,
        ReentrantLock(),
        ReentrantLock(),
        Dict{UInt64, Channel{Any}}(),
        Threads.Atomic{UInt64}(1),
        Channel{Any}(1),
        nothing,
        Threads.Atomic{Bool}(true),
        on_event,
        1.0f0,
    )

    vp.reader_task = @async _viewer_reader_loop!(vp)

    t1 = time()
    while !isready(vp.ready) && (time() - t1) < 15.0
        if !vp.open[]
            error("wgpu-makie-viewer disconnected before sending Ready")
        end
        sleep(0.002)
    end
    if !isready(vp.ready)
        close_viewer!(vp)
        error("Timed out waiting for Ready message from wgpu-makie-viewer")
    end
    vp.px_per_unit = Float32(take!(vp.ready)["px_per_unit"])
    return vp
end

function _viewer_reader_loop!(vp::ViewerProcess)
    try
        while vp.open[] && !isnothing(vp.conn) && isopen(vp.conn)
            msg = read_frame(vp.conn)
            isnothing(msg) && break
            op = get(msg, "op", "")
            if op == "ready"
                isready(vp.ready) || put!(vp.ready, msg)
            elseif haskey(msg, "request_id")
                rid = UInt64(msg["request_id"])
                ch = @lock vp.req_lock pop!(vp.pending_replies, rid, nothing)
                !isnothing(ch) && put!(ch, msg)
            else
                try
                    vp.on_event(msg)
                catch e
                    @warn "Error handling viewer event $op" exception = (e, catch_backtrace())
                end
            end
        end
    catch e
        if vp.open[] && !(e isa EOFError)
            @warn "Viewer socket reader stopped" exception = (e, catch_backtrace())
        end
    finally
        vp.open[] = false
        @lock vp.req_lock begin
            for ch in values(vp.pending_replies)
                isready(ch) || put!(ch, ErrorException("Viewer disconnected"))
            end
            empty!(vp.pending_replies)
        end
        try
            vp.on_event(Dict{String, Any}("op" => "window_closed"))
        catch
        end
    end
    return nothing
end

function send_msg!(vp::ViewerProcess, msg)
    vp.open[] || return nothing
    conn = vp.conn
    (isnothing(conn) || !isopen(conn)) && return nothing
    @lock vp.write_lock begin
        write_frame(conn, msg)
    end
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
    request(vp::ViewerProcess, msg; timeout = 30.0)

Send `msg` to the viewer with a new request id, and wait for the reply with that id.
"""
function request(vp::ViewerProcess, msg::Dict{String, Any}; timeout::Real = 30.0)
    vp.open[] || error("Viewer is closed")
    rid = Threads.atomic_add!(vp.next_req_id, UInt64(1))
    ch = Channel{Any}(1)
    @lock vp.req_lock vp.pending_replies[rid] = ch
    msg["request_id"] = rid
    send_msg!(vp, msg)
    t0 = time()
    while !isready(ch) && (time() - t0) < timeout
        vp.open[] || error("Viewer closed while waiting for $(msg["op"])")
        sleep(0.002)
    end
    if !isready(ch)
        @lock vp.req_lock pop!(vp.pending_replies, rid, nothing)
        error("Timed out waiting for the viewer to reply to $(msg["op"])")
    end
    res = take!(ch)
    res isa Exception && throw(res)
    return res
end

request_colorbuffer(vp::ViewerProcess, width::Integer, height::Integer, px_per_unit::Real) =
    request(vp, Dict{String, Any}(
        "op" => "request_color_buffer",
        "width" => UInt32(max(1, Int(width))),
        "height" => UInt32(max(1, Int(height))),
        "px_per_unit" => Float32(px_per_unit),
    ))

request_svg(vp::ViewerProcess, duration::Real, interpolate::Bool) = request(vp, Dict{String, Any}(
    "op" => "request_svg", "duration" => Float64(duration), "interpolate" => interpolate))["svg"]

function request_pick(vp::ViewerProcess, x::Integer, y::Integer, range::Integer, sorted::Bool)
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

function close_viewer!(vp::ViewerProcess)
    was_open = Threads.atomic_xchg!(vp.open, false)
    if was_open && !isnothing(vp.conn) && isopen(vp.conn)
        try
            @lock vp.write_lock begin
                write_frame(vp.conn, Dict{String, Any}("op" => "close"))
            end
        catch
        end
    end
    try
        !isnothing(vp.conn) && isopen(vp.conn) && close(vp.conn)
    catch
    end
    try
        isopen(vp.server) && close(vp.server)
    catch
    end
    t0 = time()
    while process_running(vp.proc) && (time() - t0) < 2.0
        sleep(0.01)
    end
    if process_running(vp.proc)
        try
            kill(vp.proc)
        catch
        end
    end
    ispath(vp.socket_path) && rm(vp.socket_path; force = true)
    return nothing
end
