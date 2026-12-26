# `zoom!` and `translate_cam!` for a flat scene, which `src/camera.jl` adds to those of Makie.
@testset "a flat scene moves and zooms as with the mouse" begin
    scene = Scene(size = (400, 300), camera = cam2d!)
    camera = cameracontrols(scene)
    start = Rect2d(1, 2, 8, 6)
    limits(f) = (camera.area[] = start; f(); camera.area[])
    events(scene).mouseposition[] = (100.0, 60.0)
    @test limits(() -> zoom!(scene, camera, 0.9, false, true)) ≈ limits(() -> events(scene).scroll[] = (0.0, 1.0))
    @test limits(() -> zoom!(scene, 0.5)) ≈ Rect2d(3, 3.5, 4, 3)
    @test limits(() -> zoom!(scene, Vec2d(0.5, 1))) ≈ Rect2d(3, 2, 4, 6)
    @test limits(() -> translate_cam!(scene, camera, Vec2d(2, -1))) ≈ Rect2d(3, 1, 8, 6)
end

# Fingers on a touchscreen move an axis at once in the browser, and Makie takes the same steps later: see `move.jl` of the core. The core is the one of the
# browser, in this Julia session.
include("core.jl")
@testset "fingers show the same limits before and after Makie's answer" begin
    fig = Figure(size = (600, 400))
    ax = Axis(fig[1, 1]; xscale = log10, yreversed = true)
    linked = Axis(fig[1, 2]; yreversed = true)
    linkyaxes!(ax, linked)
    lines!(ax, [1, 10, 1000], [1, 3, 2])
    lines!(linked, 1:3, [1, 3, 2])
    viewer, count = ViewerCore.Viewer(), Ref(0)
    screen = WgpuMakie.display_in_client(fig; size = (600, 400)) do bytes
        messages = bytes[1:(4 + reinterpret(UInt32, bytes[1:4])[1])]
        length(bytes) > 4 && ViewerCore.read!(viewer, messages)
        count[] += 1
    end
    wait_for(f) = @test timedwait(f, 20) === :ok
    scenes() = [viewer.core.states[1].scenes[Int(screen.description.scenes[objectid(axis.scene)])].projectionview for axis in (ax, linked)]
    wait_for(() -> haskey(screen.description.scenes, objectid(ax.scene)) && length(viewer.core.states[1].scenes) > 2)
    ViewerCore.draw_now!(viewer, 0.0, 600, 400, 1.0f0)
    before = scenes()
    x, y = minimum(ax.scene.viewport[]) .+ (50, 100)
    number = ViewerCore.movable_scene(viewer.core, Float64(x), Float64(400 - y))
    @test number == screen.description.scenes[objectid(ax.scene)]
    ViewerCore.shift_scene!(viewer.core, 1, number, 30.0, 20.0)
    ViewerCore.zoom_scene!(viewer.core, 2, number, 0.5, 0.8, Float64(x), Float64(400 - y))
    at_once = scenes()
    @test all(at_once .!= before)
    WgpuMakie.confirm!(screen, count[])
    WgpuMakie.receive!(screen, collect(reinterpret(UInt8, Float64[2, 0, x, 400 - y, 11, number, 30, 20, 12, number, 0.5, 0.8, 13, 2, 0, 0])))
    wait_for(() -> isempty(viewer.core.steps))
    @test all(isapprox.(collect.(scenes()), collect.(at_once); rtol = 1.0e-4))
    close(screen)
    close(viewer)
end
