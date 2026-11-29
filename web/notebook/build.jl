# Record the cells of the offline notebook: for each plot, the messages that WgpuMakie sends its
# viewer, so that the page draws them in the WebAssembly viewer without Julia.
#
#     julia --project=. lib/WgpuMakie/web/notebook/build.jl OUTDIR
#
# For each cell, OUTDIR gets `<name>.txt`: in base64, because artifacts serve no binary files, the
# parts that the page gives the viewer, one after the other. Each part is length-prefixed MessagePack
# frames, the same framing as the socket between Julia and the native viewer. The first part draws
# the figure. In a cell with an edit, each further part is one frame of the motion between the two
# plots: the changes since the frame before, so the page applies them in order. `cells.json` lists
# the cells with their code and the byte size of each part. The stream cell gets its figure and the
# ids of its lines; the page sends their points.
#
# WIP: this is the frozen kind of export. Edits and motion exist only as recorded frames; any other
# edit needs Grafico compiled to WebAssembly.
using WgpuMakie, Grafico, Base64
using Grafico.Makie: Scatter, Lines
const W = WgpuMakie
const Makie = W.Makie

outdir = abspath(get(ARGS, 1, "notebook-out"))
mkpath(outdir)
const SIZE = (360, 270)

# A screen without a viewer process: messages are collected instead of sent.
function offline_screen(fig)
    Makie.resize!(fig.scene, SIZE...)
    Makie.update_state_before_display!(fig)
    screen = W.Screen(nothing, W.ScreenConfig("notebook", false, 1.0f0, SIZE))
    screen.scene = fig.scene
    screen.figure = fig
    screen.open = true
    return screen
end

function frames(msgs; hello = false)
    io = IOBuffer()
    hello && W.write_frame(io, Dict{String,Any}("op" => "hello", "protocol_version" => W.PROTOCOL_VERSION,
        "title" => "notebook", "size" => UInt32[SIZE...], "px_per_unit" => 1.0f0))
    W.write_frame(io, Dict{String,Any}("op" => "batch", "messages" => msgs))
    return take!(io)
end

# The messages that draw the whole figure, as `display` sends them.
function first_messages(screen)
    msgs = Dict{String,Any}[]
    W._collect_figure_axes_msgs!(screen, screen.figure, msgs)
    W._collect_layout_meta_msg!(screen, screen.figure, msgs)
    W._collect_subtree_msgs!(screen, screen.scene, nothing, msgs)
    append!(msgs, W._collect_flush_msgs!(screen; include_axes = true, include_layout = true))
    return msgs
end

function save_parts!(entry, parts)
    write(joinpath(outdir, entry["name"] * ".txt"), base64encode(reduce(vcat, parts)))
    entry["sizes"] = length.(parts)
    push!(cells, entry)
    println(entry["name"], ": ", sum(length, parts), " bytes in ", length(parts), " parts")
end

changes(screen) = frames(W._collect_flush_msgs!(screen; include_axes = true, include_layout = true))

# The motion from the drawn plot to `next`, then back to the plot before, sampled at `rate`.
function motion_frames(screen, fig, next, back; rate = 30)
    out = Vector{UInt8}[]
    for target in (next, back)
        playback = Grafico.plan(Grafico.to(fig => target; duration = 1.2))
        for t in range(0, playback.seconds; step = 1 / rate)
            Grafico.seek!(playback, t)
            push!(out, changes(screen))
        end
        Grafico.seek!(playback, playback.seconds)
        push!(out, changes(screen))
    end
    return out
end

curve(x; a = 1.0, b = 0.0) = a .* x .+ b
rows = [(x = Float64(i), y = 0.8i + 0.6sin(i), parity = isodd(i) ? "odd" : "even") for i in 1:16]

cells = Any[]
function cell!(name, plot; edit = nothing)
    fig = Grafico.figure(plot)
    screen = offline_screen(fig)
    parts = [frames(first_messages(screen); hello = true)]
    entry = Dict{String,Any}("name" => name, "code" => repr(plot))
    if edit !== nothing
        steps = motion_frames(screen, fig, edit.plot, plot)
        append!(parts, steps)
        entry["edit"] = Dict{String,Any}("call" => edit.call, "code" => repr(edit.plot), "half" => length(steps) ÷ 2)
    end
    save_parts!(entry, parts)
end

scatter_plot = @plot data(rows) * mapping(:x, :y; color = :parity) begin
    visual(Scatter)
    legend(position = :bottom)
end
cell!("scatter", scatter_plot)

fit_plot = @plot data(rows) * mapping(:x, :y) begin
    visual(Scatter)
    f = fit(curve, (a = 1.0, b = 0.0))
    f * visual(Lines)
end
cell!("fit", fit_plot)

plain = @plot data(rows) * mapping(:x, :y) begin
    visual(Scatter)
end
colored = Grafico.set_mapping(plain, 1, :color, :parity)
cell!("edit", plain; edit = (plot = colored, call = "next = Grafico.set_mapping(plot, 1, :color, :parity)"))

# The stream: two lines whose points the page computes for every frame and sends to the viewer as
# `update_plot_buffer` messages, which replace the positions of one plot. Julia records the figure and
# the id of each line in the viewer.
function stream_cell!()
    xs = collect(Float32, range(0, 4π; length = 2))
    fig = Makie.Figure(size = SIZE)
    ax = Makie.Axis(fig[1, 1]; xlabel = "Phase (rad)", ylabel = "Voltage (V)")
    lines = [Makie.lines!(ax, Makie.Point2f.(xs, 0); color, linewidth = 1.5) for color in (:dodgerblue, :darkorange)]
    Makie.limits!(ax, 0, 4π, -2.5, 1.5)
    msgs = first_messages(offline_screen(fig))
    sent = Set(m["plot"]["id"] for m in msgs if m["op"] == "upsert_plot")
    ids = map(lines) do line
        id = only(UInt64(objectid(p)) for p in Makie.collect_atomic_plots(line) if UInt64(objectid(p)) in sent)
        string(id; base = 16)
    end
    save_parts!(Dict{String,Any}("name" => "stream", "ids" => ids), [frames(msgs; hello = true)])
end
stream_cell!()

# JSON of strings, integers and dictionaries, the only values the cells hold.
json(io, s::AbstractString) = (print(io, '"'); foreach(c -> c == '"' ? print(io, "\\\"") : c == '\\' ? print(io, "\\\\") :
    c < ' ' ? print(io, "\\u", string(UInt16(c); base = 16, pad = 4)) : print(io, c), s); print(io, '"'))
json(io, n::Integer) = print(io, n)
json(io, d::AbstractDict) = (print(io, '{'); join(io, (sprint(json, k) * ":" * sprint(json, v) for (k, v) in d), ','); print(io, '}'))
json(io, v::AbstractVector) = (print(io, '['); join(io, (sprint(json, x) for x in v), ','); print(io, ']'))
open(io -> json(io, cells), joinpath(outdir, "cells.json"), "w")
