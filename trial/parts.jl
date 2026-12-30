# Never merged. How long each computation for a `scatter!` with 500 of 10M markers in view takes: leave out one at a time. The frames are then wrong, only the times count.
#     julia --project=<checkout> parts.jl <checkout> [points]
using WgpuMakie, Random; const Makie = WgpuMakie.Makie; using .Makie
using WgpuMakie: Description, describe!, Desktop
include(joinpath(ARGS[1], "test", "core.jl"))
const DEVICE = Desktop.device()
include(joinpath(ARGS[1], "test", "open_viewer.jl"))
const N = length(ARGS) > 1 ? parse(Int, ARGS[2]) : 10_000_000
const OUT = Set{Symbol}()
Core.eval(ViewerCore, :(const OUT = $OUT))
@eval ViewerCore begin
    skips(name) = name in OUT
    function dispatch_lists!(core::At{Core}, selection::At{Selection})
        groups = cld(selection.count, TESTED)
        for (step, count) in enumerate((cld(groups, 32), 1, groups))
            step == 3 && selection.is_sorted && break
            skips((:list_count, :list_add, :list_write)[step]) && continue
            dispatch!(core.commands, list_pipeline!(core), selection.list_group, count, step)
        end
        return nothing
    end
    function find_nearest!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, features::Features)
        core.nearest_of = plot.selection.bits
        list, (columns, rows) = core.commands, tiles(core)
        skips(:clear_places) || dispatch!(list, farthest_pipeline!(core), core.farthest_group, columns, rows, 2)
        skips(:find_nearest) || dispatch!(list, pipeline_for!(core, plot, kind, kind.shader, features), plot.selection.block_group, cld(plot.selection.count, TESTED))
        return nothing
    end
    function sort_visible!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, tests::Features)
        groups = cld(plot.selection.count, TESTED)
        for (step, count) in enumerate((groups, 1, groups))
            skips((:sort_count, :sort_add, :sort_place)[step]) && continue
            dispatch!(core.commands, pipeline_for!(core, plot, kind, kind.shader, tests | SORTS), plot.selection.sort_group, count, step)
        end
        return nothing
    end
    @noinline function drop_covered!(core::At{Core}, group::Group)
        figure, list, started = core.figure, core.commands, false
        for i in figure.order
            scene = figure.scenes[i]
            scene.group == group.scene || continue
            for k in scene.plots
                plot = figure.plots[k]
                plot.keeps_nearest && core.nearest_of != plot.selection.bits && is_in(group, scene, plot) && is_drawn(core, scene, plot) || continue
                started || compute!(list)
                started = true
                kind = KINDS[plot.kind]
                tests = test_features(plot, features_of(core, plot))
                find_nearest!(core, plot, kind, find_features(core, plot, tests))
                skips(:drop) || dispatch!(list, pipeline_for!(core, plot, kind, kind.shader, tests | DROPS), plot.selection.drop_group, cld(plot.selection.count, TESTED))
            end
        end
        return nothing
    end
    @noinline function test_pieces!(core::At{Core}, group::Group)
        figure, list, (columns, rows) = core.figure, core.commands, tiles(core)
        compute!(list)
        skips(:farthest) || dispatch!(list, farthest_pipeline!(core), core.farthest_group, columns, rows)
        for i in figure.order
            scene = figure.scenes[i]
            scene.group == group.scene || continue
            for k in scene.plots
                plot = figure.plots[k]
                plot.way == IN_PARTS && is_in(group, scene, plot) && is_drawn(core, scene, plot) || continue
                kind = KINDS[plot.kind]
                tests = test_features(plot, features_of(core, plot))
                plot.keeps_nearest && core.nearest_of != plot.selection.bits && find_nearest!(core, plot, kind, find_features(core, plot, tests))
                skips(:test) || dispatch!(list, pipeline_for!(core, plot, kind, kind.shader, tests), plot.selection.test, cld(plot.selection.count, TESTED))
                dispatch_lists!(core, plot.selection)
                is_sorted(plot) && sort_visible!(core, plot, kind, tests)
            end
        end
        return nothing
    end
end
median(x) = sort(x)[cld(length(x), 2)]
const ALL = [:clear_places, :find_nearest, :drop, :farthest, :test, :list_count, :list_add, :list_write, :sort_count, :sort_add, :sort_place]
for shape in ("wave", "random order")
    r = Xoshiro(1)
    points = [Point2f(i - N ÷ 2, 0.5 + 0.3sin(20i / N) + 0.05randn(r)) for i in 1:N]
    shape == "wave" || shuffle!(r, points)
    fig = Figure(size = (1512, 860)); ax = Axis(fig[1, 1])
    scatter!(ax, points; color = :royalblue, markersize = 9)
    description, picture = Description(), Desktop.Picture(DEVICE, 3024, 1720)
    core, figure = ViewerCore.Viewer(), Desktop.Figure(DEVICE, picture)
    function show!(i)
        limits!(ax, -250 + 0.25i, 250 + 0.25i, 0, 1)
        Desktop.run!(figure, picture, ViewerCore.read!(core, copy(describe!(description, fig))).words, description.new_arrays)
        Desktop.run!(figure, picture, ViewerCore.draw!(core, 3024, 1720, 2.0f0).words)
    end
    show!(0); println([Int(p.way) for p in ViewerCore.core_of(core).states[1].plots if p.exists && ViewerCore.count_pieces(ViewerCore.core_of(core), p) == N], " is 1 if in parts")
    for out in ([], ([x] for x in ALL)..., ALL, [])
        empty!(OUT)
        foreach(i -> show!(i), 1:3); Desktop.pixels(picture)
        union!(OUT, out)
        times = Float64[]
        for i in 1:12
            push!(times, @elapsed((show!(4 + 2i); show!(5 + 2i); Desktop.pixels(picture))) / 2)
        end
        println(shape, " | without ", isempty(out) ? "nothing" : length(out) > 1 ? "all of these" : out[1], " | ", round(1000median(times); digits = 1), " | ", round(1000minimum(times); digits = 1)); flush(stdout)
    end
end
