# Sum of the frame's textures and all buffers in MB at 3024 x 1720.
include("/tmp/aa/base.jl")
const VC = ViewerCore
function bytes(fig; kw...)
    Makie.update_state_before_display!(fig); d = Description(; kw...); core = VC.Viewer(); t = Dict{Any, Float64}()
    function walk(w)
        w = collect(UInt32, w); i = 1
        while i <= length(w)
            op, n = VC.Operation(w[i]), Int(w[i + 1]); a = w[(i + 2):(i + 1 + n)]
            if op == VC.TEXTURE
                per = Dict(VC.RGBA16 => 8, VC.STENCIL8 => 1, VC.R8 => 1, VC.RG32U => 8)
                t[(:texture, a[1])] = (Int(a[7]) & VC.ONE_PASS != 0 ? 0 : 1) * Float64(a[2]) * a[3] * get(per, VC.Format(a[5]), 4) * a[6]
            elseif op == VC.DROP_TEXTURE; delete!(t, (:texture, a[1]))
            elseif op == VC.BUFFER; t[(:buffer, a[1])] = Float64(a[2])
            elseif op == VC.DROP_BUFFER; delete!(t, (:buffer, a[1])); end
            i += 2 + n
        end
    end
    walk(VC.read!(core, copy(describe!(d, fig))).words)
    for _ in 1:3; walk(VC.draw!(core, 3024, 1720, 2.0f0).words); end
    s(k) = round(sum((v for (key, v) in t if key[1] == k); init = 0.0) / 1e6; digits = 1)
    return "textures $(s(:texture)) MB, buffers $(s(:buffer)) MB"
end
function figure(plot!, k, n; kw...)
    fig = Figure(size = (1512, 860)); ax = Axis(fig[1, 1])
    for j in 1:k; plot!(ax, rand(Point2f, n); kw...); end
    fig
end
opaque = (;); 
ftbcs = hasmethod(Description, Tuple{}, (:ftbc,)) ? (false, true) : (false,)
for ftbc in ftbcs, (what, plot!) in (("lines!", lines!), ("scatter!", scatter!)), (k, n) in ((1, 1000), (1, 1_000_000), (10, 1_000_000), (1000, 1000))
    println(NAME, " | ", ftbc ? "newest first" : "default", " | $what $k x $n | ", bytes(figure(plot!, k, n); (ftbc ? (; ftbc) : (;))...))
end
f = Figure(size = (1512, 860)); barplot!(Axis(f[1, 1]), 1:5); for x in ftbcs; println(NAME, " | ", x ? "newest first" : "default", " | barplot! | ", bytes(f; (x ? (; ftbc = x) : (;))...)); end
