using WgpuMakie, PNGFiles, WgpuMakie.Colors; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
const DEVICE = Desktop.device(); const WAY, OUT = ARGS
include("figures.jl")
for (i, (name, make)) in enumerate(FIGURES), px in (1, 2)
    fig = make(); target = Desktop.Picture(DEVICE, (px .* size(fig.scene))...); d = WAY == "msaa" ? Description() : Description(; smoothing = Symbol(WAY))
    drawing = Desktop.Figure(DEVICE, target); bytes = copy(describe!(d, fig)); Desktop.tell!(drawing, bytes, d.new_arrays); Desktop.draw!(drawing, target, px); Desktop.draw!(drawing, target, px)
    p = Desktop.pixels(target)
    PNGFiles.save(joinpath(OUT, "$(i)_$(px)_$(WAY).png"), [RGB{Colors.N0f8}(reinterpret.(Colors.N0f8, UInt8.(p[x, y][1:3]))...) for y in axes(p, 2), x in axes(p, 1)])
end
