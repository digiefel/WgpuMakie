# The README hero figure: 100,000 points morph smoothly on the GPU between a 3D trefoil torus
# knot with a turning camera and a 2D phase projection, while the title writes itself in.

using WgpuMakie, WebGPU, Random
using WgpuMakie: Shader, Shaders, Transition

function morph(before, after, moment, i)
    s = moment * moment * (3 - 2moment)
    from, to = before.positions[i], after.positions[i]
    lift = sinpi(s)
    place = (1 - s) * from + s * to
    turn = 0.9f0 * lift
    c, sn = cos(turn), sin(turn)
    return (; positions = Vec3f(c * place[1] - sn * place[2], sn * place[1] + c * place[2], place[3] + 0.35f0 * lift * lift))
end

random = Xoshiro(7)
n = 100_000
t = collect(Float32, range(0.0f0, 2.0f0 * Float32(pi); length = n))

radius = 1.85f0 .+ cos.(3.0f0 .* t) .+ 0.10f0 .* randn(random, Float32, n)
knot = Point3f.(radius .* cos.(2.0f0 .* t), radius .* sin.(2.0f0 .* t), sin.(3.0f0 .* t) .+ 0.10f0 .* randn(random, Float32, n))
phase = Point2f.(1.32f0 .* sin.(2.0f0 .* t) .+ 0.08f0 .* randn(random, Float32, n),
                 0.92f0 .* sin.(3.0f0 .* t) .+ 0.08f0 .* randn(random, Float32, n))

palette = ["#2447ff", "#6d35ff", "#b52cff", "#f0399d", "#ff7a30", "#ffc247"]
shader = Shader(Transition(elements = morph), Makie.Text => Shaders.Write)

function knot_figure()
    fig = Figure(size = (760, 370))
    Label(fig[0, 1], "3D torus knot · 100,000 points"; fontsize = 20, halign = :left, padding = (24, 0, 0, 0))
    scene = LScene(fig[1, 1]; show_axis = false)
    scatter!(scene, knot; color = t, colormap = palette, markersize = 3.6, markerspace = :pixel)
    return fig, scene
end

function phase_figure()
    fig = Figure(size = (760, 370))
    axis = Axis(fig[1, 1]; xlabel = "x", ylabel = "y", title = "2D phase projection · 100,000 points",
        limits = (-1.6, 1.6, -1.15, 1.15))
    scatter!(axis, phase; color = t, colormap = palette, markersize = 2.8, markerspace = :pixel)
    return fig
end

knot_fig, knot_scene = knot_figure()
phase_fig = phase_figure()
screen = display(knot_fig; transition = 2.0, title = "WgpuMakie — 100,000 points morph")

camera = Makie.cameracontrols(knot_scene.scene)
# Turn the camera while the 3D knot is on screen, then morph to the 2D phase plot and back.
@async begin
    while isopen(screen)
        for _ in 1:55
            isopen(screen) || break
            Makie.rotate_cam!(knot_scene.scene, camera, Vec3f(0.0, 0.009, 0.0))
            sleep(1 / 30)
        end
        isopen(screen) || break
        sleep(0.4)
        WgpuMakie.set_transitions!(phase_fig, shader)
        display(screen, phase_fig)
        sleep(2.8)
        isopen(screen) || break
        WgpuMakie.set_transitions!(knot_fig, shader)
        display(screen, knot_fig)
        sleep(2.8)
    end
end

isinteractive() || wait(screen)
