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
