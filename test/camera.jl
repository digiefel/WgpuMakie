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

# Contents of 500 points in a window of 200, which has scrolled down by 100.
struct Scrolls <: Makie.AbstractCamera
    scroll_offset::Observable{Vec2f}
    scroll_limits::Any
end
@testset "a finger scrolls contents at once, up to their end, unless it starts on a handle, and they coast" begin
    fig = Figure(size = (300, 200))
    offset = Observable(Vec2f(0, -200))
    moved = Scene(fig.scene; viewport = Observable(Rect2i(0, 0, 300, 500)), camera = Makie.campixel!)
    handle = Rect2f(0, 400, 50, 20)
    limits() = (; up = 0 - offset[][2], down = offset[][2] + 300, coast_time = 0.3, drags = [handle + offset[]])
    Makie.cameracontrols!(moved, Scrolls(offset, limits))
    inner = Scene(moved; viewport = Observable(Rect2i(100, 250, 50, 50)), camera = Makie.campixel!)
    foreach(scene -> scatter!(scene, [Point2f(20, 20)]), (moved, inner))
    on(_ -> (offset[] = Vec2f(0, clamp(offset[][2] - WgpuMakie.FINGERS[].points, -300, 0)); Consume(true)), Makie.events(fig).scroll)

    viewer, count = ViewerCore.Viewer(), Ref(0)
    screen = WgpuMakie.display_in_client(fig; size = (300, 200)) do bytes
        length(bytes) > 4 && ViewerCore.read!(viewer, bytes[1:(4 + reinterpret(UInt32, bytes[1:4])[1])])
        count[] += 1
    end
    wait_for(f) = @test timedwait(f, 20) === :ok
    wait_for(() -> haskey(screen.description.scenes, objectid(inner)) && length(viewer.core.states[1].scenes) > 2)
    ViewerCore.draw_now!(viewer, 0.0, 300, 200, 1.0f0)
    places() = [(; scene.area, scene.shown) for scene in (viewer.core.states[1].scenes[Int(screen.description.scenes[objectid(scene)])] for scene in (moved, inner))]
    finds(x, y) = ViewerCore.movable_scene(viewer.core, x, y)
    number = finds(200.0, 100.0)
    @test number == screen.description.scenes[objectid(moved)]
    @test ViewerCore.coast_time(viewer.core, number) ≈ 0.3f0
    ViewerCore.shift_scene!(viewer.core, 1, number, 5.0, -50.0)
    @test places()[1] == (; area = (0, -150, 300, 500), shown = (0, 0, 300, 200))
    @test places()[2] == (; area = (100, 100, 50, 50), shown = (100, 100, 50, 50))
    ViewerCore.shift_scene!(viewer.core, 2, number, 0.0, 100.0)
    ## This brings the handle into the window, 30 points below its upper edge.
    @test finds(20.0, 40.0) == 0
    @test finds(20.0, 60.0) == number
    ViewerCore.shift_scene!(viewer.core, 3, number, 0.0, -500.0)
    at_once = first.(places())
    @test at_once[1][2] == 0
    WgpuMakie.confirm!(screen, count[])
    WgpuMakie.receive!(screen, collect(reinterpret(UInt8, Float64[2, 0, 200, 100, 11, number, 5, -50, 11, number, 0, 100, 11, number, 0, -500, 13, 3, 0, 0])))
    wait_for(() -> isempty(viewer.core.steps))
    @test first.(places()) == at_once

    ## A finger flicks the contents, which have come to their end, down again. Times are in seconds.
    user(kind, y, now) = [(Int(event.kind), event.y) for event in collect(ViewerCore.take_event!(viewer.core, kind, 7, 200.0, y, 1.0, now))]
    ViewerCore.shift_scene!(viewer.core, 4, number, 0.0, 200.0)
    user(ViewerCore.TOUCH, 150.0, 0.0)
    foreach(i -> user(ViewerCore.DRAG, 150.0 - 10i, 0.01i), 1:5)
    @test isempty(user(ViewerCore.LIFT, 100.0, 0.05))
    lifted = places()[1].area[2]
    user(ViewerCore.REST, 0.0, 0.1)
    @test places()[1].area[2] > lifted + 10
    ## A finger that stops the contents presses nothing.
    user(ViewerCore.TOUCH, 100.0, 0.15)
    @test isempty(user(ViewerCore.REST, 0.0, 0.2))
    @test isempty(user(ViewerCore.LIFT, 100.0, 0.25))
    close(screen)
    close(viewer)
end
