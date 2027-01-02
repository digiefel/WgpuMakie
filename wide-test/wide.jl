# Times a frame of plots with random properties. The number of a case is the seed of all that is random in it, so every version draws the same plots.
#     julia wide.jl list 1 200                            prints the properties of the cases, draws nothing
#     julia --project=<version> wide.jl <way> 1 50        way: own (each plot as WgpuMakie chooses), whole, or fastpixel (only for scatter! up to size 16)
# A line: way | case | ms per frame | hash of the 5th frame | properties. With SAVE=<folder> it also saves the 5th frame, with SMALL=<n> no case has
# more than n points, with FRAMES=only it stops after the 5th frame. LIVE=<log of a window>: waits while that window draws.
using Random, Printf, Statistics
logspace(r, a, b) = exp(log(a) + rand(r) * (log(b) - log(a)))
const SMALL = parse(Int, get(ENV, "SMALL", "10000000"))
function properties(k)
    r = Xoshiro(k)
    kind = rand(r, (:scatter, :scatter, :scatter, :scatter, :lines, :lines, :linesegments, :meshscatter)); space = kind == :meshscatter ? 3 : rand(r, (2, 2, 2, 3))
    ## A mesh has 12 triangles or more, so there are fewer.
    total = min(logspace(r, 1e3, kind == :meshscatter ? 1e6 : 1e7), SMALL); plots = rand(r, (1, 1, 1, 2, 5, 10)); axes = plots == 1 ? 1 : rand(r, (1, 1, 2, 4)); n = 2max(round(Int, total / plots) ÷ 2, 10)
    return (; kind, space, plots, axes = min(axes, plots), n, place = rand(r, (:anywhere, :one_heap, :groups, :curve)), order = rand(r, (:random, :by_x, :in_blocks)),
        marker = rand(r, (:circle, :circle, :rect, :utriangle, :cross, 'a')), size = round(logspace(r, 1, 30); digits = 1), size_each = rand(r) < 0.15, width = rand(r, (1, 2, 5)), stroke = rand(r) < 0.15,
        color = rand(r, (:one, :each)), alpha = rand(r, (1.0, 1.0, 0.3)), below = rand(r, (:nothing, :nothing, :image, :band, :mesh)), above = rand(r, (:nothing, :nothing, :text, :lines)),
        change = rand(r, space == 2 ? (:nothing, :pan, :zoom, :play, :new_positions, :new_colors, :more_points) : (:nothing, :zoom, :rotation, :play, :new_positions, :new_colors, :more_points)),
        window = rand(r, ((1200, 800), (1728, 1084))), px = rand(r, (1, 2)))
end
describe(c) = join(("$k=$(v isa Tuple ? join(v, 'x') : v isa Char ? "'$v'" : v)" for (k, v) in pairs(c)), " ")
const WAY, FIRST, LAST = ARGS[1], parse(Int, ARGS[2]), parse(Int, ARGS[3])
if WAY == "list"
    foreach(k -> println(k, " | ", describe(properties(k))), FIRST:LAST); exit()
end
using WgpuMakie, WebGPU; using WgpuMakie: Animation, Shader, play!
const D = WgpuMakie.Desktop; const LIVE = get(ENV, "LIVE", "")
visible() = LIVE != "" && time() - mtime(LIVE) < 1.5
# Draws all plots whole. The way is set before the first frame.
WAY == "whole" && @eval WgpuMakie.Desktop function Figure(device::Device, screen)
    f = finalizer(close, Figure(device, @viewer(viewer_figure(device.card::Address, screen.screen::Address)::Address), screen.is_bgra)); set_fewest_pieces!(f, 2^31 - 1); return f
end
# In a box of 1 x 1 or 1 x 1 x 1.
function places(r, c)
    f() = rand(r, Float32); g(s) = s * randn(r, Float32)
    p = [(c.place == :anywhere ? Point3f(f(), f(), f()) : c.place == :one_heap ? Point3f(0.5 + g(0.04), 0.5 + g(0.04), 0.5 + g(0.04)) :
          c.place == :groups ? (q = rand(r, 1:5); Point3f(q / 6 + g(0.03), (2q % 5 + 1) / 6 + g(0.03), q / 6 + g(0.03))) : Point3f((i - 0.5) / c.n, 0.5 + 0.3sinpi(6i / c.n) + g(0.03), 0.5 + 0.3cospi(6i / c.n))) for i in 1:c.n]
    c.order == :by_x ? sort!(p; by = first) : c.order == :in_blocks ? sort!(p; by = q -> (q[1] ÷ 0.02f0, q[2] ÷ 0.02f0)) : c.kind in (:lines, :linesegments) && c.place == :curve ? p : shuffle!(r, p)
    return c.space == 2 ? [Point2f(q[1], q[2]) for q in p] : p
end
move(now, i) = (p = now.positions[i]; (; positions = typeof(p)(mod(p[1] + 0.001f0, 1.0f0), Base.tail(Tuple(p))...)))
function one(k)
    c = properties(k); WAY == "fastpixel" && !(c.kind == :scatter && c.size <= 16 && !c.size_each && !c.stroke) && return nothing
    while visible(); sleep(0.5); end
    r = Xoshiro(k + 1_000_000); figure = Figure(; size = c.window, figure_padding = 10); WgpuMakie.activate!(; visible = false, px_per_unit = c.px)
    axes = [c.space == 2 ? Axis(figure[1, i]; limits = (0, 1, 0, 1)) : LScene(figure[1, i]; show_axis = true) for i in 1:c.axes]; data = [places(r, c) for _ in 1:c.plots]
    for a in axes
        flat = c.space == 2; c.below == :image && image!(a, 0 .. 1, 0 .. 1, rand(r, Float32, 200, 200)); c.below == :mesh && mesh!(a, flat ? Rect2f(0.2, 0.2, 0.5, 0.5) : Rect3f(0.3, 0.3, 0.3, 0.4, 0.4, 0.4); color = (:green, 0.5))
        c.below == :band && (x = range(0, 1, 200); flat ? band!(a, x, 0.3 .+ 0.1sin.(9x), 0.7 .+ 0.1cos.(9x); color = (:orange, 0.5)) : surface!(a, 0 .. 1, 0 .. 1, fill(0.2f0, 50, 50)))
    end
    colors(i) = c.color == :each ? rand(r, Float32, c.n) : Makie.wong_colors()[mod1(i, 7)]
    plots = map(1:c.plots) do i
        look = (; color = colors(i), c.alpha); a = axes[mod1(i, c.axes)]; size = c.size_each ? Float32.(c.size .* (0.5 .+ rand(r, c.n))) : c.size
        c.kind == :scatter ? scatter!(a, data[i]; look..., marker = WAY == "fastpixel" ? FastPixel() : c.marker, markersize = size, strokewidth = c.stroke ? 1 : 0) :
        c.kind == :lines ? lines!(a, data[i]; look..., linewidth = c.width) : c.kind == :linesegments ? linesegments!(a, data[i]; look..., linewidth = c.width) :
            meshscatter!(a, data[i]; look..., marker = Rect3f(-0.5, -0.5, -0.5, 1, 1, 1), markersize = size ./ 1000)
    end
    for a in axes
        q = [0.5f0 .+ 0.4f0 .* Point3f(sin(0.1i), cos(0.13i), sin(0.07i)) for i in 1:300]; c.space == 2 && (q = [Point2f(p[1], p[2]) for p in q])
        c.above == :lines && lines!(a, q; color = :red, linewidth = 3); c.above == :text && text!(a, q[1:50]; text = fill("label", 50))
    end
    c.change == :play && play!(figure, Shader((p => Animation(; elements = move, rate = 120) for p in plots)...))
    screen = display(figure); Makie.colorbuffer(screen); i, t = 0, 0.0
    ## Julia's new arrays are ready before the clock starts: it is WgpuMakie that is timed.
    other = c.change == :new_positions ? [places(r, c) for _ in plots] : data; tints = [[c.color == :each ? rand(r, Float32, c.n) : Makie.wong_colors()[mod1(j + s, 7)] for j in 1:c.plots] for s in 0:1]
    grown = c.change == :more_points ? [[d; places(r, c)[1:min(end, 1000)]] for d in data] : data; both = c.change == :more_points && c.color == :each ? [rand(r, Float32, length(g)) for g in grown] : []
    function step!()
        i += 1; u = (i % 40) / 40
        c.change in (:nothing, :play) && return D.draw_now!(screen.drawing, screen.picture, t += 1 / 120, Float32(c.px))
        c.change == :pan && foreach(a -> limits!(a, 0.1u, 1 + 0.1u, 0, 1), axes)
        c.change == :zoom && foreach(a -> c.space == 2 ? limits!(a, 0.25u, 1 - 0.25u, 0.25u, 1 - 0.25u) : zoom!(a.scene, i % 40 < 20 ? 0.98 : 1 / 0.98), axes)
        c.change == :rotation && foreach(a -> rotate_cam!(a.scene, Vec3d(0, 0.02, 0)), axes)
        for (j, p) in enumerate(plots)
            c.change == :new_positions && Makie.update!(p; arg1 = isodd(i) ? other[j] : data[j]); c.change == :new_colors && Makie.update!(p; color = tints[1 + i % 2][j])
            if c.change == :more_points
                d = isodd(i) ? grown[j] : data[j]; c.color == :each ? Makie.update!(p; arg1 = d, color = isodd(i) ? both[j] : both[j][1:length(d)]) : Makie.update!(p; arg1 = d)
            end
        end
        ## As in a window: what changed goes to the library, which draws. `colorbuffer` would also read the picture back in every frame.
        @lock WgpuMakie.FIGURE_LOCK begin; WgpuMakie.tell_library!(screen); D.draw!(screen.drawing, screen.picture, Float32(c.px)); end; return
    end
    seen = false; julia = 0.0; frames(m) = (julia = @elapsed(for _ in 1:m; while visible(); seen = true; sleep(0.5); end; step!(); end) / m * 1000; D.pixels(screen.picture))
    frames(4); before = copy(D.pixels(screen.picture)); frames(1); picture = copy(D.pixels(screen.picture))
    c.change != :nothing && picture == before && error("the picture doesn't change")
    haskey(ENV, "SAVE") && Makie.save(joinpath(ENV["SAVE"], "$k-$WAY.png"), Makie.colorbuffer(screen)); ms = NaN; own = NaN
    while get(ENV, "FRAMES", "") != "only"
        seen = false; first_ = @elapsed(frames(1)); m = clamp(round(Int, 0.12 / first_), 1, 20); all = first_ > 0.4 ? [(1000first_, julia)] : map(1:3) do _; t = @elapsed(frames(m)); w = julia; return (t - minimum(@elapsed(D.pixels(screen.picture)) for _ in 1:2)) / m * 1000, w; end
        LIVE == "" || sleep(1.1); ms = median(first.(all)); own = median(last.(all)); seen || visible() || break
    end
    close(screen); return ms, own, hash(picture) % UInt32
end
for k in FIRST:LAST
    line = try; x = Base.invokelatest(one, k); x === nothing ? nothing : @sprintf("%d | %.2f | %.2f | %08x", k, x...); catch e; "$k | FAILED | " * first(replace(sprint(showerror, e), '\n' => ' '), 160); end
    line === nothing || println(WAY, " | ", line, " | ", describe(properties(k))); flush(stdout); GC.gc()
end
