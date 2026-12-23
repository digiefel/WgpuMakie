# The core manages its own memory: see `src/viewer/memory.jl`.
using Test
using WgpuMakie
using WgpuMakie: Description, describe!
include("core.jl")
using .ViewerCore: List, Region, new_list!, new!, give_back!, sort_list!, Ranked, find, put!, let_go!

# A region on its own, in memory that Julia keeps for it.
function with_region(f)
    memory = Ref(Region())
    GC.@preserve memory begin
        region = ViewerCore.At{Region}(UInt64(pointer_from_objref(memory)))
        try
            f(region)
        finally
            let_go!(region)
        end
    end
end
# How many bytes the blocks of a region have.
function size_of(region)
    bytes = 0
    for first in (region.block, region.spare)
        while first != 0
            bytes += ViewerCore.load(Int, first + 8)
            first = ViewerCore.load(UInt64, first)
        end
    end
    return bytes
end

@testset "The memory of the core" begin
    @testset "Lists grow side by side, and a fault stops a read outside of one" begin
        with_region() do region
            lists = [new_list!(Int, region) for _ in 1:3]
            for i in 1:10_000, (k, list) in enumerate(lists)
                push!(list, k * i)
            end
            @test all(collect(Int, list[i] for i in 1:length(list)) == k .* (1:10_000) for (k, list) in enumerate(lists))
            @test_throws "outside" lists[1][10_001]
            @test_throws "outside" lists[1][0]
        end
    end

    @testset "Memory that is given back is used again" begin
        with_region() do region
            list = new_list!(Int, region)
            grow() = (foreach(i -> push!(list, i), 1:10_000); give_back!(list))
            grow()
            before = size_of(region)
            foreach(_ -> grow(), 1:100)
            @test size_of(region) == before
            empty!(region)
            list = new_list!(Int, region)
            grow()
            @test size_of(region) == before
        end
    end

    @testset "Sorting keeps the order of equal entries" begin
        with_region() do region
            list, spare = new_list!(Ranked, region), new_list!(Ranked, region)
            entries = [(rand(1:5), rand(1:4), i) for i in 1:500]
            foreach(entry -> push!(list, Ranked(entry...)), entries)
            sort_list!(list, spare)
            @test [(list[i].first, list[i].second, list[i].number) for i in 1:500] == sort(entries)
        end
    end

    @testset "An index finds each key" begin
        with_region() do region
            index = new!(region, ViewerCore.Index(region))
            keys = rand(UInt64, 1000)
            foreach(i -> put!(index, keys[i], i), 1:1000)
            @test all(i -> find(index, keys[i]) == i, 1:1000)
            @test find(index, UInt64(1)) == 0
            put!(index, keys[5], 7)
            @test find(index, keys[5]) == 7
        end
    end

    @testset "A figure that goes on changing needs no more memory, and no garbage collection" begin
        fig = Figure(size = (400, 300))
        ax = Axis(fig[1, 1])
        points = Observable(rand(Point2f, 100))
        scatter!(ax, points)
        description, viewer = Description(), ViewerCore.Viewer()
        ViewerCore.read!(viewer, copy(describe!(Description(; transitions = true), fig)), 2)
        ## Plots come and go, and the figure moves into another one.
        function change!()
            plot = lines!(ax, rand(Point2f, 10))
            points[] = rand(Point2f, 100)
            for _ in 1:2
                message = copy(describe!(description, fig))
                ViewerCore.read!(viewer, message)
                ViewerCore.draw!(viewer, 400, 300, 1.0f0)
                ViewerCore.draw_between!(viewer, 1, 2, 0.5f0, 400, 300, 1.0f0)
                plot in ax.scene.plots && delete!(ax, plot)
            end
        end
        foreach(_ -> change!(), 1:20)
        core = viewer.core
        before = size_of(core.region) + size_of(core.between.region)
        foreach(_ -> change!(), 1:200)
        @test size_of(core.region) + size_of(core.between.region) == before
        frame(moment) = (ViewerCore.draw!(viewer, 400, 300, 1.0f0); ViewerCore.draw_between!(viewer, 1, 2, moment, 400, 300, 1.0f0); nothing)
        frame(0.2f0)
        @test @allocated(frame(0.3f0)) == 0
    end
end
