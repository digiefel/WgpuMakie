# The figures of the wind tunnel, from the program of examples/11_fluid.jl.
include("../../scripts/page.jl")
set_theme!()
include_string(@__MODULE__, readuntil(joinpath(EXAMPLES, "11_fluid.jl"), "\nfigure, "), "11_fluid.jl")
for (name, count) in ("100-thousand" => 100_000, "1-million" => 1_000_000, "4-million" => 4_000_000)
    figure, _ = wind_tunnel(few(count); size = (800, 400))
    save_page("wind-tunnel/$name-points", figure)
end

## The card in the gallery is small, and a phone draws it too: so it has few and large markers. Those in a tunnel with fewer cells move for less work.
let (figure, _) = wind_tunnel(10_000; width = 320, height = 200, size = (640, 400))
    plot = only(only(filter(block -> block isa Axis, figure.content)).scene.plots)
    plot.marker, plot.markersize = :circle, 5
    save_page("wind-tunnel/card", figure)
end
