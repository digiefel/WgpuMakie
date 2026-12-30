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
