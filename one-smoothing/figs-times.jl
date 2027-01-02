# Times the realistic figures of `figs.jl` at the size of a full screen, 3024 x 1720. In 2D the axis moves in each frame, in 3D the camera turns.
#   julia --project=<checkout> figs-times.jl <version> <file for the results>        with MSAA=1 for msaa
ENV["FIGS_ONLY"] = "1"
include("frames.jl"); const THIN = get(ENV, "THIN", "") == "1"; include(THIN ? "thin.jl" : "figs.jl")   # THIN=1: the figures with lines 0.5 wide
const FILE = ARGS[2]
for (name, draw_in!) in pairs(FIGS)
    string(name) in split(get(ENV, "ONLY", join(keys(FIGS), ",")), ",") || continue
    make = THIN ? fig -> draw_in!(fig, 0.5) : draw_in!
    fig = Figure(size = (1512, 860)); make(fig); axis = content(fig[1, 1]); Makie.update_state_before_display!(fig)
    frames = Frames(fig, 2); i = 0
    move! = if axis isa Axis
        r = axis.finallimits[]; o, w = r.origin, r.widths
        () -> (d = 0.0005 * ((i += 1) % 40) * w[1]; limits!(axis, o[1] + d, o[1] + w[1] + d, o[2], o[2] + w[2]))
    else
        () -> rotate_cam!(axis.scene, Vec3d(0, 0.003, 0))
    end
    foreach(_ -> (move!(); draw!(frames); colors_of(frames)), 1:5)
    times = Float64[]; start = time()
    while length(times) < 5 || length(times) < 20 && time() - start < 1
        push!(times, @elapsed((foreach(_ -> (move!(); draw!(frames)), 1:parse(Int, get(ENV, "COUNT", "40"))); colors_of(frames))) / parse(Int, get(ENV, "COUNT", "40")))
    end
    sort!(times); line = join((V, "$(THIN ? "thin " : "")figure $name", round(1000times[cld(end, 2)]; sigdigits = 3), round(1000times[1]; sigdigits = 3)), " | ")
    println(line); open(io -> println(io, line), FILE, "a")
end
