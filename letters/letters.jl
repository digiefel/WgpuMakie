# The letter as a marker: today's outline shader, and the same outline as plain triangles (the way of `:cross` and `:utriangle`).
using WgpuMakie, Random, Printf; using WgpuMakie: Makie; using .Makie
const W = WgpuMakie
function contours(pieces)   # the corners of each closed part of the outline
    parts = Vector{Point2f}[]; here = nothing
    for (a, _, b) in pieces
        here == a || push!(parts, Point2f[])
        push!(parts[end], Point2f(a)); here = b
    end
    filter(p -> length(p) >= 3, parts)
end
area(p) = sum(p[i][1] * p[mod1(i + 1, end)][2] - p[mod1(i + 1, end)][1] * p[i][2] for i in eachindex(p)) / 2
inside(q, p) = isodd(count(i -> (a = p[i]; b = p[mod1(i + 1, end)]; (a[2] > q[2]) != (b[2] > q[2]) && q[1] < (b[1] - a[1]) * (q[2] - a[2]) / (b[2] - a[2]) + a[1]), eachindex(p)))
function letter_triangles(atlas, marker, font)
    _, marker, font = Makie.get_marker_hash(atlas, marker, font)
    parts = contours(W.outline_pieces(W._atlas_outline(atlas, marker, font)))
    depth = [count(j -> j != i && inside(parts[i][1], parts[j]), eachindex(parts)) for i in eachindex(parts)]
    out = Vec3f[]
    for i in findall(iseven, depth)
        group = [parts[i]; [parts[j] for j in eachindex(parts) if depth[j] == depth[i] + 1 && inside(parts[j][1], parts[i])]]
        group = vcat([parts[i]], [parts[j] for j in eachindex(parts) if depth[j] == depth[i] + 1 && inside(parts[j][1], parts[i])])
        corners = reduce(vcat, group); first_of = cumsum([0; length.(group)])
        is_side(a, b) = (g = searchsortedlast(first_of, a - 1); g == searchsortedlast(first_of, b - 1) && (n = length(group[g]); mod(a - b, n) in (1, n - 1)))
        for face in Makie.GeometryBasics.earcut_triangulate(group)
            a, b, c = convert.(Int, Tuple(face))
            k = (is_side(b, c) ? 0 : 1) + (is_side(c, a) ? 0 : 2) + (is_side(a, b) ? 0 : 4)
            append!(out, (Vec3f(corners[v]..., k) for v in (a, b, c)))
        end
    end
    out
end
const AS_TRIANGLES = Ref(false)
const old = W.triangles_of
@eval W function triangles_of(atlas, marker::Char, font); Main.AS_TRIANGLES[] ? Main.letter_triangles(atlas, marker, font) : Vec3f[]; end
function figure(n, size, place; window = (1194, 791), kw...)
    r = Xoshiro(1); fig = Figure(size = window, figure_padding = 0); ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1)); hidedecorations!(ax)
    at = place == :curve ? [Point2f(i / n, .5 + .35sin(12i / n) + .03randn(r)) for i in 1:n] : [Point2f(rand(r), rand(r)) for _ in 1:n]
    p = scatter!(ax, at; marker = 'a', markersize = size, color = [RGBf(.3 + .6rand(r), .3 + .5rand(r), .8rand(r)) for _ in 1:n], kw...)
    fig, ax, p
end
