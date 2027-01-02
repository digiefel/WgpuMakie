# 'a' as a marker, 2388 x 1582: opaque letters with `aaa` alone and with `gbaa` alone. The limits move in each frame. Times as a window draws them: the picture is read back after 5 frames, and that time is taken off.
#     julia --project=<env> time.jl <T>
include("letters.jl"); using Statistics; D = W.Desktop; W.activate!(; visible = false, px_per_unit = 2); const T = ARGS[1]
covered() = time() - mtime("$T/live-trial/err.txt") > 1.5
function one(n, size, place, way; save_as = nothing, kw...)
    AS_TRIANGLES[] = false; W.activate!(; visible = false, px_per_unit = 2, aaa = way == :aaa, gbaa = way == :gbaa, fxaa = false, ftbc = false); GC.gc(); fig, ax, p = figure(n, size, place; kw...); s = display(fig); isnothing(save_as) ? Makie.colorbuffer(s) : save(save_as, fig; px_per_unit = 2); k = 0
    step!() = (k += 1; x = 0.02f0 * sin(0.3f0 * k); limits!(ax, x, 1 + x, 0, 1); @lock W.FIGURE_LOCK begin; W.tell_library!(s); D.draw!(s.drawing, s.picture, 2f0); end)
    frames(m) = (b = @elapsed(begin; for _ in 1:m; step!(); end; D.pixels(s.picture); end); (b - minimum(@elapsed(D.pixels(s.picture)) for _ in 1:2)) / m * 1000)
    while !covered(); sleep(0.5); end
    a = (step!(); copy(D.pixels(s.picture))); step!(); D.pixels(s.picture) == a && error("the letters stand still")
    first_ = frames(1); ms = first_ > 200 ? median(frames(1) for _ in 1:3) : (frames(5); median(frames(5) for _ in 1:6)); close(s); return ms
end
if length(ARGS) > 1   # the pictures of both ways, to look at
    for size in (9, 60), way in (:aaa, :gbaa); one(1000, size, :anywhere, way; save_as = "$T/letters/$size-$way.png"); end; println("PICTURES"); exit()
end
one(1000, 9, :anywhere, :aaa); one(1000, 9, :anywhere, :gbaa)
for (alpha, sizes) in ((1.0, (5, 9, 20, 60)),), size in sizes, place in (:anywhere, :curve)
    slow = Set{Symbol}()
    for n in (1_000, 10_000, 100_000, 1_000_000)
        n == 1_000_000 && size != 9 && continue
        ms = Dict(w => Float64[] for w in (:aaa, :gbaa)); why = Dict(w => w in slow ? "skipped" : "" for w in (:aaa, :gbaa))
        for _ in 1:2, w in (:aaa, :gbaa)
            isempty(why[w]) || continue
            try; push!(ms[w], one(n, size, place, w; (alpha == 1 ? (;) : (; alpha))...)); catch e; why[w] = "FAILED " * first(sprint(showerror, e), 150); end
        end
        for w in (:aaa, :gbaa); !isempty(ms[w]) && maximum(ms[w]) > 1000 && push!(slow, w); end
        t(w) = isempty(why[w]) ? join((@sprintf("%.2f", x) for x in ms[w]), " ") : why[w]
        println("alpha $alpha | size $size | $place | $n | $(t(:aaa)) | $(t(:gbaa))"); flush(stdout)
    end
end
println("LETTERS-DONE")
