# The messages of two figures with axes, A and B.
using WgpuMakie, Makie, MsgPack
function figure(which)
    fig = Figure(size = (600, 400))
    t = range(0, 10, length = 200); s = range(0, 10, length = 21)
    f = which == 1 ? (x -> sin(x)) : (x -> 3exp(-x / 4) * cos(2x))
    ax = Axis(fig[1, 1], title = which == 1 ? "Free pendulum" : "Damped pendulum", xlabel = "time (s)", ylabel = "angle (rad)")
    band!(ax, t, f.(t) .- 0.3, f.(t) .+ 0.3; color = which == 1 ? (:steelblue, 0.3) : (:darkorange, 0.3))
    lines!(ax, t, f.(t); linewidth = which == 1 ? 3 : 2, color = which == 1 ? :steelblue : :darkorange)
    scatter!(ax, s, f.(s); color = which == 1 ? :white : :black, markersize = which == 1 ? 12 : 8, strokewidth = 1.5, strokecolor = :black)
    fig
end
for which in 1:2
    fig = figure(which); out = Vector{UInt8}[]
    s = WgpuMakie.display_in_client(b -> push!(out, copy(b)), fig; size = (600, 400), toolbar = false)
    k = -1; while k != length(out); k = length(out); sleep(1); end
    b = reduce(vcat, out); write("plot_$which.bin", b); close(s)
    i = 1; ops = String[]
    while i < length(b); l = reinterpret(UInt32, b[i:i+3])[1]; m = MsgPack.unpack(b[i+4:i+3+l]); i += 4 + l
        for x in get(m, "messages", [m]); push!(ops, x["op"]); x["op"] == "hello" && println(x); if x["op"] == "upsert_plot"; q = x["plot"]["primitive"]; println(q["kind"], " ", x["plot"]["visible"], " ", q["positions"]["len"], " ", haskey(q["positions"], "bytes"), " ", get(q, "sdf_shape", ""), " ", q["colors"]["kind"], " ", x["plot"]["space"]); end; end; end
    println(Dict(o => count(==(o), ops) for o in ops), " ", length(b))
end
using CairoMakie; for w in 1:2; CairoMakie.save("cairo_$w.png", figure(w); px_per_unit = 2); end
