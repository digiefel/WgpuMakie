# The messages of two figures with axes, A and B.
using WgpuMakie, Makie, MsgPack
function figure(which)
    fig = Figure(size = (600, 400))
    ax = Axis(fig[1, 1]; limits = (0, 6, 0, 4)); hidedecorations!(ax); hidespines!(ax)
    a, b = which == 1 ? ("Square", "Circle") : ("Circle", "Square")
    text!(ax, 3, 3.1; text = which == 1 ? "Text" : "Morph", fontsize = 90, align = (:center, :center), color = which == 1 ? :steelblue : :darkorange)
    text!(ax, 3, 1.8; text = which == 1 ? "one letter bends into another" : "each outline becomes the next one", fontsize = 28, align = (:center, :center))
    text!(ax, 3, 0.7; text = which == 1 ? L"(a + b)^2" : L"a^2 + 2ab + b^2", fontsize = 48, align = (:center, :center))
    fig
end
for which in 1:2
    fig = figure(which); out = Vector{UInt8}[]
    s = WgpuMakie.display_in_client(b -> push!(out, copy(b)), fig; size = (600, 400), toolbar = false)
    k = -1; while k != length(out); k = length(out); sleep(1); end
    b = reduce(vcat, out); write("text_$which.bin", b); close(s)
    i = 1; ops = String[]
    while i < length(b); l = reinterpret(UInt32, b[i:i+3])[1]; m = MsgPack.unpack(b[i+4:i+3+l]); i += 4 + l
        for x in get(m, "messages", [m]); push!(ops, x["op"]); x["op"] == "hello" && println(x); if x["op"] == "upsert_plot"; q = x["plot"]["primitive"]; println(q["kind"], " ", x["plot"]["visible"], " ", q["positions"]["len"], " ", haskey(q["positions"], "bytes"), " ", get(q, "sdf_shape", ""), " ", q["colors"]["kind"], " ", x["plot"]["space"]); end; end; end
    println(Dict(o => count(==(o), ops) for o in ops), " ", length(b))
end
