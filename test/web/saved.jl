# Save the web pages that `saved.mjs` opens in a browser, or loads into a webpage of its own, and the pictures that they have to show:
#
#     julia --project=test/web test/web/saved.jl <folder>
using WgpuMakie, WebGPU, Random
using WgpuMakie: Shader, Transition, Animation, play!

const FOLDER = mkpath(ARGS[1])
page(name, fig; settings...) = save(joinpath(FOLDER, "$name.html"), fig; settings...)
picture(name, fig) = save(joinpath(FOLDER, "$name.png"), fig; update = false, px_per_unit = 1)

let fig = Figure(size = (400, 300), backgroundcolor = :linen)
    ax = Axis(fig[1, 1]; title = "Dashes and letters", xlabel = "time (s)")
    lines!(ax, 0:0.1:10, sin; linestyle = :dash, linewidth = 3, label = "a wave")
    scatter!(ax, 0:10, cos.(0:10); color = 0:10, markersize = 20)
    axislegend(ax)
    page("flat", fig; title = "1 < 2 & \"more\"")
    picture("flat", fig)
end

# Two scenes that the reader can turn. `saved.mjs` drags each by 100 pixels to the right and 40 down.
let fig = Figure(size = (600, 300)), r = range(-2, 2; length = 40)
    ground, balls = LScene(fig[1, 1]), LScene(fig[1, 2]; show_axis = false)
    surface!(ground, r, r, [exp(-x^2 - y^2) for x in r, y in r])
    meshscatter!(balls, randn(Xoshiro(1), Point3f, 50); markersize = 0.2, color = 1:50)
    page("space", fig)
    picture("space", fig)
    for (; scene) in (ground, balls)
        rotate_cam!(scene, Vec3d(-0.008 * 40, -0.008 * 100, 0))
        Makie.update_cam!(scene, cameracontrols(scene))
    end
    picture("space-turned", fig)
end

# Points that a shader moves to the right, with a parameter for their speed. Another one gives their pixels the green of `green`.
drift(now, i) = (; positions = Point2f(mod(now.positions[i][1] + now.speed, 1), now.positions[i][2]))
tint(now, i) = Vec4f(now.color[1], now.green, now.color[3], now.color[4])
let fig = Figure(size = (400, 300))
    plot = scatter!(Axis(fig[1, 1]; limits = (0, 1, 0, 1)), rand(Xoshiro(1), Point2f, 1000))
    play!(fig, Shader(plot => Animation(elements = drift, pixels = tint, parameters = (; speed = 0.01, green = 0.5))))
    page("animation", fig; folder = "figures")
    page("animation-alone", fig)
end

# ## Figures for another webpage, which `saved.mjs` makes. They share a folder.

# Two figures with the same points, the first of them as `saved.mjs` has to change it.
function points(; positions, color, linewidth, markersize)
    fig = Figure(size = (400, 300))
    ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
    scatter!(ax, positions; color, colorrange = (0, 1), markersize)
    lines!(ax, [0, 1], [0, 1]; linewidth, color = linewidth == 1 ? :black : :red)
    return fig
end
## Points beside each other have nearly the same color, so their edges look the same with any graphics driver.
let positions = rand(Xoshiro(1), Point2f, 5000), color = first.(positions)
    before = points(; positions, color, linewidth = 1, markersize = 9)
    page("before", before; folder = "figures")
    picture("before", before)
    picture("before-changed", points(; positions = reverse.(positions), color = 1 .- color, linewidth = 5, markersize = 14))
    after = Figure(size = (400, 300))
    scatter!(Axis(after[1, 1]; limits = (0, 2, 0, 2)), positions; color, colorrange = (0, 1))
    page("after", after; folder = "figures")
    picture("after", after)
end

# The limits of a part of these are easy to tell. The second line has far more points than the viewer draws. This figure is in another folder, and shares the viewer
# of the others.
let fig = Figure(size = (400, 300)), ax = Axis(fig[1, 1])
    lines!(ax, [0, 2, 4, 6, 8], [0, 20, 40, NaN, 1000])
    lines!(ax, 1:300_000, 1:300_000)
    page("limits", fig; folder = "more")
    WgpuMakie.join_viewer(joinpath(FOLDER, "more", "viewer.js"), joinpath(FOLDER, "figures", "viewer.js"))
end

# A figure without data, which JavaScript sends, and the same figure with the data.
for (name, positions) in ("empty" => Point2f[], "filled" => [Point2f(x, sin(x)) for x in 0:0.5:10])
    fig = Figure(size = (400, 300))
    ax = Axis(fig[1, 1]; limits = (0, 10, -1, 1))
    lines!(ax, positions; linewidth = 3)
    scatter!(ax, positions; markersize = 12)
    page(name, fig; folder = "figures")
    picture(name, fig)
end

# A viewer for this figure alone, which can't draw the others.
let fig = Figure(size = (400, 300))
    lines!(Axis(fig[1, 1]), 0:10)
    page("one-line", fig; folder = "one-line")
    picture("one-line", fig)
end

# Two figures that the graphics card has to prepare with computations: the lengths along a dashed line, and the texture of a volume.
for (name, color, colormap) in (("prepared-first", :red, :viridis), ("prepared-second", :blue, :inferno))
    fig = Figure(size = (400, 200))
    volume!(LScene(fig[1, 1]; show_axis = false), [exp(-(x^2 + y^2 + z^2) / 20) for x in -5:6, y in -5:6, z in -5:6]; colormap, algorithm = :mip)
    lines!(Axis(fig[1, 2]), 0:0.1:10, sin; linestyle = :dash, linewidth = 6, color)
    page(name, fig; folder = "figures")
    picture(name, fig)
end

# `saved.mjs` does the same to these scenes. The mouse is at a point a quarter of the way through the scene.
function move_and_zoom!(scene)
    camera = cameracontrols(scene)
    translate_cam!(scene, camera, Vec3d(0.3, -0.2, 0))
    zoom!(scene, 1.5)
    events(scene).mouseposition[] = Tuple(minimum(viewport(scene)[]) .+ 0.25 .* widths(viewport(scene)[]))
    zoom!(scene, camera, 0.5, false, true)
end

# A flat scene without an axis.
let fig = Figure(size = (400, 300)), (; scene) = LScene(fig[1, 1]; show_axis = false, scenekw = (; camera = cam2d!))
    lines!(scene, 0:0.1:10, sin; linewidth = 3)
    page("flat-scene", fig; folder = "figures")
    page("flat-scene-alone", fig)
    camera = cameracontrols(scene)
    ## The mouse draws a rectangle from (120, 130) to (180, 60), counted from the upper left corner of the figure. `place` is that point in the data.
    @assert isempty(filter(part -> any(plot -> plot isa Mesh, part.plots), scene.children)) "`save` left its rectangle in the figure"
    place((x, y)) = minimum(camera.area[]) .+ (Vec2d(x, 300 - y) .- minimum(viewport(scene)[])) .* widths(camera.area[]) ./ widths(viewport(scene)[])
    whole, chosen = camera.area[], Rect2d(place((120, 130)), place((180, 60)) .- place((120, 130)))
    around = [poly!(scene, part; color = (:black, 0.2)) for part in (
        Rect2d(minimum(whole), Vec2d(widths(whole)[1], minimum(chosen)[2] - minimum(whole)[2])),
        Rect2d(Vec2d(minimum(whole)[1], maximum(chosen)[2]), Vec2d(widths(whole)[1], maximum(whole)[2] - maximum(chosen)[2])),
        Rect2d(Vec2d(minimum(whole)[1], minimum(chosen)[2]), Vec2d(minimum(chosen)[1] - minimum(whole)[1], widths(chosen)[2])),
        Rect2d(Vec2d(maximum(chosen)[1], minimum(chosen)[2]), Vec2d(maximum(whole)[1] - maximum(chosen)[1], widths(chosen)[2])))]
    picture("flat-scene-rectangle", fig)
    foreach(part -> delete!(scene, part), around)
    camera.area[] = chosen
    Makie.update_cam!(scene, camera)
    picture("flat-scene-zoomed", fig)
    camera.area[] = Rect2d(2, -2, 3, 4)
    Makie.update_cam!(scene, camera)
    picture("flat-scene-changed", fig)
    move_and_zoom!(scene)
    zoom!(scene, Vec2d(0.5, 1))
    picture("flat-scene-moved", fig)
end

# Cameras with each of Makie's settings, from two sides.
let fig = Figure(size = (600, 300)), clipping = ((; clipping_mode = :adaptive), (; clipping_mode = :view_relative, rotation_center = :eyeposition), (; clipping_mode = :bbox_relative, fixed_axis = false))
    settings = [(; projectiontype, more...) for projectiontype in (Makie.Perspective, Makie.Orthographic), more in clipping]
    scenes = [LScene(fig[i, k]; show_axis = false, scenekw = (; camera = scene -> cam3d!(scene; settings[i, k]...))) for i in 1:2, k in 1:3]
    foreach(ls -> meshscatter!(ls, randn(Xoshiro(1), Point3f, 50); markersize = 0.2, color = 1:50), scenes)
    page("cameras", fig; folder = "figures")
    page("cameras-alone", fig)
    picture("cameras", fig)
    foreach(((; scene),) -> Makie.update_cam!(scene, Vec3d(6, -3, 1), Vec3d(0.5, 0, 0), Vec3d(0, 1, 1)), scenes)
    picture("cameras-changed", fig)
    for (; scene) in scenes
        rotate_cam!(scene, cameracontrols(scene), Vec3d(0.1, -0.2, 0.05))
        move_and_zoom!(scene)
    end
    picture("cameras-moved", fig)
end

# What the user does, for Makie.
move!(fig, x, y) = events(fig).mouseposition[] = (x, size(fig.scene)[2] - y)
function drag!(fig, button, (x, y))
    seen = events(fig)
    move!(fig, x, y)
    seen.mousebutton[] = Makie.MouseButtonEvent(button, Mouse.press)
    move!(fig, x + 40, y + 20)
    seen.mousebutton[] = Makie.MouseButtonEvent(button, Mouse.release)
end
function hold!(f, seen, key)
    seen.keyboardbutton[] = Makie.KeyEvent(key, Keyboard.press)
    f()
    seen.keyboardbutton[] = Makie.KeyEvent(key, Keyboard.release)
end

# Cameras with other buttons, keys and speeds. Makie gets the same presses, movements and scrolls here as the webpage gets in `saved.mjs`.
let fig = Figure(size = (600, 300)), seen = events(fig)
    balls = LScene(fig[1, 1]; show_axis = false, scenekw = (; camera = scene -> cam3d!(scene; rotation_button = Mouse.right, translation_button = Keyboard.left_shift & Mouse.left,
        mouse_rotationspeed = 0.5, mouse_zoomspeed = 2, zoom_shift_lookat = false)))
    meshscatter!(balls, randn(Xoshiro(1), Point3f, 50); markersize = 0.2, color = 1:50)
    wave = LScene(fig[1, 2]; show_axis = false, scenekw = (; camera = scene -> cam2d!(scene; panbutton = Mouse.left, zoomspeed = 0.2, zoombutton = Keyboard.left_alt)))
    foreach(k -> lines!(wave, 0:0.1:10, x -> k + sin(x); linewidth = 3), 0:3:9)
    page("controls", fig)
    picture("controls", fig)
    seen.window_dpi[] = 160
    drag!(fig, Mouse.right, (100, 100))
    drag!(fig, Mouse.left, (100, 100))
    hold!(() -> drag!(fig, Mouse.left, (100, 100)), seen, Keyboard.left_shift)
    seen.scroll[] = (0, 1)
    drag!(fig, Mouse.left, (400, 100))
    seen.scroll[] = (0, 1)
    hold!(() -> seen.scroll[] = (0, 1), seen, Keyboard.left_alt)
    picture("controls-used", fig)
end

# Each of these scenes gets other keys and presses, again as in `saved.mjs`: the first the keys that move the camera, the second a zoom off its center, and the third a turn around the
# z axis alone and a look at the point under the mouse. In the last one, the camera moves away, and then shows all data again.
let fig = Figure(size = (800, 200)), seen = events(fig)
    settings = ((;), (; cad = true, zoom_shift_lookat = false, fixed_axis = false), (; circular_rotation = (false, false, true)), (; reset = Exclusively(Keyboard.h)))
    scenes = [LScene(fig[1, i]; show_axis = false, scenekw = (; camera = scene -> cam3d!(scene; settings[i]...))) for i in 1:4]
    foreach(ls -> meshscatter!(ls, [Point3f(x, y, z) for x in -1:1 for y in -1:1 for z in -1:1]; markersize = 0.3, color = 1:27), scenes[[1, 2, 4]])
    mesh!(scenes[3], Rect3f(-1, -1, -1, 2, 2, 1); color = :orange)
    page("keys", fig)
    ## Makie needs a screen to find what is under the mouse.
    Makie.colorbuffer(fig)
    seen.window_dpi[] = 160
    drag!(fig, Mouse.left, (100, 100))
    for keys in ([Keyboard.w, Keyboard.d], [Keyboard.j, Keyboard.i], [Keyboard.q], [Keyboard.u], [Keyboard.b], [Keyboard.x, Keyboard.a])
        foreach(key -> seen.keyboardbutton[] = Makie.KeyEvent(key, Keyboard.press), keys)
        seen.tick[] = Makie.Tick(Makie.RegularRenderTick, 1, 0.25, 0.25)
        foreach(key -> seen.keyboardbutton[] = Makie.KeyEvent(key, Keyboard.release), keys)
    end
    move!(fig, 350, 60)
    seen.scroll[] = (0, 3)
    hold!(() -> drag!(fig, Mouse.left, (520, 60)), seen, Keyboard.z)
    move!(fig, 510, 90)
    hold!(seen, Keyboard.left_alt) do
        seen.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
        seen.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
    end
    drag!(fig, Mouse.right, (700, 100))
    hold!(() -> nothing, seen, Keyboard.h)
    picture("keys-used", fig)
end

# Markers that a function moves on an arc from one figure to the next. The second picture has another height, which `saved.mjs` gives the webpage.
let fig = Figure(size = (400, 300)), plot = scatter!(Axis(fig[1, 1]; limits = (0, 1, 0, 1)), 0.1:0.1:0.9, fill(0.2, 9); markersize = 20), height = Observable(0.2)
    arc(before, after, moment, i) = (; positions = (1 - moment) * before.positions[i] + moment * after.positions[i] + Vec3f(0, after.height * sinpi(moment), 0))
    page("arc-1", fig; folder = "figures")
    play!(() -> plot.color = :red, fig, Shader(plot => Transition(; elements = arc, parameters = (; height))))
    page("arc-2", fig; folder = "figures")
    height[] = 0.5
    page("arc-higher", fig; folder = "figures")
end
