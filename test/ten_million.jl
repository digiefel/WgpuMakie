# Plots with 10 million points look the same when the viewer leaves out what is hidden. Without a graphics card it takes 7 minutes,
# so `runtests.jl` leaves it out: julia --project=. test/ten_million.jl
using Test
using WgpuMakie
using WgpuMakie: Description, describe!, Desktop
include("core.jl")

const DEVICE = Desktop.device()
const COUNT = 10_000_000
include("open_viewer.jl")

# Each function returns a figure and a function that moves it to another view.
function axis(draw!, before, after)
    fig = Figure(size = (1000, 600))
    ax = Axis(fig[1, 1]; limits = before)
    draw!(ax)
    return fig, () -> limits!(ax, after...)
end
function space(draw!)
    fig = Figure(size = (1000, 600))
    ax = LScene(fig[1, 1]; show_axis = false)
    draw!(ax)
    return fig, () -> Makie.rotate_cam!(ax.scene, 0.0, 0.7, 0.0)
end

random() = Makie.Random.Xoshiro(1)
# A wave with four peaks of a single point, which must not get lost.
function wave()
    y = Float32[sin(20i / COUNT) for i in 1:COUNT]
    y[round.(Int, [0.125, 0.375, 0.625, 0.875] .* COUNT)] .= 5
    return y
end
# A ball of 3,000 turns, whose front hides its back.
ball() = [Point3f(cos(6000pi * t) * sin(pi * t), sin(6000pi * t) * sin(pi * t), cos(pi * t)) for t in range(0, 1; length = COUNT)]
# A line that goes to and fro all over the plane. No point can be left out, so millions of them are in the picture.
all_over() = [Point2f(1000 * mod(i / 4000, 1), i ÷ 4000) + 3 * rand(Makie.Random.Xoshiro(i), Point2f) for i in 1:COUNT]

figures = [
    "a line in a plane, noise" => () -> axis(ax -> lines!(ax, 1:COUNT, randn(random(), Float32, COUNT)), (0, COUNT, -6, 6), (0.3COUNT, 0.35COUNT, -4, 4)),
    "a line in a plane, a wave with four peaks" => () -> axis(ax -> lines!(ax, 1:COUNT, wave()), (0, COUNT, -2, 6), (0.37COUNT, 0.38COUNT, -2, 6)),
    "a line in a plane, all over it" => () -> axis(ax -> lines!(ax, all_over(); linewidth = 0.5), (0, 1000, 0, 600), (200, 1200, 900, 1500)),
    "markers in a plane" => () -> axis(ax -> scatter!(ax, randn(random(), Point2f, COUNT); color = 1:COUNT, markersize = 5), (-4, 4, -4, 4), (-1, 0.5, -0.5, 1)),
    "markers in space" => () -> space(ax -> scatter!(ax, randn(random(), Point3f, COUNT); color = 1:COUNT, markersize = 5)),
    "a line in space" => () -> space(ax -> lines!(ax, ball(); color = 1:COUNT)),
]
# The pixels that anyone would see differ. At the antialiased edge of a thinned line, a pixel can differ a little.
count_different(a, b) = count(((p, q),) -> maximum(abs.(Int.(p) .- Int.(q))) > 130, zip(a, b))

@testset "10M points: $name" for (name, make) in figures
    fig, move! = make()
    whole, parts = OpenViewer(fig, typemax(Int)), OpenViewer(fig, 0)
    ## The viewer leaves out what the last picture hid, so it needs one to begin with.
    draw!(parts, fig)
    @testset "$view" for view in ("the first view", "the next view")
        expected, seen = draw!(whole, fig), draw!(parts, fig)
        @test count_different(seen, expected) < 0.001 * length(seen)
        @test count(!=(expected[1]), expected) > 1000
        ## Right after a move, the viewer also draws what comes into sight. The next picture needs less.
        @test draw!(parts, fig) == seen
        drawn = count_drawn(parts)
        @test !isempty(drawn) && all(((visible, missing),) -> 0 < visible < 0.9COUNT && missing == 0, drawn)
        move!()
    end
    GC.gc()
end
