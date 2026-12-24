# Compile what a zoom changes in a few plots, and save the points that Makie calculates for the same limits. `test_zoom.mjs` runs the
# compiled functions in Chromium and compares.
#
#     julia --project=gen/functions gen/functions/test_zoom.jl <folder>
#     node gen/functions/test_zoom.mjs <folder>
using Makie, Random, Test
include("compile.jl")
include("zoom.jl")

const PLOTS = [
    :hlines => axis -> hlines!(axis, [0.2, 0.5]; xmax = [0.5, 1.0]),
    :hlines_log => axis -> (axis.xscale = log10; hlines!(axis, [0.2, 0.5])),
    :vlines => axis -> vlines!(axis, [2.0, 2.5]),
    :ablines => axis -> ablines!(axis, [0.2], [0.5]),
]
make_axis() = (figure = Figure(); axis = Axis(figure[1, 1]; limits = (1, 10, -1, 1)); lines!(axis, 1 .. 10, sin); axis)

folder = ARGS[1]
for (name, make) in PLOTS
    axis = make_axis()
    plot = only(make(axis).plots)
    Makie.update_state_before_display!(Makie.root(axis.scene))
    f = zoom_function(plot, Symbol(:zoom_, name))
    path = joinpath(folder, "zoom_$name.wasm")
    ## The function is newer than this loop.
    seconds = @elapsed Base.invokelatest(compile_for_page, path, [(f, Tuple{Ptr{UInt8}, Ptr{UInt8}})])
    println(rpad(name, 12), round(seconds; digits = 1), " s, ", filesize(path), " bytes")
    generator = MersenneTwister(1)
    open(joinpath(folder, "zoom_$name.txt"), "w") do file
        for _ in 1:200
            low, width = Vec2d(1e-3 + 10rand(generator), 2rand(generator) - 1), exp10.(1 .- 2 .* rand(generator, Vec2d))
            limits!(axis, low[1], low[1] + width[1], low[2], low[2] + width[2])
            points = plot.attributes[:positions_transformed_f32c][]
            limits = Makie.parent_scene(plot).compute[:axis_limits][]
            println(file, bytes2hex(reinterpret(UInt8, [limits])), " ", bytes2hex([reinterpret(UInt8, [length(points)]); reinterpret(UInt8, points)]))
        end
    end
end

# A plot whose functions Julia chooses only while they run gives an error, and no file.
axis = make_axis()
plot = first(vspan!(axis, [2.2], [2.5]).plots).plots[1]
Makie.update_state_before_display!(Makie.root(axis.scene))
f = zoom_function(plot, :zoom_vspan)
@test_throws ErrorException compile_for_page(joinpath(folder, "zoom_vspan.wasm"), [(f, Tuple{Ptr{UInt8}, Ptr{UInt8}})])
@test !isfile(joinpath(folder, "zoom_vspan.wasm"))
