# Compile the layout of a few figures, and save where Makie puts each block after `resize!`. `test_zoom.mjs` runs the compiled functions
# in Chromium and compares.
#
#     julia --project=gen/functions gen/functions/test_layout.jl <folder>
#     node gen/functions/test_zoom.mjs <folder>
using Makie, Random
include("compile.jl")
include("choices.jl")
include("layout.jl")

function grids()
    figure = Figure()
    Axis(figure[1, 1]; ylabel = "y")
    Axis(figure[1, 2]; title = "title")
    inner = figure[2, 1:2] = GridLayout()
    Axis(inner[1, 1])
    Axis(inner[1, 2]; width = 150)
    Colorbar(inner[1, 3])
    Label(figure[0, :], "Label")
    colsize!(figure.layout, 1, Relative(0.4))
    return figure
end
function aspects()
    figure = Figure()
    Axis(figure[1, 1]; aspect = 1)
    Axis(figure[1, 2]; aspect = DataAspect(), limits = (0, 3, 0, 1))
    Axis(figure[2, 1:2]; alignmode = Outside(10))
    colsize!(figure.layout, 1, Aspect(1, 1.5))
    return figure
end
function other_blocks()
    figure = Figure()
    lines!(Axis(figure[1, 1]), 1:10; label = "line")
    Axis3(figure[1, 2])
    PolarAxis(figure[2, 1])
    axislegend(content(figure[1, 1]))
    Legend(figure[2, 2], content(figure[1, 1]))
    Slider(figure[3, :])
    return figure
end

folder = ARGS[1]
prepared(make) = (figure = make(); Makie.update_state_before_display!(figure); figure)
observables(figure) = [block.layoutobservables for block in blocks_of(figure.layout)]
bytes(values) = bytes2hex(collect(reinterpret(UInt8, values)))

# Makie's own results come first, before `makie_changes.jl` replaces anything.
for make in (grids, aspects, other_blocks)
    figure = prepared(make)
    generator = MersenneTwister(1)
    open(joinpath(folder, "layout_$make.txt"), "w") do file
        for _ in 1:200
            width, height = rand(generator, 300:1600), rand(generator, 300:1200)
            resize!(figure, width, height)
            ## At some sizes `resize!` stops before the grid has used the last space for the labels. One more round brings that.
            GridLayoutBase.update!(figure.layout)
            input = Float32[width; height; [getfield(x.protrusions[], side) for x in observables(figure) for side in (:left, :right, :bottom, :top)]]
            areas = Rect2i[block.scene.viewport[] for block in blocks_of(figure.layout) if block isa Axis]
            println(file, bytes(input), " ", bytes([x.computedbbox[] for x in observables(figure)]), bytes(areas))
        end
    end
end

include("makie_changes.jl")
for make in (grids, aspects, other_blocks)
    ## The functions are newer than this loop.
    name, path = Symbol(:layout_, make), joinpath(folder, "layout_$make.wasm")
    f, types, chosen = Base.invokelatest(layout_function, Base.invokelatest(prepared, make), name)
    seconds = @elapsed Base.invokelatest(compile_for_page, path, [(f, types)]; choices = chosen)
    println(rpad(name, 22), round(seconds; digits = 1), " s, ", filesize(path), " bytes")
end
