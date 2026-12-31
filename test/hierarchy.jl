@testset "Ten points need no selection buffers" begin
    fig, scene = pixels_scene()
    points = [Point2f(8i, 30) for i in 1:10]
    lines!(scene, points)
    scatter!(scene, points)
    viewer = OpenViewer(fig, 0)
    draw!(viewer, fig)
    plots = filter(p -> p.exists, collect(ViewerCore.core_of(viewer.core).states[1].plots))
    @test length(plots) == 2
    @test all(p -> p.way == ViewerCore.ALL_PIECES && p.selection.count == 0, plots)
end

@testset "Line bounds follow positions, independently of the view and style" begin
    fig, scene = pixels_scene()
    points = [Point2f(x, 50 + 10sin(x)) for x in range(0, 100; length = 30_000)]
    line = lines!(scene, points; color = :red)
    description, viewer = Description(), ViewerCore.Viewer()
    function builds_bounds()
        ViewerCore.read!(viewer, copy(describe!(description, fig)))
        words = ViewerCore.draw!(viewer, 100, 100, 1.0f0).words
        plot = only(ViewerCore.core_of(viewer).states[1].plots)
        at = 1
        while at <= length(words)
            words[at] == UInt32(ViewerCore.DISPATCH) && words[at + 3] == plot.selection.block_group && return true
            at += 2 + words[at + 1]
        end
        return false
    end
    @test builds_bounds()
    @test !builds_bounds()
    line.color = :blue
    @test !builds_bounds()
    translate!(line, 1, 0, 0)
    @test !builds_bounds()
    line[1] = reverse(points)
    @test builds_bounds()
    ViewerCore.drop_frame!(viewer, true)
    @test builds_bounds()
    close(viewer)
    WgpuMakie.forget!(description)
end

@testset "A transparent neighbour leaves the opaque line's selection intact" begin
    fig, scene = pixels_scene()
    lines!(scene, [Point2f(x, 25 + sin(x)) for x in range(0, 100; length = 30_000)])
    viewer = OpenViewer(fig, 0)
    before = draw!(viewer, fig)
    retained = only(count_drawn(viewer))
    @test 0 < first(retained) < 30_000
    lines!(scene, [Point2f(0, 70), Point2f(100, 70)]; color = (:blue, 0.4), linewidth = 5)
    after = draw!(viewer, fig)
    @test only(count_drawn(viewer)) == retained
    @test before[:, 51:end] == after[:, 51:end]
    @test before[:, 1:50] != after[:, 1:50]
end

@testset "A camera change brings a cached marker block into view" begin
    fig = Figure(size = (200, 200))
    ax = LScene(fig[1, 1]; show_axis = false, scenekw = (; camera = scene -> cam3d!(scene; center = false)))
    scatter!(ax, [fill(Point3f(-20, 0, 0), 1024); fill(Point3f(20, 0, 0), 1024)];
        color = [fill(:red, 1024); fill(:blue, 1024)], markersize = 10)
    direct, parts = OpenViewer(fig, typemax(Int)), OpenViewer(fig, 1024)
    for x in (-20, 20, -20)
        update_cam!(ax.scene, Vec3f(x, -2, 2), Vec3f(x, 0, 0))
        expected = draw!(direct, fig)
        @test expected[100, 100][1:3] == (x < 0 ? (255, 0, 0) : (0, 0, 255))
        @test draw!(parts, fig) == expected
        @test only(count_drawn(parts))[1] in 1:1024
    end
end

@testset "Whole line ranges and sparse extrema share one continuous stroke" begin
    ## A narrow leaf has two endpoints and two internal extrema in reverse height order.
    ## A wide one keeps every point. Alternate them across words, workgroups, and partial tails.
    function example(n, stride)
        points, kept = Point2f[], Point2f[]
        for start in 0:16:(n - 1)
            leaf = start ÷ 16
            sparse = stride > 0 && leaf % stride == 0 && start + 16 <= n
            for j in 0:min(15, n - 1 - start)
                x = 5 + leaf % 85 + (sparse ? 0 : j / 2)
                y = j == 3 ? 90 : j == 11 ? 10 : 30 + mod(3j + 7leaf, 40)
                point = Point2f(x, y)
                push!(points, point)
                (!sparse || j in (0, 3, 11, 15)) && push!(kept, point)
            end
        end
        return points, kept
    end
    fig, scene = pixels_scene()
    reference, other = pixels_scene()
    line = lines!(scene, Point2f[(0, 0), (1, 1)])
    reduced = lines!(other, Point2f[(0, 0), (1, 1)])
    viewer, direct = OpenViewer(fig, 16), OpenViewer(reference, typemax(Int))
    for n in (4096, 4099, 4109), stride in (0, 3, 1, 5, 0)
        points, kept = example(n, stride)
        line[1], reduced[1] = points, kept
        @test draw!(viewer, fig) == draw!(direct, reference)
        @test only(count_drawn(viewer)) == (length(kept), 0)
    end
end
