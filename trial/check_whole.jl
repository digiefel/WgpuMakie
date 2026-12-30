# Never merged: whether a plot that is drawn whole, in one color and with opacity 0.3, gives a complete frame at each size. Works on main too.
#     julia --project=<checkout> check_whole.jl
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device()
for n in (haskey(ENV, "QUICK") ? (1000,) : (1_000_000, 3_000_000, 10_000_000))
    fig = Figure(size = (1512, 860)); ax = LScene(fig[1, 1]; show_axis = false)
    r = Xoshiro(1)
    scatter!(ax, [0.3f0 .* randn(r, Point3f) for _ in 1:n]; color = (:royalblue, 0.3), markersize = 3)
    Makie.update_state_before_display!(fig)
    description, target = Description(), Desktop.Picture(DEVICE, 3024, 1720); drawing = Desktop.Figure(DEVICE, target)
    time = 0.0
    for _ in 1:5
        rotate_cam!(ax.scene, Vec3f(0, 0.01, 0))
        bytes = copy(describe!(description, fig))
        time = @elapsed (Desktop.tell!(drawing, bytes, description.new_arrays); Desktop.draw!(drawing, target, 2); Desktop.pixels(target))
    end
    pixels = Desktop.pixels(target)
    println("scatter! in 3D, one color, opacity 0.3 | 1 x $n | colored pixels $(count(c -> minimum(Int.((c[1], c[2], c[3]))) < 200, pixels)) of $(length(pixels)) | a corner: $(pixels[1, 1]) | ms $(round(1000time; digits = 1))")
    GC.gc()
end
