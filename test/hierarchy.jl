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

@testset "Skip only stretches that cannot cross the viewport" begin
    fig, scene = pixels_scene()
    group(x, y, n = 1024) = fill(Point2f(x, y), n)
    left, right = group(-20, 50), group(120, 50)
    corner, top = group(-20, 120), group(50, 120)
    line = lines!(scene, [left; right]; color = :red, linewidth = 3)
    direct, parts = OpenViewer(fig, typemax(Int)), OpenViewer(fig, 16)
    function check(points)
        line[1] = points
        expected = draw!(direct, fig)
        @test draw!(parts, fig) == expected
        return only(count_drawn(parts))[1]
    end
    ## A segment with both endpoints outside may still cross the entire picture.
    @test check([left; left; right; right]) == 4
    ## Going around a corner must not introduce a diagonal across the view.
    check([left; corner; corner; top])
    ## A partial tail and many groups on one side contribute no points.
    @test check([left; left; left; group(-20, 50, 17)]) == 0
    @test check([left; left; left; group(120, 50, 17)]) == 4
    ## A missing ordinate offscreen still breaks the stroke.
    check([left; group(-20, NaN); right; right])
    check([left; left; group(NaN, NaN); right])
    ## Leave the padded view, then come back. Previously visible bits must be cleared.
    line[1] = [left; left; right; right]
    for (shift, n) in ((0, 4), (150, 0), (-150, 0), (0, 4))
        translate!(line, shift, 0, 0)
        @test draw!(parts, fig) == draw!(direct, fig)
        @test only(count_drawn(parts))[1] == n
    end
    ## Widening a line can bring its edge into view without changing any points.
    @test check([group(-20, 106); group(120, 106)]) == 0
    line.linewidth = 16
    @test draw!(parts, fig) == draw!(direct, fig)
    @test only(count_drawn(parts))[1] > 0
end
