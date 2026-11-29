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
# the cells with their code and the byte size of each part. A live cell gets its figure and the ids
# of the plots whose data the page computes.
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

# A live cell: the page computes the data of some plots and sends each plot to the viewer again. Julia
# records the figure, with limits and color ranges fixed, and the id in the viewer of each plot that
# the page changes; `plots` names them, each a primitive plot such as the mesh of a barplot.
function live_cell!(name, fig, plots; info...)
    msgs = first_messages(offline_screen(fig))
    sent = Set(m["plot"]["id"] for m in msgs if m["op"] == "upsert_plot")
    ids = Dict{String,Any}()
    for (key, plot) in plots
        id = UInt64(objectid(plot))
        id in sent || error("the plot `$key` of the cell `$name` was not sent to the viewer")
        ids[key] = string(id; base = 16)
    end
    save_parts!(Dict{String,Any}("name" => name, "live" => ids, (string(k) => v for (k, v) in info)...),
        [frames(msgs; hello = true)])
end
atomic(plot, type) = only(p for p in Makie.collect_atomic_plots(plot) if p isa type)

# The stream: two lines whose points the page computes for every frame and sends as
# `update_plot_buffer` messages, which replace only the positions.
let xs = collect(Float32, range(0, 4π; length = 2))
    fig = Makie.Figure(size = SIZE)
    ax = Makie.Axis(fig[1, 1]; xlabel = "Phase (rad)", ylabel = "Voltage (V)")
    a, b = [Makie.lines!(ax, Makie.Point2f.(xs, 0); color, linewidth = 1.5) for color in (:dodgerblue, :darkorange)]
    Makie.limits!(ax, 0, 4π, -2.5, 1.5)
    live_cell!("stream", fig, ("a" => atomic(a, Lines), "b" => atomic(b, Lines)))
end

# Points colored by a value: the page moves 4,000 points and sets the value of each, its radius.
let n = 4000
    fig = Makie.Figure(size = SIZE)
    ax = Makie.Axis(fig[1, 1]; aspect = Makie.DataAspect(), xlabel = "x", ylabel = "y")
    points = Makie.scatter!(ax, rand(Makie.Point2f, n); color = rand(Float32, n), colorrange = (0, 1.1),
        colormap = :magma, markersize = 3)
    Makie.limits!(ax, -1.25, 1.25, -1.25, 1.25)
    live_cell!("points", fig, ("points" => atomic(points, Scatter),))
end

# A heatmap: the page sets the value of each cell, the field of two wave sources.
let nx = 160, ny = 120, xs = range(-4, 4; length = nx), ys = range(-3, 3; length = ny)
    fig = Makie.Figure(size = SIZE)
    ax = Makie.Axis(fig[1, 1]; aspect = Makie.DataAspect(), xlabel = "x (m)", ylabel = "y (m)")
    field = Makie.heatmap!(ax, xs, ys, zeros(Float32, nx, ny); colorrange = (-2, 2), colormap = :RdBu)
    Makie.Colorbar(fig[1, 2], field; label = "Amplitude")
    live_cell!("heatmap", fig, ("field" => atomic(field, Makie.Heatmap),); x = [first(xs), last(xs)], y = [first(ys), last(ys)])
end

# A surface in a 3D scene: the page sets its heights, normals and colors. The viewer rotates the scene
# without Julia.
let xs = range(-4, 4; length = 70)
    fig = Makie.Figure(size = SIZE)
    scene = Makie.LScene(fig[1, 1]; show_axis = true)
    surface = Makie.surface!(scene, xs, xs, zeros(Float32, 70, 70); colorrange = (-1, 1), colormap = :viridis)
    live_cell!("surface", fig, ("surface" => atomic(surface, Makie.Surface),))
end

# Bars: the page sets the height of each bar by moving the top corners of its rectangle.
let n = 12
    fig = Makie.Figure(size = SIZE)
    ax = Makie.Axis(fig[1, 1]; xlabel = "Channel", ylabel = "Counts", xticks = 1:n)
    bars = Makie.barplot!(ax, 1:n, fill(5.0f0, n); color = :teal)
    Makie.limits!(ax, 0.3, n + 0.7, 0, 10)
    live_cell!("bars", fig, ("bars" => atomic(bars, Makie.Mesh),); bars = n)
end

# JSON of the values that the cells hold.
json(io, s::AbstractString) = (print(io, '"'); foreach(c -> c == '"' ? print(io, "\\\"") : c == '\\' ? print(io, "\\\\") :
    c < ' ' ? print(io, "\\u", string(UInt16(c); base = 16, pad = 4)) : print(io, c), s); print(io, '"'))
json(io, n::Integer) = print(io, n)
json(io, x::AbstractFloat) = print(io, Float64(x))
json(io, d::AbstractDict) = (print(io, '{'); join(io, (sprint(json, k) * ":" * sprint(json, v) for (k, v) in d), ','); print(io, '}'))
json(io, v::AbstractVector) = (print(io, '['); join(io, (sprint(json, x) for x in v), ','); print(io, ']'))
open(io -> json(io, cells), joinpath(outdir, "cells.json"), "w")
